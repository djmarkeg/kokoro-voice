#!/bin/bash
set -euo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [ -f "$DIR/Install KokoroVoice.command" ]; then
    exec /bin/bash "$DIR/Install KokoroVoice.command" --uninstall
fi
exec /bin/bash "$DIR/install.sh" --uninstall
