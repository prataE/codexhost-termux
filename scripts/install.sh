#!/usr/bin/env sh
set -eu
umask 077

PREFIX_FIXED=/data/data/com.termux/files/usr
REPO=prataE/codexhost-termux
BASE_INPUT=${CODEXHOST_BASE:-${HOME:?HOME is not set}/.codexhost-termux}
VERSION=${CODEXHOST_VERSION:-latest}
HOST=${CODEXHOST_HOST:-127.0.0.1}
PORT=${CODEXHOST_PORT:-4497}

fail() { echo "Error: $*" >&2; exit 1; }

[ "${PREFIX:-}" = "$PREFIX_FIXED" ] || fail "standard Termux PREFIX required: $PREFIX_FIXED"
[ -x "$PREFIX_FIXED/glibc/lib/ld-linux-aarch64.so.1" ] || fail "install Termux glibc before running the installer"
case "$PORT" in ''|*[!0-9]*) fail "CODEXHOST_PORT must be 1..65535" ;; esac
[ "$PORT" -ge 1 ] && [ "$PORT" -le 65535 ] || fail "CODEXHOST_PORT must be 1..65535"
case "$HOST" in ''|*[!A-Za-z0-9.:%_-]*) fail "CODEXHOST_HOST contains unsupported characters" ;; esac
for cmd in awk curl dirname find grep mktemp mv node sed sha256sum tar tr; do
  command -v "$cmd" >/dev/null 2>&1 || fail "missing required command: $cmd"; done
[ "$VERSION" = latest ] ||
  printf '%s\n' "$VERSION" | grep -Eq '^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$' ||
  fail "CODEXHOST_VERSION must be latest or a stable vX.Y.Z tag"

[ -e "$BASE_INPUT" ] && [ ! -d "$BASE_INPUT" ] && fail "base is not a directory: $BASE_INPUT"
mkdir -p "$BASE_INPUT"
BASE=$(CDPATH= cd "$BASE_INPUT" && pwd -P)
MARKER=$BASE/.codexhost-termux-release

if [ -e "$BASE/launcher" ] || [ -L "$BASE/launcher" ]; then
  if [ -f "$MARKER" ]; then
    echo "[install] Existing launcher found. Use CodexHost's built-in update channel."
  else
    echo "[install] Legacy launcher found. Stop it, keep data/, copy custom wrappers to $BASE/device-runtime/, then move the legacy layout away and rerun." >&2
  fi
  exit 1
fi

[ -e "$BASE/data" ] && [ ! -d "$BASE/data" ] && fail "$BASE/data is not a directory"
for helper in run-cli.sh start.sh status.sh stop.sh; do
  [ ! -e "$BASE/$helper" ] && [ ! -L "$BASE/$helper" ] ||
    fail "refusing to overwrite existing helper: $BASE/$helper"; done

LOCK=$BASE/.codexhost-termux.lock
mkdir "$LOCK" 2>/dev/null || fail "another install is running or the lock exists: $LOCK"
TMP=
cleanup() {
  [ -z "$TMP" ] || rm -rf "$TMP"
  rmdir "$LOCK" 2>/dev/null || :
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

[ ! -e "$BASE/launcher" ] && [ ! -L "$BASE/launcher" ] || fail "launcher appeared during installation"
for helper in run-cli.sh start.sh status.sh stop.sh; do
  [ ! -e "$BASE/$helper" ] && [ ! -L "$BASE/$helper" ] ||
    fail "helper appeared during installation: $helper"; done

TMP=$(mktemp -d "$BASE/.codexhost-termux-install.XXXXXX")
API=https://api.github.com/repos/$REPO/releases/latest
[ "$VERSION" = latest ] || API=https://api.github.com/repos/$REPO/releases/tags/$VERSION
curl -fsSL --proto '=https' \
  -H 'Accept: application/vnd.github+json' \
  -H 'X-GitHub-Api-Version: 2022-11-28' \
  "$API" -o "$TMP/release.json" || fail "cannot read release metadata"

INFO=$(node - "$TMP/release.json" "$VERSION" <<'NODE'
const fs = require("fs");
const [file, requested] = process.argv.slice(2);
const release = JSON.parse(fs.readFileSync(file, "utf8"));
const stable = /^v(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)$/u;
if (!release || release.draft !== false || release.prerelease !== false ||
    typeof release.tag_name !== "string" || !stable.test(release.tag_name) ||
    (requested !== "latest" && requested !== release.tag_name)) {
  throw Error("release metadata is not the requested formal stable release");
}
const name = `codexhost-${release.tag_name.slice(1)}-linux-arm64.tar.gz`;
const matches = Array.isArray(release.assets) ? release.assets.filter((asset) => asset?.name === name) : [];
const url = `https://github.com/prataE/codexhost-termux/releases/download/${release.tag_name}/${name}`;
if (matches.length !== 1 || matches[0].browser_download_url !== url ||
    !/^sha256:[0-9a-f]{64}$/u.test(matches[0].digest || "")) {
  throw Error("release asset name, URL, or sha256 digest does not match");
}
process.stdout.write([release.tag_name, matches[0].browser_download_url, matches[0].digest].join("\t"));
NODE
) || fail "invalid release metadata"

TAB=$(printf '\t')
IFS=$TAB read -r TAG URL DIGEST <<EOF
$INFO
EOF
ASSET=${URL##*/}
curl -fL --proto '=https' --retry 3 --retry-delay 2 "$URL" -o "$TMP/$ASSET" || fail "cannot download $ASSET"
ACTUAL=$(sha256sum "$TMP/$ASSET" | awk '{print $1}')
[ "$ACTUAL" = "${DIGEST#sha256:}" ] || fail "sha256 mismatch for $ASSET"

mkdir "$TMP/extracted"
tar -xzf "$TMP/$ASSET" -C "$TMP/extracted" || fail "cannot extract $ASSET"
[ "$(find "$TMP/extracted" -mindepth 1 -maxdepth 1 | wc -l | tr -d ' ')" -eq 1 ] ||
  fail "archive must contain one top-level directory"
ROOT=$(find "$TMP/extracted" -mindepth 1 -maxdepth 1)
[ -d "$ROOT" ] && [ ! -L "$ROOT" ] || fail "invalid archive top-level entry"
for file in bin/codexhost libexec/codexhost-shim libexec/codexhost-updater \
  runtime/node runtime/harness-node runtime/termux-node runtime/codex; do
  [ -f "$ROOT/$file" ] && [ -x "$ROOT/$file" ] || fail "missing executable: $file"; done
[ -f "$ROOT/app/codexhost-distribution.json" ] || fail "missing distribution metadata"

mkdir "$TMP/helpers"
cat > "$TMP/helpers/run-cli.sh" <<EOF
#!/system/bin/sh
set -eu
umask 077
base=\$(CDPATH= cd -- "\$(dirname -- "\$0")" && pwd)
data=\$base/data
export PREFIX=$PREFIX_FIXED
export PATH="\$base/device-runtime/bin:\$PREFIX/bin:/system/bin:/system/xbin"
export HOME="\$data/home"
export TMPDIR="\$data/tmp"
export TMP="\$data/tmp"
export XDG_CONFIG_HOME="\$data/config"
export XDG_CACHE_HOME="\$data/cache"
export XDG_DATA_HOME="\$data/xdg-data"
export XDG_STATE_HOME="\$data/state"
export XDG_RUNTIME_DIR="\$data/run"
export CODEX_HOME="\$data/codex"
export CODEXHOST_BASE="\$base"
export CODEXHOST_DATA_DIR="\$data"
mkdir -p "\$HOME" "\$TMPDIR" "\$XDG_CONFIG_HOME" "\$XDG_CACHE_HOME" \
  "\$XDG_DATA_HOME" "\$XDG_STATE_HOME" "\$XDG_RUNTIME_DIR" "\$CODEX_HOME"
exec "\$base/launcher/bin/codexhost" "\$@"
EOF
cat > "$TMP/helpers/start.sh" <<EOF
#!/system/bin/sh
set -eu
base=\$(CDPATH= cd -- "\$(dirname -- "\$0")" && pwd)
host=\${CODEXHOST_HOST:-$HOST}
port=\${CODEXHOST_PORT:-$PORT}
case "\$port" in ''|*[!0-9]*) exit 1 ;; esac
[ "\$port" -ge 1 ] && [ "\$port" -le 65535 ] || exit 1
exec "\$base/run-cli.sh" web --node "\$base/launcher/runtime/harness-node" \
  --host "\$host" --port "\$port" --background "\$@"
EOF
cat > "$TMP/helpers/status.sh" <<'EOF'
#!/system/bin/sh
exec "$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)/run-cli.sh" status "$@"
EOF
cat > "$TMP/helpers/stop.sh" <<'EOF'
#!/system/bin/sh
exec "$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)/run-cli.sh" stop "$@"
EOF
chmod 700 "$TMP/helpers/"*.sh

for helper in run-cli.sh start.sh status.sh stop.sh; do
  [ ! -e "$BASE/$helper" ] && [ ! -L "$BASE/$helper" ] ||
    fail "refusing to overwrite existing helper: $BASE/$helper"; done
mv -T -n "$ROOT" "$BASE/launcher"
[ ! -e "$ROOT" ] || fail "launcher appeared during installation"
for helper in run-cli.sh start.sh status.sh stop.sh; do
  mv -T -n "$TMP/helpers/$helper" "$BASE/$helper"
  [ ! -e "$TMP/helpers/$helper" ] ||
    fail "refusing to overwrite existing helper: $BASE/$helper"
done
[ -d "$BASE/data" ] || mkdir "$BASE/data"
[ ! -e "$MARKER" ] && [ ! -L "$MARKER" ] || fail "release marker appeared during installation"
printf 'format=1\nversion=%s\nasset=%s\n' "$TAG" "$ASSET" > "$MARKER"
chmod 600 "$MARKER"
echo "[install] Installed $TAG"
echo "[install] Start with: $BASE/start.sh"
