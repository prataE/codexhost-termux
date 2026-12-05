# codexhost-termux

Run CodexHost on Android ARM64 with Termux Node and the Termux glibc loader. Every six hours, GitHub Actions checks the latest stable release from [BytePioneer-AI/codex-host](https://github.com/BytePioneer-AI/codex-host/releases). It verifies the official archive digest, adapts it for Termux, and publishes the same version to [this repository's Releases](https://github.com/prataE/codexhost-termux/releases). The native launcher, shim and updater come from the upstream binary release.

## Install and start

From a checkout of this repository in Termux:

```sh
pkg install glibc-repo
pkg install glibc-runner nodejs curl tar coreutils findutils
sh scripts/install.sh
base="${CODEXHOST_BASE:-$HOME/.codexhost-termux}"
"$base/start.sh"
"$base/status.sh"
```

The installer uses the standard Termux prefix, verifies the GitHub asset SHA-256 and installs into `$base/launcher`. By default the Web service listens on `127.0.0.1:4497`. Set `CODEXHOST_BASE`, `CODEXHOST_HOST` or `CODEXHOST_PORT` to override these defaults. Use `CODEXHOST_VERSION=vX.Y.Z` to bootstrap a specific published version. Chromium is optional for browser tools.

## Update

Use the update control in CodexHost, or run `"$base/run-cli.sh" update`. Both use the Termux release channel. The updater replaces `launcher/`, then restarts the services. Account data and device-specific scripts belong in the sibling directories `data/` and `device-runtime/`.

When migrating from the original installer, stage a fresh install in a separate base first. Stop the old services, back up the old launcher and helpers, and copy custom `codex`, `harness-node` and `termux-node` scripts from the old `launcher/runtime/` to `device-runtime/`. Move the staged launcher and four shell helpers into the original base and run `start.sh` there. Keep the original `data/` and the old installation for rollback.

### Update the Termux-native Codex CLI

For a package-managed Codex CLI, run `pkg install codex` in Termux to install or upgrade it. For a root-owned CodexHost deployment, install the updater's dependencies as the Termux user, then run the bundled updater as the owner of the deployment.

```sh
pkg install curl coreutils dpkg gpgv gzip termux-keyring util-linux git libc++ openssl
```

```sh
"$base/launcher/runtime/update-codex.sh"
```

The script verifies the Termux repository signature and package digest, then selects the complete ARM64 runtime for new Codex processes. Running processes keep their previous version. A custom `device-runtime/codex` wrapper takes precedence and can start `device-runtime/codex-current/bin/codex` to use the managed runtime.
