// Tests for web/sanndrive_tdweb.js against a fake tdweb, no browser needed.
// Run with: node --test 'test/js/*_test.mjs'
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import vm from 'node:vm';

const shimSource = readFileSync(
  new URL('../../web/sanndrive_tdweb.js', import.meta.url),
  'utf8'
);

// Behaves like tdweb's TdClient: send() resolves with the answer or rejects
// with a TDLib error, and adds its own "@extra" to queries without one.
class FakeTdClient {
  static instances = [];

  constructor(options) {
    this.options = options;
    this.queries = [];
    this.handlers = {};
    FakeTdClient.instances.push(this);
  }

  async send(query) {
    const extra = query['@extra'];
    query['@extra'] = extra === undefined ? { query_id: 1 } : extra;
    this.queries.push(query);
    const handler = this.handlers[query['@type']];
    const answer = handler ? await handler(query) : { '@type': 'ok' };
    return { ...answer, '@extra': query['@extra'] };
  }
}

function fakeDocument(onScript = () => {}) {
  const clicks = [];
  const appended = [];
  return {
    clicks,
    appended,
    head: { appendChild: (el) => onScript(el) },
    body: { appendChild: (el) => appended.push(el) },
    createElement(tag) {
      const el = {
        tag,
        style: {},
        click() {
          clicks.push({ href: el.href, download: el.download });
        },
        remove() {
          el.removed = true;
        },
      };
      return el;
    },
  };
}

function loadShim(globals = {}) {
  const timers = [];
  const urls = { created: [], revoked: [] };
  const sandbox = {
    Blob,
    timers,
    urls,
    URL: {
      createObjectURL(blob) {
        urls.created.push(blob);
        return 'blob:fake/' + urls.created.length;
      },
      revokeObjectURL(url) {
        urls.revoked.push(url);
      },
    },
    setTimeout(fn, ms) {
      timers.push({ fn, ms });
    },
    ...globals,
  };
  sandbox.globalThis = sandbox;
  vm.createContext(sandbox);
  vm.runInContext(shimSource, sandbox);
  return sandbox;
}

async function started(globals = {}) {
  FakeTdClient.instances = [];
  const events = [];
  const g = loadShim({ tdweb: { default: FakeTdClient }, ...globals });
  await g.sannTdweb.create(
    1,
    'tdweb/tdweb.js',
    JSON.stringify({ instanceName: 'sanndrive', useDatabase: true }),
    (e) => events.push(JSON.parse(e))
  );
  return { g, client: FakeTdClient.instances[0], events };
}

test('create starts a TdClient with the options', async () => {
  const { client } = await started();
  assert.equal(client.options.instanceName, 'sanndrive');
  assert.equal(client.options.useDatabase, true);
  assert.equal(typeof client.options.onUpdate, 'function');
});

test('updates reach onEvent as JSON with the client id', async () => {
  const { client, events } = await started();
  client.options.onUpdate({
    '@type': 'updateAuthorizationState',
    authorization_state: { '@type': 'authorizationStateWaitTdlibParameters' },
  });
  assert.deepEqual(events, [
    {
      '@type': 'updateAuthorizationState',
      authorization_state: { '@type': 'authorizationStateWaitTdlibParameters' },
      '@client_id': 1,
    },
  ]);
});

test('create loads tdweb.js when the page does not have it yet', async () => {
  FakeTdClient.instances = [];
  const scripts = [];
  let g;
  const document = fakeDocument((script) => {
    scripts.push(script.src);
    g.tdweb = { default: FakeTdClient };
    script.onload();
  });
  g = loadShim({ document });
  await g.sannTdweb.create(1, 'tdweb/tdweb.js', '{}', () => {});
  assert.deepEqual(scripts, ['tdweb/tdweb.js']);
  assert.equal(FakeTdClient.instances.length, 1);
});

test('a page without tdweb fails create and answers queries with errors', async () => {
  const document = fakeDocument((script) => script.onerror());
  const g = loadShim({ document });
  const events = [];
  await assert.rejects(
    g.sannTdweb.create(1, 'tdweb/tdweb.js', '{}', (e) => events.push(JSON.parse(e))),
    /Could not load tdweb\/tdweb.js/
  );
  await g.sannTdweb.send(1, JSON.stringify({ '@type': 'getMe', '@extra': 4 }));
  assert.equal(events[0]['@type'], 'error');
  assert.equal(events[0]['@extra'], 4);
  assert.equal(events[0]['@client_id'], 1);
});

test('answers come back through onEvent with the original @extra', async () => {
  const { g, client, events } = await started();
  client.handlers.getMe = () => ({ '@type': 'user', id: 777 });
  await g.sannTdweb.send(1, JSON.stringify({ '@type': 'getMe', '@extra': 12 }));
  assert.deepEqual(events, [
    { '@type': 'user', id: 777, '@extra': 12, '@client_id': 1 },
  ]);
});

test("tdweb's own @extra is removed from queries that had none", async () => {
  const { g, events } = await started();
  await g.sannTdweb.send(1, JSON.stringify({ '@type': 'getOption', name: 'version' }));
  assert.deepEqual(events, [{ '@type': 'ok', '@client_id': 1 }]);
});

test('TDLib errors and thrown exceptions both arrive as error events', async () => {
  const { g, client, events } = await started();
  client.handlers.checkAuthenticationCode = (q) => {
    throw { '@type': 'error', code: 400, message: 'PHONE_CODE_INVALID', '@extra': q['@extra'] };
  };
  client.handlers.getMe = () => {
    throw new Error('worker crashed');
  };
  await g.sannTdweb.send(1, JSON.stringify({ '@type': 'checkAuthenticationCode', '@extra': 1 }));
  await g.sannTdweb.send(1, JSON.stringify({ '@type': 'getMe', '@extra': 2 }));
  assert.deepEqual(events, [
    { '@type': 'error', code: 400, message: 'PHONE_CODE_INVALID', '@extra': 1, '@client_id': 1 },
    { '@type': 'error', code: 400, message: 'worker crashed', '@extra': 2, '@client_id': 1 },
  ]);
});

test('queries to a closed client fail instead of hanging', async () => {
  const { g, client, events } = await started();
  client.options.onUpdate({
    '@type': 'updateAuthorizationState',
    authorization_state: { '@type': 'authorizationStateClosed' },
  });
  await g.sannTdweb.send(1, JSON.stringify({ '@type': 'getMe', '@extra': 5 }));
  const answer = events[1];
  assert.equal(answer['@type'], 'error');
  assert.match(answer.message, /closed/);
  assert.equal(answer['@extra'], 5);
  assert.equal(client.queries.length, 0);
});

test('a second client gets its own events', async () => {
  const { g, events } = await started();
  const second = [];
  await g.sannTdweb.create(2, 'tdweb/tdweb.js', '{}', (e) => second.push(JSON.parse(e)));
  await g.sannTdweb.send(2, JSON.stringify({ '@type': 'getMe', '@extra': 1 }));
  assert.equal(events.length, 0);
  assert.equal(second[0]['@client_id'], 2);
  assert.equal(FakeTdClient.instances.length, 2);
});

test('picked-file paths become inputFileBlob with the registered Blob', async () => {
  const { g, client } = await started();
  const file = new Blob(['hello']);
  g.sannTdweb.putBlob('file1', file);
  await g.sannTdweb.send(
    1,
    JSON.stringify({
      '@type': 'sendMessage',
      chat_id: 777,
      input_message_content: {
        '@type': 'inputMessageDocument',
        document: { '@type': 'inputFileLocal', path: 'browser-file:file1/My notes.txt' },
        thumbnail: { '@type': 'inputFileLocal', path: '/not/a/picked/file' },
      },
      '@extra': 9,
    })
  );
  const content = client.queries[0].input_message_content;
  assert.equal(content.document['@type'], 'inputFileBlob');
  assert.equal(content.document.name, 'My notes.txt');
  assert.equal(content.document.data, file);
  // Objects from the shim's context have its prototypes; compare as JSON.
  assert.deepEqual(JSON.parse(JSON.stringify(content.thumbnail)), {
    '@type': 'inputFileLocal',
    path: '/not/a/picked/file',
  });
});

test('an unknown or dropped file fails the query', async () => {
  const { g, client, events } = await started();
  g.sannTdweb.putBlob('file2', new Blob(['x']));
  g.sannTdweb.dropBlob('file2');
  await g.sannTdweb.send(
    1,
    JSON.stringify({
      document: { '@type': 'inputFileLocal', path: 'browser-file:file2/x.bin' },
      '@extra': 3,
    })
  );
  assert.equal(events[0]['@type'], 'error');
  assert.match(events[0].message, /no longer available/);
  assert.equal(client.queries.length, 0);
});

test('putObjectUrl registers the Blob behind a dropped file URL', async () => {
  const blob = new Blob(['dropped']);
  const fetched = [];
  const { g, client } = await started({
    fetch: async (url) => {
      fetched.push(url);
      return { blob: async () => blob };
    },
  });
  await g.sannTdweb.putObjectUrl('file3', 'blob:http://localhost/123');
  await g.sannTdweb.send(
    1,
    JSON.stringify({ document: { '@type': 'inputFileLocal', path: 'browser-file:file3/d.txt' } })
  );
  assert.deepEqual(fetched, ['blob:http://localhost/123']);
  assert.equal(client.queries[0].document.data, blob);
});

test('Blobs in answers are left out of the JSON', async () => {
  const { g, client, events } = await started();
  client.handlers.readFile = () => ({ '@type': 'filePart', data: new Blob(['abc']) });
  await g.sannTdweb.send(1, JSON.stringify({ '@type': 'readFile', '@extra': 1 }));
  assert.deepEqual(events, [{ '@type': 'filePart', '@extra': 1, '@client_id': 1 }]);
});

test('saveFile reads the file and offers it as a browser download', async () => {
  const document = fakeDocument();
  const { g, client } = await started({ document });
  const data = new Blob(['pdf bytes']);
  client.handlers.readFile = (q) => {
    assert.equal(q.file_id, 55);
    return { '@type': 'filePart', data };
  };
  const answer = await g.sannTdweb.saveFile(1, 55, 'Report.pdf');
  assert.deepEqual(JSON.parse(answer), { '@type': 'ok' });
  assert.deepEqual(g.urls.created, [data]);
  assert.deepEqual(document.clicks, [{ href: 'blob:fake/1', download: 'Report.pdf' }]);
  assert.equal(document.appended[0].removed, true);
  // The object URL is revoked later, not before the browser reads it.
  assert.deepEqual(g.urls.revoked, []);
  g.timers[0].fn();
  assert.deepEqual(g.urls.revoked, ['blob:fake/1']);
});

test('saveFile reports tdweb errors', async () => {
  const document = fakeDocument();
  const { g, client } = await started({ document });
  client.handlers.readFile = () => {
    throw { '@type': 'error', code: 400, message: 'File is not loaded' };
  };
  const answer = JSON.parse(await g.sannTdweb.saveFile(1, 56, 'x.bin'));
  assert.equal(answer.message, 'File is not loaded');
  assert.deepEqual(document.clicks, []);
});

test("wipe deletes the instance's IndexedDB databases", async () => {
  const deleted = [];
  const indexedDB = {
    async databases() {
      return [{ name: 'sanndrive' }, { name: '/sanndrive/dbfs' }, { name: 'other-app' }];
    },
    deleteDatabase(name) {
      deleted.push(name);
      const request = {};
      setImmediate(() => request.onsuccess());
      return request;
    },
  };
  const g = loadShim({ indexedDB });
  await g.sannTdweb.wipe('sanndrive');
  assert.deepEqual(deleted.sort(), ['/sanndrive/dbfs', 'sanndrive']);
});
