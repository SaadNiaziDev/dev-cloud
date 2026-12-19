#!/bin/bash
# Installs a DevCloud preview from its GitHub release.
#   curl -fsSL https://github.com/SaadNiaziDev/dev-cloud/releases/download/<tag>/install.sh | bash
# Downloads the DMG and its checksum file, refuses a mismatch, copies DevCloud.app to
# /Applications (or ~/Applications when that isn't writable) and opens it. Installs nothing else.
set -euo pipefail

TAG="${DEVCLOUD_TAG:-__TAG__}"
BASE="https://github.com/SaadNiaziDev/dev-cloud/releases/download/$TAG"
fail() { echo "DevCloud install: $*" >&2; exit 1; }

[ "$(uname -s)" = Darwin ] || fail "DevCloud runs on macOS."
major="$(sw_vers -productVersion | cut -d. -f1)"
[ "$major" -ge 14 ] || fail "DevCloud needs macOS 14 or later; this Mac has $(sw_vers -productVersion)."

if [ -n "${DEVCLOUD_INSTALL_DIR:-}" ]; then
    dest="$DEVCLOUD_INSTALL_DIR"
elif [ -w /Applications ]; then
    dest=/Applications
else
    dest="$HOME/Applications"
fi
mkdir -p "$dest"

work="$(mktemp -d)"
mounted=""
cleanup() { [ -n "$mounted" ] && hdiutil detach -quiet "$mounted" 2>/dev/null; rm -rf "$work"; }
trap cleanup EXIT

echo "Downloading DevCloud ($TAG)…"
curl -fsSL --proto '=https' --retry 3 "$BASE/DevCloud.dmg" -o "$work/DevCloud.dmg" || fail "download failed."
curl -fsSL --proto '=https' --retry 3 "$BASE/SHA256SUMS" -o "$work/SHA256SUMS" || fail "checksum download failed."
expected="$(awk '$2 == "DevCloud.dmg" || $2 == "*DevCloud.dmg" {print $1}' "$work/SHA256SUMS")"
actual="$(shasum -a 256 "$work/DevCloud.dmg" | awk '{print $1}')"
[ -n "$expected" ] && [ "$expected" = "$actual" ] || fail "checksum mismatch; nothing was installed."
echo "Checksum verified."

mounted="$work/mount"
hdiutil attach -nobrowse -readonly -quiet -mountpoint "$mounted" "$work/DevCloud.dmg" || fail "could not open the disk image."
[ -d "$mounted/DevCloud.app" ] || fail "the disk image has no DevCloud.app."
codesign --verify --deep --strict "$mounted/DevCloud.app" 2>/dev/null || fail "the app's signature is invalid; nothing was installed."

osascript -e 'tell application id "dev.devcloud.desktop.mac" to quit' >/dev/null 2>&1 || true
rm -rf "$dest/DevCloud.app"
ditto "$mounted/DevCloud.app" "$dest/DevCloud.app"
echo "Installed $dest/DevCloud.app"
[ -n "${DEVCLOUD_NO_OPEN:-}" ] || open "$dest/DevCloud.app"
