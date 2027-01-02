#!/bin/bash
# create-dmg.sh
# Package KokoroVoice into a distributable DMG

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
DIST_DIR="$PROJECT_DIR/dist"
DMG_NAME="KokoroVoice"
VERSION=$(cat "$DIST_DIR/VERSION" 2>/dev/null || echo "1.0.0")
DMG_FILENAME="${DMG_NAME}-${VERSION}.dmg"
DMG_PATH="$PROJECT_DIR/$DMG_FILENAME"

echo ""
echo "Creating KokoroVoice DMG"
echo "========================"
echo ""

# Check if dist directory exists
if [ ! -d "$DIST_DIR" ]; then
    echo "Error: dist/ directory not found"
    echo "Run 'make release' first to build the app"
    exit 1
fi

# Check if app exists
if [ ! -d "$DIST_DIR/KokoroVoice.app" ]; then
    echo "Error: KokoroVoice.app not found in dist/"
    echo "Run 'make release' first to build the app"
    exit 1
fi

# Remove existing DMG
if [ -f "$DMG_PATH" ]; then
    echo "Removing existing DMG..."
    rm -f "$DMG_PATH"
fi

# Create a temporary directory for DMG contents
DMG_TEMP="$PROJECT_DIR/build/dmg-temp"
rm -rf "$DMG_TEMP"
mkdir -p "$DMG_TEMP"

echo "Preparing DMG contents..."

# Copy app
cp -R "$DIST_DIR/KokoroVoice.app" "$DMG_TEMP/"

# Finder-launchable scripts; no manual command entry required.
cp "$DIST_DIR/install.sh" "$DMG_TEMP/Install KokoroVoice.command"
cp "$SCRIPT_DIR/uninstall.sh" "$DMG_TEMP/Uninstall KokoroVoice.command"
cp "$SCRIPT_DIR/check-install.sh" "$DMG_TEMP/Check KokoroVoice.command"
cp "$DIST_DIR/Models.sha256" "$DMG_TEMP/"
cp "$DIST_DIR/Toolchain.txt" "$DMG_TEMP/"
if [ -s "$DIST_DIR/Package.resolved" ]; then cp "$DIST_DIR/Package.resolved" "$DMG_TEMP/"; fi
chmod +x "$DMG_TEMP/"*.command
cp "$PROJECT_DIR/INSTALL.md" "$DMG_TEMP/START HERE.txt"
cp "$PROJECT_DIR/LICENSE" "$DMG_TEMP/LICENSE.txt"

# Calculate DMG size (contents + 20% overhead, minimum 100MB)
CONTENTS_SIZE=$(du -sm "$DMG_TEMP" | cut -f1)
DMG_SIZE=$((CONTENTS_SIZE + CONTENTS_SIZE / 5 + 50))
[ $DMG_SIZE -lt 100 ] && DMG_SIZE=100

echo "Creating DMG (${DMG_SIZE}MB)..."

# Create DMG
hdiutil create \
    -volname "$DMG_NAME" \
    -srcfolder "$DMG_TEMP" \
    -ov \
    -format UDZO \
    -imagekey zlib-level=9 \
    "$DMG_PATH"

# Clean up
rm -rf "$DMG_TEMP"

# Get final size
FINAL_SIZE=$(du -h "$DMG_PATH" | cut -f1)

echo ""
echo "DMG created successfully!"
echo ""
echo "  File: $DMG_PATH"
echo "  Size: $FINAL_SIZE"
echo ""
echo "The DMG contains the app, install/uninstall launchers, instructions and licence."
