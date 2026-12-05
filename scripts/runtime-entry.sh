#!/system/bin/sh
set -eu
prefix=/data/data/com.termux/files/usr
base=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
device=$base/device-runtime
stock=${CODEXHOST_STOCK_CODEX:-$prefix/bin/codex}
if [ -z "${CODEXHOST_STOCK_CODEX:-}" ] && [ -x "$device/codex-current/bin/codex" ]; then
  stock=$device/codex-current/bin/codex
fi
case "${0##*/}" in
  codex)
    if [ -x "$device/codex" ]; then exec "$device/codex" "$@"; fi
    exec "$stock" "$@"
    ;;
  node|harness-node)
    if [ -x "$device/harness-node" ]; then exec "$device/harness-node" "$@"; fi
    for argument do
      if [ "$argument" = --codexhost-shared-host ]; then
        if [ -x "$device/codex" ]; then stock=$device/codex; fi
        if [ -x "$stock" ]; then set -- "$@" --stock-codex "$stock"; fi
        set -- "$@" --codex-home "${CODEX_HOME:-$base/data/codex}"
        break
      fi
    done
    ;;
esac
if [ -x "$device/termux-node" ]; then exec "$device/termux-node" "$@"; fi
if [ -z "${CODEXHOST_BROWSER_EXECUTABLE:-}" ] && [ -x "$prefix/bin/chromium-browser" ]; then
  export CODEXHOST_BROWSER_EXECUTABLE="$prefix/bin/chromium-browser"
fi
exec "$prefix/bin/node" "$@"
