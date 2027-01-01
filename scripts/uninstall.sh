#!/bin/bash
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
APP=/Applications/KokoroVoice.app
REL=Contents/PlugIns/KokoroVoiceExtension.appex
[ -d "$APP/$REL" ] && [ ! -L "$APP" ] || { echo 'Expected installation not found.'; exit 1; }
echo 'Select a different system voice and quit KokoroVoice and System Settings first.'
read -r -p 'Move KokoroVoice to a Desktop backup and deregister it? [y/N] ' answer
case "$answer" in y|Y|yes|YES) ;; *) exit 0;; esac
if pgrep -x KokoroVoice >/dev/null; then echo 'Quit KokoroVoice first.'; exit 1; fi
BACKUP=$(mktemp -d "$HOME/Desktop/KokoroVoice-uninstalled.XXXXXXXX")
pluginkit -r "$APP/$REL"
if ! mv "$APP" "$BACKUP/"; then
    pluginkit -a "$APP/$REL" || true
    exit 1
fi
echo "Application preserved in $BACKUP. Reopen System Settings; log out and back in if voices remain visible."
