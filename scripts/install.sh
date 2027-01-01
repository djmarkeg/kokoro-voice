#!/bin/bash
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SOURCE="$DIR/KokoroVoice.app"
APP=/Applications/KokoroVoice.app
REL=Contents/PlugIns/KokoroVoiceExtension.appex
ID=com.kokorovoice.app.extension
BACKUP=""
STAGE=""
MOVED=0
PLACED=0
SUCCESS=0
finish() {
    rc=$?
    trap - EXIT
    if [ "$SUCCESS" = 0 ]; then
        echo 'Installation did not complete. Attempting recovery.'
        if [ "$PLACED" = 1 ]; then
            pluginkit -r "$APP/$REL" || true
            mv "$APP" "$STAGE/Failed-KokoroVoice.app" || true
        fi
        if [ "$MOVED" = 1 ] && [ ! -e "$APP" ]; then
            mv "$BACKUP/KokoroVoice.app" "$APP" && pluginkit -a "$APP/$REL" || true
        elif [ -n "$BACKUP" ] && [ -d "$APP/$REL" ]; then
            pluginkit -a "$APP/$REL" || true
        fi
        echo "Recovery files (if any): ${BACKUP:-none} ${STAGE:-none}"
    fi
    if [ -n "$STAGE" ]; then rmdir "$STAGE" 2>/dev/null || true; fi
    exit "$rc"
}
trap finish EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
[ "$(id -u)" != 0 ] || { echo 'Run as your normal user, not root.'; exit 1; }
[ "$(uname -m)" = arm64 ] || { echo 'Apple Silicon required.'; exit 1; }
VERSION=$(sw_vers -productVersion)
[ "${VERSION%%.*}" -ge 15 ] || { echo 'macOS 15 or later required.'; exit 1; }
[ -w /Applications ] || { echo 'An account with write access to Applications is required.'; exit 1; }
[ ! -L "$APP" ] || { echo 'Unexpected symbolic link at installation path.'; exit 1; }
[ ! -e "$APP" ] || [ -d "$APP/$REL" ] || { echo 'Unexpected existing application; refusing to replace it.'; exit 1; }
codesign --verify --deep --strict "$SOURCE"
RES="$SOURCE/$REL/Contents/Resources"
printf '%s  %s\n' 4e9ecdf03b8b6cf906070390237feda473dc13327cb8d56a43deaa374c02acd8 "$RES/kokoro-v1_0.safetensors" b195dec592ee024f57ddc5bf481464596082ba60998a2a295eba90bfc1064f4b "$RES/voices/bm_daniel.safetensors" | shasum -a 256 -c
[ "$(find "$RES/voices" -name '*.safetensors' -type f | wc -l | tr -d ' ')" = 18 ]
echo 'Quit KokoroVoice and System Settings before continuing.'
echo 'This installs the locally built, non-notarised app, removes quarantine only from its staged copy, and backs up any existing installation.'
read -r -p 'Continue? [y/N] ' answer
case "$answer" in y|Y|yes|YES) ;; *) SUCCESS=1; exit 0;; esac
if pgrep -x KokoroVoice >/dev/null; then echo 'Quit KokoroVoice first.'; exit 1; fi
STAGE=$(mktemp -d /Applications/.KokoroVoice-stage.XXXXXXXX)
ditto "$SOURCE" "$STAGE/KokoroVoice.app"
if xattr -r "$STAGE/KokoroVoice.app" | grep com.apple.quarantine >/dev/null; then
    xattr -dr com.apple.quarantine "$STAGE/KokoroVoice.app"
fi
codesign --verify --deep --strict "$STAGE/KokoroVoice.app"
if [ -d "$APP" ]; then
    BACKUP=$(mktemp -d "$HOME/Desktop/KokoroVoice-backup.XXXXXXXX")
    pluginkit -r "$APP/$REL"
    mv "$APP" "$BACKUP/"
    MOVED=1
fi
mv "$STAGE/KokoroVoice.app" "$APP"
PLACED=1
codesign --verify --deep --strict "$APP"
pluginkit -a "$APP/$REL"
registered=0
for attempt in 1 2 3 4 5; do
    result=$(pluginkit -m -A -D -vv -i "$ID")
    if printf '%s\n' "$result" | grep -Fq "Path = $APP/$REL"; then registered=1; break; fi
    sleep 2
done
[ "$registered" = 1 ] || { echo 'Extension registration not confirmed.'; exit 1; }
SUCCESS=1
echo "Installation and extension registration complete. Backup: ${BACKUP:-none}"
open "$APP" || echo 'Open KokoroVoice from Applications manually.'
echo 'Select Kokoro Daniel in System Settings > Accessibility > Read & Speak. Test selected text with Option-Esc.'
