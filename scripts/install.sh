#!/bin/bash
# DMG launcher. All switches run as the console user.
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
umask 077
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT=/Applications
APP="$ROOT/KokoroVoice.app"
REL=Contents/PlugIns/KokoroVoiceExtension.appex
BIN="$REL/Contents/MacOS/KokoroVoiceExtension"
ID=com.kokorovoice.app.extension
MODE=${1:---install}
SOURCE="$DIR/KokoroVoice.app"
LOCK="$ROOT/.KokoroVoice-install.lock"
STAGE=""
BACKUP=""
COMMITTED=0
SWAPPING=0
HAD_APP=0

die() { echo "Stopped. $*" >&2; exit 1; }
bundle_id() { /usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$1/Contents/Info.plist"; }
identity() {
    [ -d "$1" ] && [ ! -L "$1" ] && [ ! -L "$1/$REL" ] &&
        [ "$(bundle_id "$1")" = com.kokorovoice.app ] &&
        [ "$(bundle_id "$1/$REL")" = "$ID" ] && [ -x "$1/$BIN" ] ||
        die "Unexpected bundle at $1"
}
verify() {
    identity "$1"
    codesign --verify --deep --strict "$1"
    local res="$1/$REL/Contents/Resources"
    [ "$(find "$res/voices" -type f -name '*.safetensors' | wc -l | tr -d ' ')" = 18 ] ||
        die 'Expected 18 voice files.'
    [ "$(wc -l < "$DIR/Models.sha256" | tr -d ' ')" = 19 ] || die 'Incomplete checksum manifest.'
    (cd "$res" && shasum -a 256 -c "$DIR/Models.sha256")
}
same_build() {
    # Signed resource seals cover embedded frameworks and nested bundles.
    for item in Contents/MacOS/KokoroVoice "$BIN" Contents/Info.plist \
        "$REL/Contents/Info.plist" Contents/_CodeSignature/CodeResources \
        "$REL/Contents/_CodeSignature/CodeResources"; do
        cmp "$1/$item" "$2/$item" || die "Bundle comparison failed for $item"
    done
}
register_app() {
    pluginkit -a "$APP/$REL" || echo 'Registration request failed. Checking discovery independently.' >&2
}
# Return only exact path matches. Preserve command status and stderr.
discover() {
    local result status attempt
    for attempt in 1 2 3 4 5 6; do
        if result=$(pluginkit -m -A -D -vv -i "$ID"); then
            echo "PlugInKit query $attempt returned status 0"
            if printf '%s\n' "$result" | awk -v wanted="$APP/$REL" '
                /^[[:space:]]*Path[[:space:]]*=/ {
                    sub(/^[[:space:]]*Path[[:space:]]*=[[:space:]]*/, "")
                    sub(/[[:space:]]*$/, "")
                    if ($0 == wanted) found=1
                    else print "Other provider path: " $0 > "/dev/stderr"
                }
                END {exit !found}'; then
                echo "Extension discovered at $APP/$REL"
                echo 'Confirm Daniel in Read & Speak and test Option-Esc in TextEdit.'
                return 0
            fi
        else
            status=$?
            echo "PlugInKit query $attempt returned status $status" >&2
        fi
        if [ "$attempt" != 6 ]; then sleep "$attempt"; fi
    done
    echo 'Installed and verified. Discovery pending. Keep the backup and run Check KokoroVoice.command again.'
    return 2
}
finish() {
    local rc=$?
    trap - EXIT
    trap '' INT TERM HUP
    set +e
    if [ "$COMMITTED" = 0 ] && [ "$SWAPPING" = 1 ]; then
        echo 'Placement failed or interrupted. Recovering.'
        if [ -d "$APP" ] && [ ! -e "$STAGE/New.app" ] && [ "$MODE" != --uninstall ]; then
            mv "$APP" "$STAGE/Rejected.backup" || echo 'Candidate move failed. Check recovery paths.' >&2
        fi
        if [ -d "$STAGE/Previous.backup" ] && [ ! -e "$APP" ]; then
            mv "$STAGE/Previous.backup" "$APP" || echo 'Restore failed. Original preserved in staging.' >&2
        fi
        if [ "$HAD_APP" = 1 ] && [ -d "$APP/$REL" ]; then
            codesign --verify --deep --strict "$APP" && register_app
        fi
    fi
    if [ -n "$BACKUP" ]; then echo "Backup directory: $BACKUP"; fi
    if [ -n "$STAGE" ] && [ -d "$STAGE" ]; then
        rmdir "$STAGE" 2>/dev/null || echo "Retained recovery files: $STAGE"
    fi
    rmdir "$LOCK" || echo 'Check installer lock before retrying.' >&2
    exit "$rc"
}

[ "$(id -u)" != 0 ] || die 'Use your normal account.'
[ "$(uname -m)" = arm64 ] || die 'Apple Silicon required.'
VERSION=$(sw_vers -productVersion)
[ "${VERSION%%.*}" -ge 15 ] || die 'macOS 15 or later required.'
case "$MODE" in
    --check) verify "$APP"; discover; exit 0 ;;
    --install) verify "$SOURCE" ;;
    --uninstall) echo 'Select a different system voice before uninstalling.' ;;
    --restore) [ -f "${2:-}" ] || die 'Supply a trusted KokoroVoice backup ZIP.' ;;
    *) die 'Unknown action.' ;;
esac
[ -w "$ROOT" ] && [ ! -L "$APP" ] || die 'Check Applications access and installation path.'
echo 'Quit KokoroVoice and System Settings. The previous app will be archived on the Desktop.'
echo 'After verification the archived copy replaces the old live bundle. Keep the ZIP for recovery.'
if [ "$MODE" != --uninstall ]; then
    echo 'Only proceed with a trusted, locally built, non-notarised release.'
    echo 'This removes quarantine from the staged application only.'
fi
read -r -p "Continue with $MODE? [y/N] " answer
case "$answer" in y|Y|yes|YES) ;; *) exit 0 ;; esac
if pgrep -x KokoroVoice >/dev/null; then die 'Quit KokoroVoice first.'; fi
mkdir "$LOCK" || die 'Installer already active or interrupted. Inspect the lock and recovery folders.'
trap finish EXIT
trap 'exit 130' INT
trap 'exit 143' TERM HUP
[ ! -L "$APP" ] || die 'Unexpected symbolic link.'
if [ -e "$APP" ]; then identity "$APP"; HAD_APP=1; fi
if [ "$MODE" = --uninstall ] && [ "$HAD_APP" = 0 ]; then die 'No existing installation.'; fi
[ "$(df -Pk "$ROOT" | awk 'END {print $4}')" -ge 3145728 ] || die 'Allow 3 GiB of free space.'
STAGE=$(mktemp -d "$ROOT/.KokoroVoice-stage.XXXXXXXX")
if [ "$MODE" != --uninstall ]; then
    if [ "$MODE" = --restore ]; then
        mkdir "$STAGE/restore"
        ditto -x -k "$2" "$STAGE/restore"
        SOURCE="$STAGE/restore/KokoroVoice.app"
        verify "$SOURCE"
    fi
    ditto "$SOURCE" "$STAGE/New.app"
    verify "$STAGE/New.app"
    same_build "$SOURCE" "$STAGE/New.app"
    if xattr -r "$STAGE/New.app" | grep com.apple.quarantine >/dev/null; then
        xattr -dr com.apple.quarantine "$STAGE/New.app"
    fi
    codesign --verify --deep --strict "$STAGE/New.app"
fi
if [ "$HAD_APP" = 1 ]; then
    BACKUP=$(mktemp -d "$HOME/Desktop/KokoroVoice-backup.XXXXXXXX")
    ditto -c -k --sequesterRsrc --keepParent "$APP" "$BACKUP/KokoroVoice.zip"
    unzip -tq "$BACKUP/KokoroVoice.zip"
    mkdir "$STAGE/proof"
    ditto -x -k "$BACKUP/KokoroVoice.zip" "$STAGE/proof"
    codesign --verify --deep --strict "$STAGE/proof/KokoroVoice.app"
    same_build "$APP" "$STAGE/proof/KokoroVoice.app"
    rm -rf "$STAGE/proof"
    echo "Verified backup: $BACKUP/KokoroVoice.zip"
fi
SWAPPING=1
if [ "$HAD_APP" = 1 ]; then
    pluginkit -r "$APP/$REL" || echo 'Previous registration unavailable. Continuing with the verified backup.'
    mv "$APP" "$STAGE/Previous.backup"
fi
if [ "$MODE" != --uninstall ]; then
    mv "$STAGE/New.app" "$APP"
    verify "$APP"
    same_build "$SOURCE" "$APP"
    echo 'Installed executables match the selected source.'
fi
COMMITTED=1
if [ "$HAD_APP" = 1 ]; then rm -rf "$STAGE/Previous.backup"; fi
if [ "$MODE" = --restore ]; then rm -rf "$STAGE/restore"; fi
if [ "$MODE" = --uninstall ]; then echo 'Removed from Applications. Preferences retained.'; exit 0; fi
register_app
open "$APP" || echo 'Open KokoroVoice from Applications to finish discovery.' >&2
discover
