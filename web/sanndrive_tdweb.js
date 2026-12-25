// Bridge between SannDrive's Dart code and tdweb (TDLib compiled to
// WebAssembly, vendored in tdweb/). The Dart side is TdwebTransport in
// lib/shared/services/telegram/tdweb/.
//
// It gives tdweb the shape of TDLib's td_json_client: numbered clients,
// fire-and-forget send(), and one event callback that receives every answer
// and update as JSON text tagged with "@client_id".
//
// Picked browser files have no path. Dart registers each one with
// putBlob(key, file) and uploads it as
// {"@type": "inputFileLocal", "path": "browser-file:<key>/<name>"}; this file
// turns that into tdweb's {"@type": "inputFileBlob", "name", "data": Blob}.
(function (global) {
  'use strict';

  const BROWSER_FILE = 'browser-file:';
  const blobs = new Map();
  const clients = new Map();
  let loading = null;
  let lastOnEvent = null;

  function loadScript(src) {
    if (global.tdweb) return Promise.resolve();
    if (!loading) {
      loading = new Promise((resolve, reject) => {
        const script = global.document.createElement('script');
        script.src = src;
        script.async = true;
        script.onload = () => resolve();
        script.onerror = () => {
          loading = null;
          reject(new Error('Could not load ' + src));
        };
        global.document.head.appendChild(script);
      });
    }
    return loading;
  }

  function browserFile(path) {
    const rest = path.slice(BROWSER_FILE.length);
    const slash = rest.indexOf('/');
    if (slash <= 0 || slash === rest.length - 1) {
      throw new Error('Not a picked file: ' + path);
    }
    const key = rest.slice(0, slash);
    const blob = blobs.get(key);
    if (!blob) throw new Error('This file is no longer available: ' + path);
    return { '@type': 'inputFileBlob', name: rest.slice(slash + 1), data: blob };
  }

  // Copies a query, swapping picked-file paths for their Blobs.
  function revive(value) {
    if (Array.isArray(value)) return value.map(revive);
    if (value && typeof value === 'object') {
      if (
        value['@type'] === 'inputFileLocal' &&
        typeof value.path === 'string' &&
        value.path.startsWith(BROWSER_FILE)
      ) {
        return browserFile(value.path);
      }
      const out = {};
      for (const name of Object.keys(value)) out[name] = revive(value[name]);
      return out;
    }
    return value;
  }

  // TDLib objects are plain JSON, except filePart.data, which tdweb makes a
  // Blob; Dart never needs it.
  function stringify(value) {
    return JSON.stringify(value, (key, v) =>
      typeof Blob !== 'undefined' && v instanceof Blob ? undefined : v
    );
  }

  function asError(e) {
    if (e && e['@type'] === 'error') return e;
    return {
      '@type': 'error',
      code: 400,
      message: String((e && e.message) || e || 'Unknown tdweb error'),
    };
  }

  function entry(clientId) {
    const found = clients.get(clientId);
    if (!found) throw new Error('No tdweb client ' + clientId);
    if (found.closed) throw new Error('tdweb client ' + clientId + ' is closed');
    return found;
  }

  function emitTo(clientId, event) {
    const state = clients.get(clientId);
    const onEvent = state ? state.onEvent : lastOnEvent;
    if (!onEvent) return;
    event['@client_id'] = clientId;
    onEvent(stringify(event));
  }

  global.sannTdweb = {
    // Starts tdweb client [clientId]. Every update and answer for it goes to
    // onEvent as JSON text. Resolves once tdweb is loaded.
    create(clientId, scriptUrl, optionsJson, onEvent) {
      lastOnEvent = onEvent;
      const state = { onEvent, client: null, closed: false };
      const emit = (event) => emitTo(clientId, event);
      state.ready = (async () => {
        await loadScript(scriptUrl);
        const lib = global.tdweb;
        const TdClient = lib && (lib.default || lib);
        if (typeof TdClient !== 'function') {
          throw new Error('tdweb.js did not define TdClient');
        }
        const options = JSON.parse(optionsJson);
        options.onUpdate = (update) => {
          emit(update);
          const auth = update.authorization_state;
          if (auth && auth['@type'] === 'authorizationStateClosed') {
            // tdweb has terminated its worker and would never answer again.
            state.closed = true;
          }
        };
        state.client = new TdClient(options);
      })();
      clients.set(clientId, state);
      return state.ready;
    },

    // Sends one query to client [clientId]. Its answer (or a TDLib error)
    // arrives through onEvent with the query's "@extra".
    async send(clientId, queryJson) {
      const query = JSON.parse(queryJson);
      const hasExtra = '@extra' in query;
      const extra = query['@extra'];
      let answer;
      try {
        const state = entry(clientId);
        await state.ready;
        answer = await state.client.send(revive(query));
      } catch (e) {
        answer = asError(e);
      }
      // tdweb adds its own "@extra" to queries that had none.
      if (hasExtra) {
        answer['@extra'] = extra;
      } else {
        delete answer['@extra'];
      }
      emitTo(clientId, answer);
    },

    putBlob(key, blob) {
      blobs.set(key, blob);
    },

    dropBlob(key) {
      blobs.delete(key);
    },

    // Registers the Blob behind an object URL (drag and drop hands those out).
    async putObjectUrl(key, url) {
      const response = await global.fetch(url);
      blobs.set(key, await response.blob());
    },

    // Hands a downloaded TDLib file to the browser as a normal download.
    // Resolves with {"@type":"ok"} or a TDLib error object, as JSON text.
    async saveFile(clientId, fileId, fileName) {
      try {
        const state = entry(clientId);
        await state.ready;
        const part = await state.client.send({
          '@type': 'readFile',
          file_id: fileId,
        });
        const url = global.URL.createObjectURL(part.data);
        const link = global.document.createElement('a');
        link.href = url;
        link.download = fileName;
        link.rel = 'noopener';
        link.style.display = 'none';
        global.document.body.appendChild(link);
        link.click();
        link.remove();
        // Safari reads the blob after click() returns.
        global.setTimeout(() => global.URL.revokeObjectURL(url), 60000);
        return stringify({ '@type': 'ok' });
      } catch (e) {
        return stringify(asError(e));
      }
    },

    // Deletes tdweb's IndexedDB storage for instanceName (TDLib database and
    // downloaded files). Only call it while no client of that name is open.
    async wipe(instanceName) {
      const idb = global.indexedDB;
      if (!idb) return;
      let names = [instanceName, '/' + instanceName + '/dbfs'];
      if (typeof idb.databases === 'function') {
        const all = await idb.databases();
        names = names.concat(
          all
            .map((db) => db.name)
            .filter((name) => name && name.indexOf(instanceName) !== -1)
        );
      }
      await Promise.all(
        [...new Set(names)].map(
          (name) =>
            new Promise((resolve) => {
              const request = idb.deleteDatabase(name);
              request.onsuccess = request.onerror = request.onblocked = () =>
                resolve();
            })
        )
      );
    },
  };
})(globalThis);
