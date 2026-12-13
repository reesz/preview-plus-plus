#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$ROOT/build"
APP="$BUILD_DIR/macos-ext-previews.app"
SDK="$(xcrun --sdk macosx --show-sdk-path)"
MIN_MACOS=13.0
SIGN_IDENTITY="${CODE_SIGN_IDENTITY:--}"
read -r -a ARCHITECTURES <<< "${ARCHS:-$(uname -m)}"

mkdir -p "$BUILD_DIR"
STAGING="$(mktemp -d "$BUILD_DIR/staging.XXXXXX")"
trap 'rm -rf "$STAGING"' EXIT
STAGED_APP="$STAGING/macos-ext-previews.app"
PREVIEW="$STAGED_APP/Contents/PlugIns/PreviewExtension.appex"
THUMBNAIL="$STAGED_APP/Contents/PlugIns/ThumbnailExtension.appex"
mkdir -p "$STAGED_APP/Contents/MacOS" "$STAGED_APP/Contents/Resources" \
    "$PREVIEW/Contents/MacOS" "$THUMBNAIL/Contents/MacOS"

cp "$ROOT/Resources/Host-Info.plist" "$STAGED_APP/Contents/Info.plist"
cp "$ROOT/Resources/Preview-Info.plist" "$PREVIEW/Contents/Info.plist"
cp "$ROOT/Resources/Thumbnail-Info.plist" "$THUMBNAIL/Contents/Info.plist"

# Compile the layered icon and merge Apple's generated icon metadata.
xcrun actool "$ROOT/Resources/Peek.icon" --app-icon Peek \
    --platform macosx --target-device mac --minimum-deployment-target "$MIN_MACOS" \
    --compile "$STAGED_APP/Contents/Resources" \
    --output-partial-info-plist "$STAGING/Icon.plist" --output-format human-readable-text
/usr/libexec/PlistBuddy -c "Merge '$STAGING/Icon.plist'" "$STAGED_APP/Contents/Info.plist"

TEXT=("$ROOT"/Sources/Text/*.swift)
TEXT_PREVIEW_BINARIES=()
TEXT_THUMBNAIL_BINARIES=()
DRAWING_PREVIEW_BINARIES=()
DRAWING_THUMBNAIL_BINARIES=()
for name in YAMLPreview YAMLThumbnail JSONPreview JSONThumbnail DrawingPreview DrawingThumbnail; do
    bundle="$STAGED_APP/Contents/PlugIns/$name.appex"
    mkdir -p "$bundle/Contents/MacOS"
    cp "$ROOT/Resources/$name-Info.plist" "$bundle/Contents/Info.plist"
done

SHARED=("$ROOT"/Sources/Shared/*.swift)
HOST_BINARIES=()
PREVIEW_BINARIES=()
THUMBNAIL_BINARIES=()
for architecture in "${ARCHITECTURES[@]}"; do
    case "$architecture" in
        arm64|x86_64) ;;
        *) echo "Unsupported architecture: $architecture" >&2; exit 1 ;;
    esac
    echo "Building for $architecture..."
    OBJECTS="$BUILD_DIR/objects/$architecture"
    mkdir -p "$OBJECTS"
    TARGET="$architecture-apple-macosx$MIN_MACOS"
    xcrun clang -target "$TARGET" -isysroot "$SDK" -O2 -fapplication-extension \
        -c "$ROOT/Sources/ArchiveBridge/ArchiveBridge.c" -o "$OBJECTS/ArchiveBridge.o"

    FLAGS=(-sdk "$SDK" -target "$TARGET" -swift-version 5 -O -whole-module-optimization
        -module-cache-path "$BUILD_DIR/module-cache"
        -framework AppKit -framework Quartz -framework QuickLookThumbnailing)
    MODEL_FLAGS=(-import-objc-header "$ROOT/Sources/ArchiveBridge/ArchiveBridge.h"
        -framework SceneKit
        -larchive)

    xcrun swiftc "${FLAGS[@]}" "${MODEL_FLAGS[@]}" -module-name MacPreviews \
        "${SHARED[@]}" "$ROOT/Sources/PreviewExtension/PreviewViewController.swift" \
        "${TEXT[@]}" "$ROOT/Sources/CodePreview.swift" "$ROOT/Sources/Drawing.swift" "$ROOT/Sources/DrawingPreview.swift" "$ROOT"/Sources/App/*.swift "$OBJECTS/ArchiveBridge.o" \
        -o "$OBJECTS/MacPreviews"

    # App extensions are executables entered through Foundation, without a Swift main.
    EXTENSION_FLAGS=(-parse-as-library -application-extension -emit-executable
        -Xlinker -e -Xlinker _NSExtensionMain
        -Xlinker -rpath -Xlinker @executable_path/../Frameworks
        -Xlinker -rpath -Xlinker @executable_path/../../../../Frameworks)
    xcrun swiftc "${FLAGS[@]}" "${MODEL_FLAGS[@]}" "${EXTENSION_FLAGS[@]}" -module-name MacPreviewsExtension \
        "${SHARED[@]}" "$ROOT/Sources/PreviewExtension/PreviewViewController.swift" \
        "$OBJECTS/ArchiveBridge.o" -o "$OBJECTS/PreviewExtension"
    xcrun swiftc "${FLAGS[@]}" "${MODEL_FLAGS[@]}" "${EXTENSION_FLAGS[@]}" -module-name ThreeMFThumbnailExtension \
        "${SHARED[@]}" "$ROOT/Sources/ThumbnailExtension/ThumbnailProvider.swift" \
        "$OBJECTS/ArchiveBridge.o" -o "$OBJECTS/ThumbnailExtension"

    for name in CodePreview CodeThumbnail; do
        xcrun swiftc "${FLAGS[@]}" "${EXTENSION_FLAGS[@]}" -module-name "$name" \
            "${TEXT[@]}" "$ROOT/Sources/$name.swift" -o "$OBJECTS/$name"
    done
    TEXT_PREVIEW_BINARIES+=("$OBJECTS/CodePreview")
    TEXT_THUMBNAIL_BINARIES+=("$OBJECTS/CodeThumbnail")
    for name in DrawingPreview DrawingThumbnail; do
        xcrun swiftc "${FLAGS[@]}" "${EXTENSION_FLAGS[@]}" -module-name "$name" \
            "$ROOT/Sources/Drawing.swift" "$ROOT/Sources/$name.swift" -o "$OBJECTS/$name"
    done
    DRAWING_PREVIEW_BINARIES+=("$OBJECTS/DrawingPreview")
    DRAWING_THUMBNAIL_BINARIES+=("$OBJECTS/DrawingThumbnail")
    HOST_BINARIES+=("$OBJECTS/MacPreviews")
    PREVIEW_BINARIES+=("$OBJECTS/PreviewExtension")
    THUMBNAIL_BINARIES+=("$OBJECTS/ThumbnailExtension")
done

xcrun lipo -create "${HOST_BINARIES[@]}" -output "$STAGED_APP/Contents/MacOS/MacPreviews"
xcrun lipo -create "${PREVIEW_BINARIES[@]}" -output "$PREVIEW/Contents/MacOS/PreviewExtension"
xcrun lipo -create "${THUMBNAIL_BINARIES[@]}" -output "$THUMBNAIL/Contents/MacOS/ThumbnailExtension"

for format in YAML JSON; do
    for kind in Preview Thumbnail; do
        name="$format$kind"
        if [[ "$kind" == Preview ]]; then
            binaries=("${TEXT_PREVIEW_BINARIES[@]}")
        else
            binaries=("${TEXT_THUMBNAIL_BINARIES[@]}")
        fi
        xcrun lipo -create "${binaries[@]}" -output "$STAGED_APP/Contents/PlugIns/$name.appex/Contents/MacOS/$name"
    done
done

xcrun lipo -create "${DRAWING_PREVIEW_BINARIES[@]}" -output "$STAGED_APP/Contents/PlugIns/DrawingPreview.appex/Contents/MacOS/DrawingPreview"
xcrun lipo -create "${DRAWING_THUMBNAIL_BINARIES[@]}" -output "$STAGED_APP/Contents/PlugIns/DrawingThumbnail.appex/Contents/MacOS/DrawingThumbnail"

# Sign nested code first. The default identity creates a local, ad-hoc build.
for bundle in "$STAGED_APP"/Contents/PlugIns/*.appex; do
    plutil -lint "$bundle/Contents/Info.plist"
    codesign --force --sign "$SIGN_IDENTITY" --timestamp=none \
        --entitlements "$ROOT/Resources/Extension.entitlements" "$bundle"
done
codesign --force --sign "$SIGN_IDENTITY" --timestamp=none \
    --entitlements "$ROOT/Resources/Host.entitlements" "$STAGED_APP"
codesign --verify --deep --strict "$STAGED_APP"
plutil -lint "$STAGED_APP/Contents/Info.plist"

# Replace the previous output only after the new app has built and verified.
rm -rf "$APP"
mv "$STAGED_APP" "$APP"
echo "Built: $APP"
