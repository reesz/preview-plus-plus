# Preview++

One companion app for Finder thumbnails and Space-bar Quick Look previews on macOS 13 or later. Each format has its own pair of sandboxed extensions.

| Format | Quick Look | Finder thumbnail |
| --- | --- | --- |
| 3MF | Rotate, zoom, reset, inspect dimensions and choose a Bambu plate | Embedded image when available, otherwise a SceneKit render |
| YAML and YML | Syntax colors, original line numbers, collapsible indentation blocks and ⌘F search | First 19 lines with syntax colors |
| JSON | Pretty printing, syntax colors, folding, search and a Raw view | First 19 formatted lines when macOS selects the provider |
| Excalidraw | Drawing with pan, zoom and Fit | Fitted drawing |

## Build and install

Use a Mac with Xcode 26 or newer selected as the developer directory. Run `./scripts/build.sh` to create the locally signed `build/Preview++.app`. No package downloads are needed. For a universal build use `ARCHS="arm64 x86_64" ./scripts/build.sh`.

Run `./scripts/install.sh --no-build` to copy the app to ~/Applications and register its eight extensions. Run `./scripts/install.sh` to rebuild and install in one step. The installer replaces the previous `macos-ext-previews.app` and leaves standalone viewers in place. If another provider handles the same file type, macOS may choose it instead.

## App icon

Open `Resources/Peek.icon` in Apple's Icon Composer to edit the original stacked cards and eye. The Mac build compiles this document into the app's asset catalog and a legacy ICNS. The same source supports iOS and iPadOS. Add it to the desired Xcode target and set **App Icon** to `Peek`. The default, dark and monochrome variants share geometry. The system applies the user's chosen tint to the monochrome layers.

## Choose previews

Open **Preview++** and select **Preview Settings** (⌘,). Each checkbox controls both the Quick Look preview and the Finder thumbnail for that format. All four formats start enabled. The installer preserves existing opt-outs and remembers which formats it already initialized. A dash means only one of the two extensions is enabled.

Changes use the current user's macOS PlugInKit settings. The app reads back each change and tries to restore the previous settings if one fails. You can also check **System Settings → General → Login Items & Extensions → Quick Look**. Finder can retain cached thumbnails. On macOS 26, JSON thumbnails may still use the built-in plain-text renderer even when Space opens the custom preview. Make sure **Show icon preview** is enabled in Finder's View Options.

Select a file in Finder and press Space. In YAML and formatted JSON, click a disclosure arrow beside a line number to fold a section. Search includes hidden lines and opens their enclosing sections. The arrows beside the search field move between matching lines. The companion app can also open files directly with ⌘O.

## Scope

Excalidraw previews render local .excalidraw JSON scenes with native drawing tools. Drag to pan, scroll or pinch to zoom, and double-click or press Fit to reset. Deleted elements are skipped. The preview approximates fonts, sketch strokes, fills, curves and arrowheads. Embedded raster images are decoded locally. Missing images have a placeholder and external content is never loaded. Scenes are limited to 32 MiB and 30,000 elements.

JSON opens formatted by default. Switch to **Raw** to see the original spacing and line numbers. Formatting preserves key order, duplicate keys, numeric precision and escape sequences. If parsing fails or the formatted output exceeds 100,000 lines or 12 MiB, the preview falls back to the original text.

JSON and YAML previews read UTF-8 or BOM-marked UTF-16 as text. Highlighting and folding use lexical rules and indentation. They do not execute tags, resolve aliases, validate YAML, or load external resources. The preview limit is 4 MiB and 100,000 lines. Finder thumbnails can show configuration values.

3MF supports mesh geometry, components, build transforms, base colors and Bambu plate metadata. The preview approximates colors and omits texture maps, proprietary filament painting and toolpaths. The plate menu appears for files with plate metadata.

## Lightweight checks

The build verifies signatures and property lists. To check folding, first-install defaults, update behavior and failure recovery without running the app or changing Quick Look, run

```sh
mkdir -p build
xcrun swiftc Sources/App/Extensions.swift Sources/Text/CodeDocument.swift Sources/Text/JSONLayout.swift scripts/check.swift -o build/check
build/check
```

The optional `python3 scripts/smoke-test.py` runs the built host on three temporary 3MF packages. For a manual integration check, install the app, try all four file types in Finder, then disable one format and check the other still works. Reinstall and confirm the disabled format stays off.

To remove the app, move ~/Applications/Preview++.app to the Trash.
