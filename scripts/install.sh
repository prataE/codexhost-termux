#!/usr/bin/env sh
set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
TERMUX_PREFIX="${TERMUX_PREFIX:-${PREFIX:-/data/data/com.termux/files/usr}}"
CODEXHOST_BASE="${CODEXHOST_BASE:-$HOME/.codexhost-termux}"
CODEXHOST_REPO="${CODEXHOST_REPO:-BytePioneer-AI/codex-host}"
CODEXHOST_VERSION="${CODEXHOST_VERSION:-latest}"
CODEXHOST_HOST="${CODEXHOST_HOST:-127.0.0.1}"
CODEXHOST_PORT="${CODEXHOST_PORT:-4497}"

GLIBC_LOADER="$TERMUX_PREFIX/glibc/lib/ld-linux-aarch64.so.1"
NODE_BIN="$TERMUX_PREFIX/bin/node"
GRUN_BIN="$TERMUX_PREFIX/bin/grun"

require_cmd() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "Error: missing required command '$1'. Install it in Termux first." >&2
    exit 1
  fi
}

require_cmd curl
require_cmd tar
require_cmd patchelf

if [ ! -x "$GLIBC_LOADER" ]; then
  echo "Error: glibc loader not found at $GLIBC_LOADER" >&2
  echo "Run: pkg install -y glibc-repo && pkg install -y glibc-runner" >&2
  exit 1
fi

if [ ! -x "$GRUN_BIN" ]; then
  echo "Error: grun not found at $GRUN_BIN (install glibc-runner)" >&2
  exit 1
fi

if [ ! -x "$NODE_BIN" ]; then
  echo "Error: node not found at $NODE_BIN (install nodejs)" >&2
  exit 1
fi

if [ "$CODEXHOST_VERSION" = "latest" ]; then
  echo "[install] Resolving latest release tag from $CODEXHOST_REPO ..."
  TAG=$(curl -fsSL "https://api.github.com/repos/$CODEXHOST_REPO/releases/latest" \
    | sed -n 's/.*"tag_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' \
    | head -n 1)
  if [ -z "$TAG" ]; then
    echo "Error: failed to resolve latest tag from GitHub API" >&2
    exit 1
  fi
else
  case "$CODEXHOST_VERSION" in
    v*) TAG="$CODEXHOST_VERSION" ;;
    *)  TAG="v$CODEXHOST_VERSION" ;;
  esac
fi

VER="${TAG#v}"
ASSET="codexhost-${VER}-linux-arm64.tar.gz"
DOWNLOAD_URL="https://github.com/$CODEXHOST_REPO/releases/download/${TAG}/${ASSET}"
RELEASE_DIR="$CODEXHOST_BASE/${TAG}-termux"
TMP_DIR="$CODEXHOST_BASE/.tmp-install-$$"

cleanup() {
  rm -rf "$TMP_DIR"
}
trap cleanup EXIT INT TERM

mkdir -p "$CODEXHOST_BASE/data" "$CODEXHOST_BASE/launcher/bin" "$CODEXHOST_BASE/launcher/runtime" "$TMP_DIR"

echo "[install] Downloading $DOWNLOAD_URL ..."
curl -fL --progress-bar "$DOWNLOAD_URL" -o "$TMP_DIR/$ASSET"

echo "[install] Extracting $ASSET ..."
mkdir -p "$TMP_DIR/extracted"
tar -xzf "$TMP_DIR/$ASSET" -C "$TMP_DIR/extracted"

# Handle both flat tarballs and single top-level directory tarballs.
if [ -d "$TMP_DIR/extracted/app" ] && [ -x "$TMP_DIR/extracted/bin/codexhost" ]; then
  SRC_ROOT="$TMP_DIR/extracted"
else
  SRC_ROOT=$(find "$TMP_DIR/extracted" -mindepth 1 -maxdepth 2 -type d -name app | head -n 1)
  if [ -z "$SRC_ROOT" ]; then
    echo "Error: unexpected archive layout (could not locate app/ directory)" >&2
    exit 1
  fi
  SRC_ROOT=$(dirname "$SRC_ROOT")
fi

rm -rf "$RELEASE_DIR"
mv "$SRC_ROOT" "$RELEASE_DIR"

echo "[install] Applying playwright-core Android platform patch ..."
"$NODE_BIN" "$SCRIPT_DIR/patch-playwright.mjs" "$RELEASE_DIR"

echo "[install] Patching ELF interpreter on codexhost launcher binary ..."
cp "$RELEASE_DIR/bin/codexhost" "$CODEXHOST_BASE/launcher/bin/codexhost.new"
chmod 700 "$CODEXHOST_BASE/launcher/bin/codexhost.new"
patchelf --set-interpreter "$GLIBC_LOADER" "$CODEXHOST_BASE/launcher/bin/codexhost.new"
mv -f "$CODEXHOST_BASE/launcher/bin/codexhost.new" "$CODEXHOST_BASE/launcher/bin/codexhost"

ln -sfn "$RELEASE_DIR/app" "$CODEXHOST_BASE/launcher/app"
if [ -d "$RELEASE_DIR/libexec" ]; then
  ln -sfn "$RELEASE_DIR/libexec" "$CODEXHOST_BASE/launcher/libexec"
fi
ln -sfn "$NODE_BIN" "$CODEXHOST_BASE/launcher/runtime/node"

cat > "$CODEXHOST_BASE/launcher/runtime/termux-node" <<EOF
#!/usr/bin/env sh
if [ -z "\${CODEXHOST_BROWSER_EXECUTABLE:-}" ] && [ -x "$TERMUX_PREFIX/bin/chromium-browser" ]; then
  export CODEXHOST_BROWSER_EXECUTABLE="$TERMUX_PREFIX/bin/chromium-browser"
fi
exec "$NODE_BIN" "\$@"
EOF

cat > "$CODEXHOST_BASE/launcher/runtime/harness-node" <<EOF
#!/usr/bin/env sh
set -eu
base="$CODEXHOST_BASE"
stock_codex="\${CODEXHOST_STOCK_CODEX:-$TERMUX_PREFIX/bin/codex}"
if [ -x "$CODEXHOST_BASE/launcher/runtime/codex" ]; then
  stock_codex="$CODEXHOST_BASE/launcher/runtime/codex"
fi
for argument do
  if [ "\$argument" = --codexhost-shared-host ]; then
    if [ -x "\$stock_codex" ]; then
      set -- "\$@" --stock-codex "\$stock_codex" --codex-home "\$base/data/codex"
    else
      set -- "\$@" --codex-home "\$base/data/codex"
    fi
    break
  fi
done
exec "\$base/launcher/runtime/termux-node" "\$@"
EOF

cat > "$CODEXHOST_BASE/run-cli.sh" <<EOF
#!/usr/bin/env sh
set -eu
umask 077
base="$CODEXHOST_BASE"
data="\$base/data"
export PREFIX="$TERMUX_PREFIX"
export PATH="\$PREFIX/bin:/system/bin:\${PATH:-}"
export HOME="\$data/home"
export TMPDIR="\$data/tmp"
export XDG_CONFIG_HOME="\$data/config"
export XDG_CACHE_HOME="\$data/cache"
export XDG_DATA_HOME="\$data/xdg-data"
export CODEX_HOME="\$data/codex"
export CODEXHOST_DATA_DIR="\$data"
mkdir -p "\$HOME" "\$TMPDIR" "\$XDG_CONFIG_HOME" "\$XDG_CACHE_HOME" "\$XDG_DATA_HOME" "\$CODEX_HOME"
exec "\$PREFIX/bin/grun" --no-linker "\$base/launcher/bin/codexhost" "\$@"
EOF

cat > "$CODEXHOST_BASE/start.sh" <<EOF
#!/usr/bin/env sh
set -eu
base="$CODEXHOST_BASE"
host="\${CODEXHOST_HOST:-$CODEXHOST_HOST}"
port="\${CODEXHOST_PORT:-$CODEXHOST_PORT}"
exec "\$base/run-cli.sh" web --node "\$base/launcher/runtime/harness-node" --host "\$host" --port "\$port" --background "\$@"
EOF

cat > "$CODEXHOST_BASE/status.sh" <<EOF
#!/usr/bin/env sh
exec "$CODEXHOST_BASE/run-cli.sh" status "\$@"
EOF

cat > "$CODEXHOST_BASE/stop.sh" <<EOF
#!/usr/bin/env sh
exec "$CODEXHOST_BASE/run-cli.sh" stop "\$@"
EOF

chmod 700 \
  "$CODEXHOST_BASE/launcher/runtime/termux-node" \
  "$CODEXHOST_BASE/launcher/runtime/harness-node" \
  "$CODEXHOST_BASE/run-cli.sh" \
  "$CODEXHOST_BASE/start.sh" \
  "$CODEXHOST_BASE/status.sh" \
  "$CODEXHOST_BASE/stop.sh"

echo "[install] Installed codexhost $TAG into $CODEXHOST_BASE"
echo "[install] Start with: $CODEXHOST_BASE/start.sh"
