#!/usr/bin/env bash
set -euo pipefail

# The workflow verifies the upstream asset digest before invoking this script.
archive=$(realpath "${1:?expected upstream archive}")
tag=${2:?expected version tag}
[[ $tag =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]
name=codexhost-${tag#v}-linux-arm64
out=$(realpath -m "${3:?expected output directory}")
scripts=$(cd "$(dirname "$0")" && pwd)
stage=$(mktemp -d)
trap 'rm -rf -- "$stage"' EXIT
tar --extract --gzip --no-same-owner --file "$archive" --directory "$stage"
root=$stage/$name
node -e '
  const [root, version] = process.argv.slice(1);
  const meta = require(root + "/app/codexhost-distribution.json");
  if (meta.version !== version || meta.target !== "linux-arm64" ||
      meta.schemaVersion !== 1 || meta.distribution !== "installer")
    throw Error("unexpected upstream distribution metadata");
' "$root" "${tag#v}"

lib=/data/data/com.termux/files/usr/glibc/lib
for bin in bin/codexhost libexec/codexhost-shim libexec/codexhost-updater; do
  readelf -h "$root/$bin" | grep -q 'Machine:.*AArch64'
  patchelf --set-interpreter "$lib/ld-linux-aarch64.so.1" --set-rpath "$lib" "$root/$bin"
done
node "$scripts/patch-playwright.mjs" "$root"
node "$scripts/patch-update-channel.mjs" "$root"
for entry in node harness-node termux-node codex; do
  install -m 755 "$scripts/runtime-entry.sh" "$root/runtime/$entry"
done
install -m 755 "$scripts/update-codex.sh" "$root/runtime/update-codex.sh"
mkdir -p "$out"
tar --sort=name --mtime=@0 --owner=0 --group=0 --numeric-owner \
  -C "$stage" -czf "$stage/result.tar.gz" "$name"
mv "$stage/result.tar.gz" "$out/$name.tar.gz"
