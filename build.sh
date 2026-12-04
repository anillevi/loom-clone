#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
BUILD_DIR="$ROOT_DIR/build"
APP_DIR="$BUILD_DIR/LoomClone.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
ICONSET_DIR="$BUILD_DIR/AppIcon.iconset"

CLANG_CACHE="${CLANG_MODULE_CACHE_PATH:-/tmp/clang-modcache}"
SWIFT_CACHE="${SWIFT_MODULE_CACHE_PATH:-/tmp/swift-modcache}"
mkdir -p "$CLANG_CACHE" "$SWIFT_CACHE"

rm -rf "$APP_DIR" "$ICONSET_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR" "$ICONSET_DIR"

echo "Generating app icon..."
BASE_ICON="$BUILD_DIR/icon_1024.png"
swiftc \
    -Xcc "-fmodules-cache-path=$CLANG_CACHE" \
    -module-cache-path "$SWIFT_CACHE" \
    "$ROOT_DIR/Resources/make_icon.swift" \
    -o "$BUILD_DIR/make_icon"
"$BUILD_DIR/make_icon" "$BASE_ICON"
rm -f "$BUILD_DIR/make_icon"

for sz in 16 32 128 256 512; do
    sips -z "$sz" "$sz" "$BASE_ICON" --out "$ICONSET_DIR/icon_${sz}x${sz}.png" >/dev/null
    sz2=$((sz * 2))
    sips -z "$sz2" "$sz2" "$BASE_ICON" --out "$ICONSET_DIR/icon_${sz}x${sz}@2x.png" >/dev/null
done

python3 - "$ICONSET_DIR" "$RESOURCES_DIR/AppIcon.icns" <<'PYEOF'
import os, struct, sys

iconset_dir, out_path = sys.argv[1], sys.argv[2]
mapping = [
    ("icp4", "icon_16x16.png"),
    ("ic11", "icon_16x16@2x.png"),
    ("icp5", "icon_32x32.png"),
    ("ic12", "icon_32x32@2x.png"),
    ("ic07", "icon_128x128.png"),
    ("ic13", "icon_128x128@2x.png"),
    ("ic08", "icon_256x256.png"),
    ("ic14", "icon_256x256@2x.png"),
    ("ic09", "icon_512x512.png"),
    ("ic10", "icon_512x512@2x.png"),
]
chunks = bytearray()
for ostype, fname in mapping:
    with open(os.path.join(iconset_dir, fname), "rb") as f:
        data = f.read()
    chunks += ostype.encode("ascii")
    chunks += struct.pack(">I", 8 + len(data))
    chunks += data

header = b"icns" + struct.pack(">I", 8 + len(chunks))
with open(out_path, "wb") as f:
    f.write(header + chunks)
PYEOF
rm -rf "$ICONSET_DIR" "$BASE_ICON"

echo "Compiling LoomClone..."
SWIFT_FILES=()
while IFS= read -r -d '' file; do
    SWIFT_FILES+=("$file")
done < <(find "$ROOT_DIR/Sources" -name '*.swift' -print0 | sort -z)

swiftc \
    -O \
    -target arm64-apple-macosx13.0 \
    -Xcc "-fmodules-cache-path=$CLANG_CACHE" \
    -module-cache-path "$SWIFT_CACHE" \
    -framework AppKit \
    -framework SwiftUI \
    -framework AVFoundation \
    -framework AVKit \
    -framework ScreenCaptureKit \
    -framework CoreMedia \
    -framework CoreVideo \
    -framework CoreImage \
    -framework Accelerate \
    -framework UserNotifications \
    -framework Vision \
    -framework Speech \
    -framework Carbon \
    -framework CryptoKit \
    -framework Security \
    -framework ImageIO \
    -framework UniformTypeIdentifiers \
    -framework Metal \
    "${SWIFT_FILES[@]}" \
    -o "$MACOS_DIR/LoomClone"

cp "$ROOT_DIR/Resources/Info.plist" "$CONTENTS_DIR/Info.plist"

echo "Code signing LoomClone.app (ad-hoc)..."
codesign --force --deep --sign - "$APP_DIR"

echo "Built successfully: $APP_DIR"
