#!/usr/bin/env bash
# Checks a tdweb directory (default web/tdweb) against the SHA-256 list in
# its PROVENANCE.txt, and that it holds no other files.
set -euo pipefail

dir="${1:-web/tdweb}"
provenance="$dir/PROVENANCE.txt"
[ -f "$provenance" ] || { echo "$provenance is missing" >&2; exit 1; }

sha256() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | cut -d' ' -f1
  else
    shasum -a 256 "$1" | cut -d' ' -f1
  fi
}

listed="$(sed -n '/^SHA-256:$/,$p' "$provenance" | sed 1d)"
[ -n "$listed" ] || { echo "$provenance lists no files" >&2; exit 1; }

status=0
while read -r want name; do
  [ -n "$name" ] || continue
  if [ ! -f "$dir/$name" ]; then
    echo "missing: $name" >&2
    status=1
  elif [ "$(sha256 "$dir/$name")" != "$want" ]; then
    echo "changed: $name" >&2
    status=1
  fi
done <<<"$listed"

for f in "$dir"/*; do
  name="$(basename "$f")"
  [ "$name" = PROVENANCE.txt ] && continue
  if ! grep -q "  $name\$" <<<"$listed"; then
    echo "not in PROVENANCE.txt: $name" >&2
    status=1
  fi
done

if [ "$status" -eq 0 ]; then
  echo "$dir matches $provenance"
fi
exit "$status"
