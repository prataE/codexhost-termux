# codexhost-termux

Lightweight Termux installer, runtime wrappers, and hot-patches for running upstream [BytePioneer-AI/codex-host](https://github.com/BytePioneer-AI/codex-host) (`linux-arm64` release) on Android Termux.

Instead of maintaining a heavy full-source fork against fast-moving upstream releases, this repository keeps only the minimal Termux adaptation layer:

1. **Release installer & upgrader (`scripts/install.sh`)**: Downloads an official `codexhost-<ver>-linux-arm64.tar.gz` release, patches the ELF dynamic linker via `patchelf` to Termux's glibc loader (`ld-linux-aarch64.so.1`), applies minimal Termux hot-patches, and wires up `launcher/` symlinks and wrapper scripts.
2. **Playwright Android platform patch (`scripts/patch-playwright.mjs`)**: Idempotently patches `playwright-core/lib/coreBundle.js` so cache and daemon session directory lookups recognize Termux Node's `process.platform === "android"` alongside `"linux"`.
3. **Runtime wrappers**:
   - `run-cli.sh`: Launches `codexhost` through Termux `grun --no-linker` with isolated XDG / `CODEX_HOME` / `CODEXHOST_DATA_DIR` paths.
   - `launcher/runtime/termux-node`: Runs Termux's native `node` and exports `CODEXHOST_BROWSER_EXECUTABLE` when Termux Chromium is installed.
   - `launcher/runtime/harness-node`: Injects `--stock-codex` and `--codex-home` when launching `--codexhost-shared-host`.
   - `start.sh` / `stop.sh` / `status.sh`: Convenience lifecycle helpers.

## Prerequisites (Termux)

Install the required packages in Termux:

```bash
pkg update
pkg install -y glibc-repo
pkg install -y glibc-runner patchelf nodejs curl tar
# Optional: Chromium for browser tooling
pkg install -y x11-repo && pkg install -y chromium
```

Verify the glibc loader exists:

```bash
ls -l "$PREFIX/glibc/lib/ld-linux-aarch64.so.1"
```

## Quick Start

Install the latest upstream release into `$HOME/.codexhost-termux` (override with `CODEXHOST_BASE` if deploying under `/data/adb/...` or another path):

```bash
./scripts/install.sh
```

Or pin a specific upstream version:

```bash
CODEXHOST_VERSION=v0.31.0 ./scripts/install.sh
```

Start / check / stop the background Web service:

```bash
"$HOME/.codexhost-termux/start.sh"
"$HOME/.codexhost-termux/status.sh"
"$HOME/.codexhost-termux/stop.sh"
```

## Configuration Environment Variables

| Variable | Default | Description |
| --- | --- | --- |
| `CODEXHOST_BASE` | `$HOME/.codexhost-termux` | Installation root directory (`data/`, `launcher/`, `v<ver>/`) |
| `CODEXHOST_VERSION` | `latest` | Upstream release tag (e.g. `v0.31.0`) |
| `CODEXHOST_REPO` | `BytePioneer-AI/codex-host` | Upstream GitHub repo for downloading release tarballs |
| `TERMUX_PREFIX` | `${PREFIX:-/data/data/com.termux/files/usr}` | Termux `$PREFIX` path |
| `CODEXHOST_HOST` | `127.0.0.1` | Bind host for `start.sh` |
| `CODEXHOST_PORT` | `4497` | Bind port for `start.sh` |
| `CODEXHOST_BROWSER_EXECUTABLE` | `$TERMUX_PREFIX/bin/chromium-browser` (if present) | Browser binary path passed to Node |
| `CODEXHOST_STOCK_CODEX` | `$TERMUX_PREFIX/bin/codex` (if present) | Optional custom `codex` CLI wrapper/binary path |

## Known Upstream Issue (Battery / Idle CPU on Linux/Android)

Upstream `codexhost` (`crates/platform/src/process_supervision.rs`) currently runs a full `/proc` scan every 100 ms in both `host serve` and `web-service serve` on Linux (only macOS was optimized in commit `fcca4844`). On Android devices with 1,000+ processes, this causes significant idle CPU and battery drain while running in the background.

- General Linux/Android supervision fixes are tracked and submitted upstream via [`prataE/codex-host`](https://github.com/prataE/codex-host).
- Until upstream merges the Linux supervision fix, stop the service via `stop.sh` when not in use, or drop a patched `linux-arm64` `codexhost` binary into `$CODEXHOST_BASE/launcher/bin/codexhost` and re-run `patchelf`.
