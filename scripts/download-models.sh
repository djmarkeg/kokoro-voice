
#!/bin/bash
# KokoroVoice model downloader
# Revised v1.1
# Downloads and verifies Kokoro models and voice embeddings.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Determine installation location
if [ -d "$SCRIPT_DIR/KokoroVoice.app" ]; then
    RESOURCES_DIR="$SCRIPT_DIR/KokoroVoice.app/Contents/Resources"
elif [ -d "$SCRIPT_DIR/../KokoroVoice.app" ]; then
    RESOURCES_DIR="$SCRIPT_DIR/../KokoroVoice.app/Contents/Resources"
else
    PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
    RESOURCES_DIR="$PROJECT_DIR/Resources"
fi

HF_MODEL_URL="https://huggingface.co/mlx-community/Kokoro-82M-bf16/resolve/main"
HF_VOICES_URL="$HF_MODEL_URL/voices"

mkdir -p "$RESOURCES_DIR/voices"

echo ""
echo "Kokoro Voice Model Downloader v1.1"
echo "=================================="
echo ""
echo "Target: $RESOURCES_DIR"
echo ""

# Check required tools
for tool in curl shasum; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        echo "ERROR: Required tool missing: $tool" >&2
        exit 1
    fi
done

# Calculate SHA-256 checksum
sha256() {
    shasum -a 256 "$1" | awk '{print $1}'
}

# Download and verify a file
download_file() {
    local url="$1"
    local dest="$2"
    local expected="$3"
    local name
    local actual

    name="$(basename "$dest")"

    if [ -f "$dest" ] && [ -n "$expected" ]; then
        actual="$(sha256 "$dest")"

        if [ "$actual" = "$expected" ]; then
            echo "  [verified] $name"
            return 0
        fi

        echo "  [replace] $name has an invalid checksum"
    fi

    echo "  [download] $name"

    if ! curl \
        --fail \
        --location \
        --retry 3 \
        --connect-timeout 30 \
        --show-error \
        --progress-bar \
        --output "$dest.tmp" \
        "$url"; then

        rm -f "$dest.tmp"
        echo "ERROR: Download failed: $name" >&2
        return 1
    fi

    if [ ! -s "$dest.tmp" ]; then
        rm -f "$dest.tmp"
        echo "ERROR: Empty download: $name" >&2
        return 1
    fi

    if [ -n "$expected" ]; then
        actual="$(sha256 "$dest.tmp")"

        if [ "$actual" != "$expected" ]; then
            echo "ERROR: Checksum mismatch: $name" >&2
            echo "Expected: $expected" >&2
            echo "Actual:   $actual" >&2
            rm -f "$dest.tmp"
            return 1
        fi
    fi

    mv "$dest.tmp" "$dest"
    echo "  [ok] $name"
}

echo "Downloading and verifying main model..."

download_file \
    "$HF_MODEL_URL/kokoro-v1_0.safetensors" \
    "$RESOURCES_DIR/kokoro-v1_0.safetensors" \
    "4e9ecdf03b8b6cf906070390237feda473dc13327cb8d56a43deaa374c02acd8"

echo ""
echo "Downloading model configuration..."

download_file \
    "$HF_MODEL_URL/config.json" \
    "$RESOURCES_DIR/config.json" \
    ""

if ! python3 -m json.tool "$RESOURCES_DIR/config.json" >/dev/null; then
    echo "ERROR: Invalid model configuration" >&2
    exit 1
fi

echo ""
echo "Downloading and verifying 18 voice files..."

VOICE_COUNT=0

while read -r expected voice; do
    [ -n "$voice" ] || continue

    download_file \
        "$HF_VOICES_URL/${voice}.safetensors" \
        "$RESOURCES_DIR/voices/${voice}.safetensors" \
        "$expected"

    VOICE_COUNT=$((VOICE_COUNT + 1))

done <<'VOICE_CHECKSUMS'
5bb848d02ade7e37981809acad52a1761ef7a586ff9f30d02d65fd71c4af95f9 af_alloy
23809148777f2a2378983dd856bc14b9c261018279f916f98c23d86e844409a5 af_aoede
112d310468cbb3cf23404d3d0b50ad3adf017b87bf38bf9edd15f4ad572df6a3 af_bella
2c1c733b0e6576c810e268d3e440c21dea4e0f0131a3ba4cfc98d7fe6136d094 af_heart
c358448e4277b79e8b13b92033711660a1a2205c3940c2dfb16698b99fed58a8 af_jessica
c491174280cb1ad25210a842f2f34b46a9ef904ec6f6a8e784839531795fa278 af_kore
574656386022c81a029e9a72558191925f44c3de2dad2fa2e45751938557d062 af_nicole
242b9a0a01eac1ac2865c69fc617a756b20d86df82d5fae3970533e2312ca50e af_nova
82c866b0b976d50e82cbd781ac7bc771471ce5bd21decf05ab92812a08fb1c04 af_river
4940072182542f54c1035d1daf4c1cf3136ca9baa9ac57c8e006b4befcc50be6 af_sarah
957af332330db8e9bd7f9dc449475a946cb0d7d689afef64b91007bbbf20eaa0 af_sky
a4f60a3b9c20353c2604a17485ba53260502a758681a84d41e8af53cc559d929 am_adam
031fc608a900332c4e1a29bd0884f5d0e84bd0348261fa79981e5cbd138c950d am_echo
3940147ded35deba0bb52e8132f89b719298e0520258c34584358aa5a24da2ea am_michael
9c77e390d93d9db7c4a7526c3b1f393290a2be46f233b89a00b8188e850c20a8 bf_alice
8878a75a6661305849eeb1d6293a7177250193616e161b4c3100636434dfe69f bf_emma
b195dec592ee024f57ddc5bf481464596082ba60998a2a295eba90bfc1064f4b bm_daniel
a3d9b8995cbbe5536f954b6be2a0f1f312f077118ba0d4d2178fc41dc8306672 bm_george
VOICE_CHECKSUMS

if [ "$VOICE_COUNT" -ne 18 ]; then
    echo "ERROR: Expected 18 verified voices, found $VOICE_COUNT" >&2
    exit 1
fi

echo ""
echo "Final verification"
echo "=================="
echo "  [ok] Main Kokoro model verified"
echo "  [ok] Model configuration validated"
echo "  [ok] All 18 voice files verified"
echo "  [ok] British English Daniel included"
echo ""
echo "Location: $RESOURCES_DIR"
echo "Total size: $(du -sh "$RESOURCES_DIR" | cut -f1)"
echo ""
echo "DOWNLOAD AND VERIFICATION SUCCESSFUL"
