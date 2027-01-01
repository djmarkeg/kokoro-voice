
#!/bin/bash
# build-release.sh
# Build KokoroVoice for unsigned distribution
# Revised v1.1 - strict build and application validation
# No Apple Developer account required

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
BUILD_DIR="$PROJECT_DIR/build/Release"
DERIVED_DIR="$PROJECT_DIR/build/DerivedData"
DIST_DIR="$PROJECT_DIR/dist"
BUILD_LOG="$PROJECT_DIR/build/xcodebuild.log"

die() {
    echo "ERROR: $*" >&2
    exit 1
}

echo "Building KokoroVoice (Unsigned Release)"
echo "========================================"
echo ""

# Check required tools
for tool in xcodegen xcodebuild shasum; do
    command -v "$tool" >/dev/null 2>&1 \
        || die "Required tool missing: $tool"
done

# Clean previous generated builds
echo "Cleaning previous builds..."
rm -rf "$BUILD_DIR"
rm -rf "$DIST_DIR"

mkdir -p "$DIST_DIR"
mkdir -p "$PROJECT_DIR/build"

# Generate Xcode project
echo "Generating Xcode project (unsigned)..."
cd "$PROJECT_DIR"

xcodegen generate --spec project-unsigned.yml

# Compile application
echo ""
echo "Building KokoroVoice..."
echo "Full compilation log: $BUILD_LOG"

if ! xcodebuild \
    -project KokoroVoice.xcodeproj \
    -scheme KokoroVoice \
    -configuration Release \
    -derivedDataPath "$DERIVED_DIR" \
    CODE_SIGN_IDENTITY="-" \
    CODE_SIGNING_REQUIRED=NO \
    CODE_SIGNING_ALLOWED=NO \
    ONLY_ACTIVE_ARCH=NO \
    clean build 2>&1 | tee "$BUILD_LOG"; then

    echo ""
    echo "COMPILATION FAILED"
    echo "=================="

    grep -n "error:" "$BUILD_LOG" | tail -50 || true

    die "Xcode compilation failed. Packaging cancelled."
fi

echo ""
echo "COMPILATION SUCCESSFUL"

# Locate the compiled release application
APP_PATH="$DERIVED_DIR/Build/Products/Release/KokoroVoice.app"

[ -d "$APP_PATH" ] \
    || die "Compiled application not found: $APP_PATH"

# Validate application bundle
echo ""
echo "Validating compiled application..."

APP_PLIST="$APP_PATH/Contents/Info.plist"

[ -f "$APP_PLIST" ] \
    || die "Application Info.plist is missing"

APP_EXEC=$(/usr/libexec/PlistBuddy \
    -c "Print :CFBundleExecutable" "$APP_PLIST")

[ -x "$APP_PATH/Contents/MacOS/$APP_EXEC" ] \
    || die "Application executable is missing or invalid"

file "$APP_PATH/Contents/MacOS/$APP_EXEC"

# Validate speech synthesis extension
PLUGIN_DIR="$APP_PATH/Contents/PlugIns"

[ -d "$PLUGIN_DIR" ] \
    || die "Application PlugIns directory is missing"

EXTENSION=$(find "$PLUGIN_DIR" \
    -type d -name "*.appex" -print -quit)

[ -n "$EXTENSION" ] \
    || die "Speech synthesis extension not found"

EXT_PLIST="$EXTENSION/Contents/Info.plist"

[ -f "$EXT_PLIST" ] \
    || die "Extension Info.plist is missing"

EXT_EXEC=$(/usr/libexec/PlistBuddy \
    -c "Print :CFBundleExecutable" "$EXT_PLIST")

[ -x "$EXTENSION/Contents/MacOS/$EXT_EXEC" ] \
    || die "Extension executable is missing or invalid"

file "$EXTENSION/Contents/MacOS/$EXT_EXEC"

echo "Application and extension executables validated"

# Copy compiled application
echo ""
echo "Copying application to dist..."

cp -R "$APP_PATH" "$DIST_DIR/"

# Copy installation scripts
cp "$SCRIPT_DIR/install.sh" "$DIST_DIR/"
chmod +x "$DIST_DIR/install.sh"

cp "$SCRIPT_DIR/download-models.sh" "$DIST_DIR/"
chmod +x "$DIST_DIR/download-models.sh"

# Locate model resources
MODEL_FILE="$PROJECT_DIR/Resources/kokoro-v1_0.safetensors"
CONFIG_FILE="$PROJECT_DIR/Resources/config.json"
VOICES_DIR="$PROJECT_DIR/Resources/voices"

[ -f "$MODEL_FILE" ] \
    || die "Kokoro model is missing"

[ -f "$CONFIG_FILE" ] \
    || die "Model configuration is missing"

[ -d "$VOICES_DIR" ] \
    || die "Voice resources directory is missing"

[ -f "$VOICES_DIR/bm_daniel.safetensors" ] \
    || die "Daniel voice file is missing"

# Verify model integrity
echo ""
echo "Verifying model integrity..."

echo "4e9ecdf03b8b6cf906070390237feda473dc13327cb8d56a43deaa374c02acd8  $MODEL_FILE" \
    | shasum -a 256 -c

echo "b195dec592ee024f57ddc5bf481464596082ba60998a2a295eba90bfc1064f4b  $VOICES_DIR/bm_daniel.safetensors" \
    | shasum -a 256 -c

# Embed models in application bundle
echo ""
echo "Embedding verified model resources..."

RESOURCES_DEST="$DIST_DIR/KokoroVoice.app/Contents/Resources"

mkdir -p "$RESOURCES_DEST/voices"

cp "$MODEL_FILE" "$RESOURCES_DEST/"
cp "$CONFIG_FILE" "$RESOURCES_DEST/"
cp "$VOICES_DIR"/*.safetensors "$RESOURCES_DEST/voices/"

# Preserve optional PyTorch voice resources
for voice in "$VOICES_DIR"/*.pt; do
    if [ -f "$voice" ]; then
        cp "$voice" "$RESOURCES_DEST/voices/"
    fi
done

# Verify embedded resources
echo ""
echo "Verifying embedded resources..."

echo "4e9ecdf03b8b6cf906070390237feda473dc13327cb8d56a43deaa374c02acd8  $RESOURCES_DEST/kokoro-v1_0.safetensors" \
    | shasum -a 256 -c

echo "b195dec592ee024f57ddc5bf481464596082ba60998a2a295eba90bfc1064f4b  $RESOURCES_DEST/voices/bm_daniel.safetensors" \
    | shasum -a 256 -c

VOICE_COUNT=$(find "$RESOURCES_DEST/voices" \
    -type f -name "*.safetensors" | wc -l | tr -d ' ')

[ "$VOICE_COUNT" -eq 18 ] \
    || die "Expected 18 voice files, found $VOICE_COUNT"

echo "All 18 voice files present"
echo "Daniel voice integrity verified"

# Create version information
echo "1.0.0" > "$DIST_DIR/VERSION"
date "+%Y-%m-%d %H:%M:%S" > "$DIST_DIR/BUILD_DATE"

# Final build summary
echo ""
echo "BUILD AND VALIDATION SUCCESSFUL"
echo "==============================="
echo ""
echo "Application: $DIST_DIR/KokoroVoice.app"
echo "Application size:"
du -sh "$DIST_DIR/KokoroVoice.app"

echo ""
echo "Distribution contents:"
ls -lah "$DIST_DIR/"

echo ""
echo "Next steps:"
echo "1. Test locally using install.sh"
echo "2. Create DMG using scripts/create-dmg.sh"
