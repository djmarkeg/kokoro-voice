#!/bin/bash
# build-release.sh
# KokoroVoice standalone distribution
# Revised v1.2 - dependency resolution and signing
# No Apple Developer account required

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
BUILD_DIR="$PROJECT_DIR/build/Release"
DERIVED_DIR="$PROJECT_DIR/build/DerivedData"
PRODUCTS_DIR="$DERIVED_DIR/Build/Products/Release"
DIST_DIR="$PROJECT_DIR/dist"
BUILD_LOG="$PROJECT_DIR/build/xcodebuild.log"

die() {
    echo "ERROR: $*" >&2
    exit 1
}

echo "Building KokoroVoice"
echo "===================="
echo "Release build script v1.2"

# Check required tools
for tool in xcodegen xcodebuild shasum otool \
    codesign ditto lipo file python3; do
    command -v "$tool" >/dev/null 2>&1 \
        || die "Required tool missing: $tool"
done

# Clean previous generated builds
echo "Cleaning previous generated builds..."

rm -rf "$BUILD_DIR"
rm -rf "$DIST_DIR"

mkdir -p "$DIST_DIR"
mkdir -p "$PROJECT_DIR/build"

# Generate Xcode project
cd "$PROJECT_DIR"

echo "Generating Xcode project..."

xcodegen generate --spec project-unsigned.yml

# Compile application
echo "Compiling KokoroVoice..."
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

    grep -n "error:" "$BUILD_LOG" | tail -50 || true

    die "Compilation failed. Packaging cancelled."
fi

echo "COMPILATION SUCCESSFUL"

# Preserve the dependency pins actually selected by Xcode for review.
xcodebuild -version > "$DIST_DIR/Toolchain.txt"
xcrun swiftc --version >> "$DIST_DIR/Toolchain.txt"
LOCKFILE="$PROJECT_DIR/KokoroVoice.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
if [ -s "$LOCKFILE" ]; then
    cp "$LOCKFILE" "$DIST_DIR/Package.resolved"
else
    echo "No resolved dependency file found in the generated project." >> "$DIST_DIR/Toolchain.txt"
fi

# Locate compiled application
APP_PATH="$PRODUCTS_DIR/KokoroVoice.app"

[ -d "$APP_PATH" ] \
    || die "Compiled application not found: $APP_PATH"

# Copy application preserving framework symlinks
echo "Copying application to distribution directory..."

DIST_APP="$DIST_DIR/KokoroVoice.app"

ditto "$APP_PATH" "$DIST_APP"

FRAMEWORKS_DIR="$DIST_APP/Contents/Frameworks"

mkdir -p "$FRAMEWORKS_DIR"

# Validate application executable
APP_PLIST="$DIST_APP/Contents/Info.plist"

[ -f "$APP_PLIST" ] \
    || die "Application Info.plist missing"

APP_EXEC=$(/usr/libexec/PlistBuddy \
    -c "Print :CFBundleExecutable" "$APP_PLIST")

APP_BINARY="$DIST_APP/Contents/MacOS/$APP_EXEC"

[ -x "$APP_BINARY" ] \
    || die "Application executable missing"

file "$APP_BINARY"

# Validate speech synthesis extension
EXTENSION="$DIST_APP/Contents/PlugIns/KokoroVoiceExtension.appex"

[ -d "$EXTENSION" ] \
    || die "Speech synthesis extension missing"

EXT_PLIST="$EXTENSION/Contents/Info.plist"

[ -f "$EXT_PLIST" ] \
    || die "Extension Info.plist missing"

EXT_EXEC=$(/usr/libexec/PlistBuddy \
    -c "Print :CFBundleExecutable" "$EXT_PLIST")

EXT_BINARY="$EXTENSION/Contents/MacOS/$EXT_EXEC"

[ -x "$EXT_BINARY" ] \
    || die "Extension executable missing"

file "$EXT_BINARY"

# Resolve missing runtime frameworks recursively
echo ""
echo "Resolving runtime dependencies..."

python3 - "$DIST_APP" "$PRODUCTS_DIR" <<'PYTHON'
import os
import re
import subprocess
import sys
from pathlib import Path

app = Path(sys.argv[1])
products = Path(sys.argv[2])
frameworks = app / "Contents" / "Frameworks"

def run(*args):
    return subprocess.check_output(
        args, text=True, stderr=subprocess.STDOUT
    )

def fail(message):
    raise SystemExit(f"ERROR: {message}")

def macho_files():
    for root, dirs, files in os.walk(app):
        for name in files:
            path = Path(root) / name
            if path.is_symlink():
                continue
            if "Mach-O" in run("file", "-b", str(path)):
                yield path

def dependencies(binary):
    output = run("otool", "-L", str(binary))
    for line in output.splitlines():
        match = re.match(
            r"^\s+(.+?)\s+\(compatibility version",
            line
        )
        if match:
            yield match.group(1)

def find_product(name, relative_path):
    candidates = []

    direct = products / name
    if direct.exists():
        candidates.append(direct)

    for candidate in products.rglob(name):
        if candidate not in candidates:
            candidates.append(candidate)

    for candidate in candidates:
        if app in candidate.parents:
            continue

        if name.endswith(".framework"):
            if not candidate.is_dir():
                continue
            suffix = Path(relative_path).parts[1:]
            target = candidate.joinpath(*suffix)
            if target.is_file():
                return candidate
        elif candidate.is_file():
            return candidate

    return None

for iteration in range(30):
    added = False
    unresolved = set()

    for binary in list(macho_files()):
        architectures = run("lipo", "-archs", str(binary)).split()

        if "arm64" not in architectures:
            fail(f"ARM64 architecture missing: {binary}")

        for dependency in dependencies(binary):
            if dependency.startswith((
                "/System/Library/",
                "/usr/lib/"
            )):
                continue

            if dependency.startswith("@rpath/"):
                relative = dependency[len("@rpath/"):]
                destination = frameworks / relative

                if destination.is_file():
                    continue

                name = Path(relative).parts[0]
                target = frameworks / name

                if target.exists():
                    unresolved.add(
                        f"{binary.name}: {dependency}"
                    )
                    continue

                source = find_product(name, relative)

                if source is None:
                    unresolved.add(
                        f"{binary.name}: {dependency}"
                    )
                    continue

                print(f"Embedding: {name}", flush=True)
                print(f"Source: {source}", flush=True)

                subprocess.run(
                    ["ditto", str(source), str(target)],
                    check=True
                )

                if not destination.is_file():
                    fail(
                        f"Embedded dependency has invalid layout: "
                        f"{destination}"
                    )

                added = True

            elif dependency.startswith("@loader_path/"):
                relative = dependency[len("@loader_path/"):]
                target = binary.parent / relative

                if not target.is_file():
                    unresolved.add(
                        f"{binary.name}: {dependency}"
                    )

            elif dependency.startswith("@executable_path/"):
                relative = dependency[len("@executable_path/"):]
                executable_dirs = [
                    app / "Contents" / "MacOS",
                    app / "Contents" / "PlugIns" /
                    "KokoroVoiceExtension.appex" /
                    "Contents" / "MacOS"
                ]

                if not any(
                    (directory / relative).is_file()
                    for directory in executable_dirs
                ):
                    unresolved.add(
                        f"{binary.name}: {dependency}"
                    )

            else:
                unresolved.add(
                    f"{binary.name}: {dependency}"
                )

    if not added:
        if unresolved:
            for item in sorted(unresolved):
                print(f"UNRESOLVED: {item}")
            fail("Missing or non-portable runtime dependencies")

        print("RUNTIME DEPENDENCY VALIDATION PASSED")
        break
else:
    fail("Dependency resolution did not converge")

required = (
    frameworks / "KokoroSwift.framework" /
    "Versions" / "A" / "KokoroSwift"
)

if not required.is_file():
    fail("KokoroSwift framework is still missing")

print("KokoroSwift framework verified")
PYTHON

echo ""
echo "Embedded frameworks:"
ls -lah "$FRAMEWORKS_DIR"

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
    || die "Kokoro model missing"

[ -f "$CONFIG_FILE" ] \
    || die "Model configuration missing"

[ -d "$VOICES_DIR" ] \
    || die "Voice resources missing"

[ -f "$VOICES_DIR/bm_daniel.safetensors" ] \
    || die "Daniel voice missing"

MODEL_HASH="4e9ecdf03b8b6cf906070390237feda473dc13327cb8d56a43deaa374c02acd8"
DANIEL_HASH="b195dec592ee024f57ddc5bf481464596082ba60998a2a295eba90bfc1064f4b"

verify_hash() {
    printf '%s  %s\n' "$1" "$2" | shasum -a 256 -c
}

echo "Verifying original model resources..."

verify_hash "$MODEL_HASH" "$MODEL_FILE"

verify_hash "$DANIEL_HASH" \
    "$VOICES_DIR/bm_daniel.safetensors"

python3 -m json.tool "$CONFIG_FILE" >/dev/null

# Embed model resources
RESOURCES_DEST="$DIST_APP/Contents/Resources"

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
echo "Verifying embedded model resources..."

verify_hash "$MODEL_HASH" \
    "$RESOURCES_DEST/kokoro-v1_0.safetensors"

verify_hash "$DANIEL_HASH" \
    "$RESOURCES_DEST/voices/bm_daniel.safetensors"

VOICE_COUNT=$(find "$RESOURCES_DEST/voices" \
    -type f -name "*.safetensors" | wc -l | tr -d ' ')

[ "$VOICE_COUNT" -eq 18 ] \
    || die "Expected 18 voice files, found $VOICE_COUNT"

echo "All 18 voice files present"
echo "Daniel voice integrity verified"

# Embed independent, verified extension resources before signing.
EXT_RES="$EXTENSION/Contents/Resources"
mkdir -p "$EXT_RES/voices"
cp "$MODEL_FILE" "$CONFIG_FILE" "$EXT_RES/"
cp "$VOICES_DIR"/*.safetensors "$EXT_RES/voices/"
verify_hash "$MODEL_HASH" "$EXT_RES/kokoro-v1_0.safetensors"
verify_hash "$DANIEL_HASH" "$EXT_RES/voices/bm_daniel.safetensors"
[ "$(find "$EXT_RES/voices" -name '*.safetensors' -type f | wc -l | tr -d ' ')" -eq 18 ] || die "Extension voice count mismatch"
# Remove only the redundant generated host resource copy.
if [ -f "$RESOURCES_DEST/Resources/kokoro-v1_0.safetensors" ]; then
    rm -f "$RESOURCES_DEST/Resources/kokoro-v1_0.safetensors"
fi

# Bind checks to named voice files. Use the existing download manifest as
# the sole source of voice hashes, then verify the final extension copy.
{
    printf '%s  kokoro-v1_0.safetensors\n' "$MODEL_HASH"
    awk 'length($1)==64 && $1 ~ /^[0-9a-f]+$/ && $2 ~ /^[ab][fm]_[a-z]+$/ {
        print $1 "  voices/" $2 ".safetensors"
    }' "$SCRIPT_DIR/download-models.sh"
} > "$DIST_DIR/Models.sha256"
[ "$(wc -l < "$DIST_DIR/Models.sha256" | tr -d ' ')" = 19 ] || die "Voice manifest incomplete"
(cd "$EXT_RES" && shasum -a 256 -c "$DIST_DIR/Models.sha256")
(cd "$RESOURCES_DEST" && shasum -a 256 -c "$DIST_DIR/Models.sha256")

# Set both bundle versions before signing. Include the actual Git revision
# in the DMG filename and in the app even for CI checkouts without tags.
REVISION=$(git rev-parse --short=12 HEAD 2>/dev/null || echo local)
BUILD=$(python3 -c 'import datetime as d; t=d.datetime.now(d.timezone.utc); print(f"{(t.date()-d.date(2020,1,1)).days}.{t.hour}.{t.minute}")')
for bundle in "$DIST_APP" "$EXTENSION"; do
    /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString 1.0.1" "$bundle/Contents/Info.plist"
    /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD" "$bundle/Contents/Info.plist"
    /usr/libexec/PlistBuddy -c "Add :KokoroRevision string $REVISION" "$bundle/Contents/Info.plist"
done

# Sign application after all resources are embedded
echo ""
echo "Applying ad hoc code signatures..."

python3 - "$DIST_APP" <<'PYTHON'
import os
import subprocess
import sys
from pathlib import Path

app = Path(sys.argv[1])

def sign(path):
    print(f"Signing: {path}", flush=True)
    args = ["codesign", "--force", "--sign", "-"]
    if path.name == "KokoroVoiceExtension.appex":
        args += ["--entitlements", "KokoroVoiceExtension/KokoroVoiceExtension-unsigned.entitlements"]
    subprocess.run(args + [str(path)], check=True)

# Sign standalone Mach-O libraries first.
for root, dirs, files in os.walk(app):
    for name in files:
        path = Path(root) / name
        if path.is_symlink():
            continue
        if path.suffix == ".dylib":
            sign(path)

# Sign nested code bundles from deepest to shallowest.
bundles = []

for root, dirs, files in os.walk(app):
    for name in dirs:
        path = Path(root) / name
        if path.is_symlink():
            continue
        if path.suffix in (
            ".framework", ".appex", ".xpc", ".app"
        ):
            bundles.append(path)

for bundle in sorted(
    bundles,
    key=lambda path: len(path.parts),
    reverse=True
):
    sign(bundle)

# Sign the outer application last.
sign(app)
PYTHON

echo ""
echo "Verifying complete application signature..."

codesign --verify --deep --strict --verbose=2 "$DIST_APP"

echo "CODE SIGNATURE VALIDATION PASSED"

# Create version information
echo "1.0.1-$BUILD-$REVISION" > "$DIST_DIR/VERSION"
date "+%Y-%m-%d %H:%M:%S" > "$DIST_DIR/BUILD_DATE"

# Final build summary
echo ""
echo "BUILD AND VALIDATION SUCCESSFUL"
echo "==============================="
echo ""
echo "Application: $DIST_APP"

du -sh "$DIST_APP"

echo ""
echo "Distribution contents:"
ls -lah "$DIST_DIR"

echo ""
echo "Validation completed:"
echo " - Compilation successful"
echo " - Application executable verified"
echo " - Speech synthesis extension verified"
echo " - Runtime dependency audit passed"
echo " - ARM64 architecture verified"
echo " - KokoroSwift framework verified"
echo " - All 18 voices present"
echo " - Daniel checksum verified"
echo " - Application signatures verified"
echo ""
echo "Ready for DMG packaging."
