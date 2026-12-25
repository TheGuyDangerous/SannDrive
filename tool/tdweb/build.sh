#!/usr/bin/env bash
# Builds tdweb (TDLib compiled to WebAssembly plus its JavaScript wrapper)
# from the official tdlib/td sources pinned in tool/tdweb/tdweb.lock, using
# the scripts in tdlib/td example/web exactly as its README describes.
#
# Output: $TDWEB_OUT (default build/tdweb) with the files that go into web/tdweb/.
#
# The slow part (TDLib -> wasm) is cached in $TDWEB_WORK/prebuilt, keyed by the
# lock file, so re-running only repeats the quick webpack step.
#
# Needs: git, curl, cmake, make, a C++ compiler, gperf, python3, node >= 22.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
lock="$here/tdweb.lock"
# shellcheck disable=SC1090
. "$lock"

work="${TDWEB_WORK:-$PWD/build/tdweb-work}"
out="${TDWEB_OUT:-$PWD/build/tdweb}"
jobs="${TDWEB_JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 2)}"
mkdir -p "$work"
work="$(cd "$work" && pwd)"

log() { printf '\n==> %s\n' "$*" >&2; }

sha256() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | cut -d' ' -f1
  else
    shasum -a 256 "$1" | cut -d' ' -f1
  fi
}

fetch() { # url file sha256
  if [ -f "$2" ] && [ "$(sha256 "$2")" = "$3" ]; then
    return
  fi
  log "Downloading $1"
  curl -fsSL --retry 3 -o "$2.part" "$1"
  local got
  got="$(sha256 "$2.part")"
  if [ "$got" != "$3" ]; then
    echo "SHA-256 mismatch for $1: expected $3, got $got" >&2
    rm -f "$2.part"
    exit 1
  fi
  mv "$2.part" "$2"
}

lock_hash="$(sha256 "$lock")"
td_dir="$work/td-$TDLIB_COMMIT"
web_dir="$td_dir/example/web"
prebuilt="$work/prebuilt"

fetch "https://github.com/tdlib/td/archive/$TDLIB_COMMIT.tar.gz" \
  "$work/td.tar.gz" "$TDLIB_SHA256"
rm -rf "$td_dir"
tar -xzf "$work/td.tar.gz" -C "$work"

version="$(sed -n 's/^project(TDLib VERSION \([0-9.]*\).*/\1/p' "$td_dir/CMakeLists.txt")"
if [ "$version" != "$TDLIB_VERSION" ]; then
  echo "Sources are TDLib $version, lock says $TDLIB_VERSION" >&2
  exit 1
fi
if ! grep -q "^OPENSSL=$OPENSSL_TAG\$" "$web_dir/build-openssl.sh"; then
  echo "example/web/build-openssl.sh no longer uses $OPENSSL_TAG; update the lock" >&2
  exit 1
fi
if ! grep -q " $EMSDK_VERSION " "$web_dir/build-tdlib.sh"; then
  echo "example/web/build-tdlib.sh no longer wants emsdk $EMSDK_VERSION; update the lock" >&2
  exit 1
fi

if [ -f "$prebuilt/td_wasm.wasm" ] && [ "$(cat "$prebuilt/lock.sha256" 2>/dev/null)" = "$lock_hash" ]; then
  log "Reusing TDLib $TDLIB_VERSION wasm from $prebuilt"
else
  emsdk="$work/emsdk-$EMSDK_VERSION"
  if [ ! -x "$emsdk/emsdk" ]; then
    log "Installing emsdk $EMSDK_VERSION"
    rm -rf "$emsdk"
    git clone --quiet --depth 1 --branch "$EMSDK_VERSION" \
      https://github.com/emscripten-core/emsdk.git "$emsdk"
  fi
  "$emsdk/emsdk" install "$EMSDK_VERSION"
  "$emsdk/emsdk" activate "$EMSDK_VERSION"
  set +u
  # shellcheck disable=SC1091
  EMSDK_QUIET=1 . "$emsdk/emsdk_env.sh"
  set -u

  fetch "https://github.com/openssl/openssl/archive/$OPENSSL_TAG.tar.gz" \
    "$web_dir/$OPENSSL_TAG.tar.gz" "$OPENSSL_SHA256"

  # build-tdlib.sh runs `cmake --build` without -j; this keeps it parallel.
  export CMAKE_BUILD_PARALLEL_LEVEL="$jobs"
  log "Building OpenSSL for wasm"
  (cd "$web_dir" && ./build-openssl.sh)
  log "Building TDLib $TDLIB_VERSION for wasm with $jobs jobs"
  (cd "$web_dir" && ./build-tdlib.sh)

  rm -rf "$prebuilt"
  mkdir -p "$prebuilt"
  cp "$web_dir/build/wasm/td_wasm.js" "$web_dir/build/wasm/td_wasm.wasm" "$prebuilt/"
  echo "$lock_hash" >"$prebuilt/lock.sha256"
fi

log "Building the tdweb wrapper"
mkdir -p "$web_dir/tdweb/src/prebuilt/release"
cp "$prebuilt/td_wasm.js" "$prebuilt/td_wasm.wasm" "$web_dir/tdweb/src/prebuilt/release/"
# Upstream uses publicPath '' (files at the site root). 'auto' lets the files
# live in web/tdweb/: the page finds the worker next to tdweb.js, and the
# worker finds the wasm next to itself.
sed -i.bak "s#publicPath: ''#publicPath: 'auto'#" "$web_dir/tdweb/webpack.config.js"
grep -q "publicPath: 'auto'" "$web_dir/tdweb/webpack.config.js"
(cd "$web_dir/tdweb" && npm ci --no-audit --no-fund && npm run build)

rm -rf "$out"
mkdir -p "$out"
cp "$web_dir"/tdweb/dist/* "$out/"
{
  echo "tdweb built from official TDLib sources by tool/tdweb/build.sh."
  echo
  echo "TDLib     $TDLIB_VERSION (tdlib/td@$TDLIB_COMMIT)"
  echo "emsdk     $EMSDK_VERSION"
  echo "OpenSSL   $OPENSSL_TAG"
  echo "node      $(node --version)"
  if [ -n "${GITHUB_RUN_ID:-}" ]; then
    echo "CI run    $GITHUB_SERVER_URL/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID"
  fi
  echo
  echo "SHA-256:"
  (cd "$out" && for f in *; do
    [ "$f" = PROVENANCE.txt ] && continue
    echo "$(sha256 "$f")  $f"
  done)
} >"$out/PROVENANCE.txt"
log "tdweb is in $out"
cat "$out/PROVENANCE.txt"
