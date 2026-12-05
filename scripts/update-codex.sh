#!/system/bin/sh
set -eu
umask 077

prefix=/data/data/com.termux/files/usr
export PATH="$prefix/bin:/system/bin:$PATH"
export SSL_CERT_FILE="${SSL_CERT_FILE:-$prefix/etc/tls/cert.pem}"
unset LD_LIBRARY_PATH

fail() { printf '[codex update] %s\n' "$*" >&2; exit 1; }

script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
launcher_dir=${script_dir%/*}
if [ -n "${CODEXHOST_BASE:-}" ]; then
  base=$CODEXHOST_BASE
elif [ -d "$script_dir/launcher" ]; then
  base=$script_dir
elif [ "${launcher_dir##*/}/${script_dir##*/}" = launcher/runtime ]; then
  base=${launcher_dir%/*}
else
  base=$HOME/.codexhost-termux
fi
[ -d "$base/launcher" ] || fail "CodexHost launcher not found in $base"
[ "$(getprop ro.product.cpu.abi)" = arm64-v8a ] || fail 'Android ARM64 is required'
for tool in curl dpkg-deb flock gpgv gzip sha256sum timeout; do
  command -v "$tool" >/dev/null 2>&1 || fail "missing required command: $tool"
done
base=$(CDPATH= cd -- "$base" && pwd)
runtime=$base/device-runtime
versions=$runtime/codex-versions
current=$runtime/codex-current
mkdir -p "$versions"

if [ "$#" -eq 0 ]; then
  if flock -n -E 73 "$runtime/.codex-update.lock" /system/bin/sh "$script_dir/${0##*/}" --locked; then
    exit 0
  else
    result=$?
    [ "$result" -ne 73 ] || fail 'another Codex update is running'
    exit "$result"
  fi
fi
[ "$#" -eq 1 ] && [ "$1" = --locked ] || fail 'usage: update-codex.sh'
[ ! -e "$current" ] || [ -L "$current" ] || fail "$current must be a symbolic link"
stage=$(mktemp -d "$versions/.update.XXXXXX")
trap 'rm -rf -- "$stage"' EXIT
trap 'exit 1' HUP INT TERM
export TMPDIR="$prefix/tmp"
mkdir "$stage/codex-home"

repo=https://packages.termux.dev/apt/termux-main
index=main/binary-aarch64/Packages.gz
fetch() {
  curl -fsSL --proto '=https' --retry 2 --connect-timeout 15 --max-time 300 "$1" -o "$2"
}
verify_sha256() {
  printf '%s  %s\n' "$1" "$2" | sha256sum -c -
}

fetch "$repo/dists/stable/InRelease" "$stage/InRelease"
set --
for key in "$prefix"/share/termux-keyring/*.gpg; do
  [ -r "$key" ] || fail 'Termux repository keyring is missing'
  set -- "$@" --keyring "$key"
done
gpgv "$@" "$stage/InRelease"
index_sha=$(awk -v path="$index" '
  /^SHA256:$/ { sha = 1; next }
  /^[^ ]/ { sha = 0 }
  sha && $3 == path { print $1 }
' "$stage/InRelease")
[ "${#index_sha}" -eq 64 ] || fail 'signed SHA-256 for the ARM64 package index is missing'
fetch "$repo/dists/stable/$index" "$stage/Packages.gz"
verify_sha256 "$index_sha" "$stage/Packages.gz"
gzip -d "$stage/Packages.gz"
awk -v RS='' -F '\n' '
  {
    package = version = arch = file = digest = ""
    for (i = 1; i <= NF; i++) {
      if ($i ~ /^Package: /) package = substr($i, 10)
      if ($i ~ /^Version: /) version = substr($i, 10)
      if ($i ~ /^Architecture: /) arch = substr($i, 15)
      if ($i ~ /^Filename: /) file = substr($i, 11)
      if ($i ~ /^SHA256: /) digest = substr($i, 9)
    }
    if (package == "codex" && arch == "aarch64") print version, file, digest
  }
' "$stage/Packages" > "$stage/package"
[ "$(wc -l < "$stage/package")" -eq 1 ] || fail 'expected one ARM64 Codex package in the signed index'
read -r version package_file package_sha < "$stage/package"
case "$version" in ''|*[!0-9A-Za-z.+~-]*) fail 'invalid package version' ;; esac
case "$package_file" in pool/main/c/codex/codex_*_aarch64.deb) ;; *) fail 'unexpected Codex package path' ;; esac
case "$package_sha" in *[!0-9a-f]*) fail 'invalid package SHA-256' ;; esac
[ "${#package_sha}" -eq 64 ] || fail 'missing package SHA-256'

release=$version-$(printf '%.12s' "$package_sha")
destination=$versions/$release
verify_runtime() {
  [ -x "$1/bin/codex" ] && [ -x "$1/bin/codex-code-mode-host" ] ||
    fail 'the runtime must contain both Codex executables'
  codex_version=$(CODEX_HOME="$stage/codex-home" timeout 20 "$1/bin/codex" --version)
  case "$codex_version" in
    "codex-cli $version"|"codex-cli ${version%-*}") ;;
    *) fail "unexpected Codex version: $codex_version" ;;
  esac
  timeout 20 "$1/bin/codex-code-mode-host" --help >/dev/null
}

if [ ! -d "$destination" ]; then
  fetch "$repo/$package_file" "$stage/codex.deb"
  verify_sha256 "$package_sha" "$stage/codex.deb"
  [ "$(dpkg-deb --field "$stage/codex.deb" Package)" = codex ] &&
    [ "$(dpkg-deb --field "$stage/codex.deb" Version)" = "$version" ] &&
    [ "$(dpkg-deb --field "$stage/codex.deb" Architecture)" = aarch64 ] || fail 'package metadata mismatch'
  dpkg-deb -x "$stage/codex.deb" "$stage/extracted"
  verify_runtime "$stage/extracted$prefix"
  mv -T -- "$stage/extracted$prefix" "$destination"
else
  verify_runtime "$destination"
fi

target=codex-versions/$release
if [ "$(readlink "$current" || :)" = "$target" ]; then
  printf '[codex update] %s is already selected.\n' "$version"
else
  ln -s "$target" "$stage/current"
  mv -Tf -- "$stage/current" "$current"
  printf '[codex update] Selected %s for new Codex processes.\n' "$version"
fi
