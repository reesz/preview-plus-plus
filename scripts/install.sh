#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SOURCE="$ROOT/build/Preview++.app"
DESTINATION="$HOME/Applications/Preview++.app"

case "${1:-}" in
    "") "$ROOT/scripts/build.sh" ;;
    --no-build) ;;
    *) echo "Usage: $0 [--no-build]" >&2; exit 1 ;;
esac
if [[ ! -d "$SOURCE" ]]; then
    echo "Build the app first: $ROOT/scripts/build.sh" >&2
    exit 1
fi
codesign --verify --deep --strict "$SOURCE"
mkdir -p "$HOME/Applications"
STAGING="$(mktemp -d "$HOME/Applications/.preview-plus-plus-install.XXXXXX")"
trap 'rm -rf "$STAGING"' EXIT
ditto "$SOURCE" "$STAGING/Preview++.app"
codesign --verify --deep --strict "$STAGING/Preview++.app"

# Migrate the original bundle on the first install under the new name.
PREVIOUS="$DESTINATION"
if [[ ! -e "$DESTINATION" && ! -L "$DESTINATION" ]]; then
    PREVIOUS="$HOME/Applications/macos-ext-previews.app"
fi
if [[ -e "$PREVIOUS" || -L "$PREVIOUS" ]]; then
    INSTALLED_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$PREVIOUS/Contents/Info.plist" 2>/dev/null || true)"
    if [[ "$INSTALLED_ID" != local.macos-ext-previews ]]; then
        echo "A different app already exists at: $PREVIOUS" >&2
        exit 1
    fi
    mv "$PREVIOUS" "$STAGING/Previous.app"
fi
if ! mv "$STAGING/Preview++.app" "$DESTINATION"; then
    if [[ -d "$STAGING/Previous.app" ]]; then
        mv "$STAGING/Previous.app" "$PREVIOUS"
    fi
    exit 1
fi

LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
"$LSREGISTER" -f "$DESTINATION"
for bundle in "$DESTINATION"/Contents/PlugIns/*.appex; do
    identifier=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$bundle/Contents/Info.plist")
    # Launch Services may still be updating the old app at the same path.
    for attempt in 1 2 3 4 5; do
        pluginkit -a "$bundle"
        if pluginkit -m -v -i "$identifier" | grep -Fq "$bundle"; then
            break
        fi
        if [[ "$attempt" == 5 ]]; then
            echo "Could not register $identifier" >&2
            exit 1
        fi
        sleep 0.5
    done
done
"$DESTINATION/Contents/MacOS/Preview++" --initialize-extensions
echo "Installed: $DESTINATION"
echo "Open Preview++ to adjust Finder previews."
