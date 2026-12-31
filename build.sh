#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
app="$stage/Bildauswahl.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$stage/Bildauswahl.iconset" build
# Manchen Command Line Tools fehlt für das neueste SDK das SwiftUI-Makro-Plugin.
# Dann das neueste installierte SDK nehmen, mit dem SwiftUI funktioniert.
# Ein von außen gesetztes SDKROOT hat Vorrang.
cat > "$stage/probe.swift" <<'SWIFT'
import SwiftUI
struct Probe: View {
    @State private var on = false
    var body: some View { Toggle("", isOn: $on) }
}
SWIFT
sdk_works() {
  xcrun swiftc -typecheck -parse-as-library -module-cache-path "$stage/modules" -target arm64-apple-macos14.0 "$stage/probe.swift" >/dev/null 2>&1
}
if [[ -z "${SDKROOT:-}" ]] && ! sdk_works; then
  found=""
  while IFS= read -r sdk; do
    export SDKROOT="$sdk"
    if sdk_works; then found="$sdk"; break; fi
  done < <(find /Library/Developer/CommandLineTools/SDKs -maxdepth 1 -type d -name 'MacOSX*.sdk' 2>/dev/null | sort -rV)
  if [[ -z "$found" ]]; then
    echo "Kein installiertes macOS-SDK kann SwiftUI übersetzen. Bitte die Command Line Tools aktualisieren oder Xcode installieren." >&2
    exit 1
  fi
  echo "Verwende SDK: $found"
fi

cp Info.plist "$app/Contents/Info.plist"
cp LICENSE "$app/Contents/Resources/LICENSE.txt"
xcrun swift Icon.swift "$stage/icon.png"
for size in 16 32 128 256 512; do
  for scale in 1 2; do
    suffix=""
    if [[ $scale == 2 ]]; then suffix="@2x"; fi
    sips -z "$((size*scale))" "$((size*scale))" "$stage/icon.png" --out "$stage/Bildauswahl.iconset/icon_${size}x${size}${suffix}.png" >/dev/null
  done
done
iconutil -c icns "$stage/Bildauswahl.iconset" -o "$app/Contents/Resources/Bildauswahl.icns"
for arch in arm64 x86_64; do
  xcrun swiftc -O -module-cache-path "$stage/modules" -target "$arch-apple-macos14.0" App.swift AllTexts.swift BookDates.swift BookGuide.swift Analysis.swift BookCover.swift BookDesign.swift BookMove.swift BookPages.swift BookPhotos.swift BookPreview.swift BookStages.swift BookReview.swift BookShelf.swift BookText.swift BookWall.swift BookStrip.swift BookZoom.swift CaptionIdeas.swift Commands.swift CoverLayouts.swift Dates.swift Editor.swift Edits.swift ExportProgress.swift FolderCleanup.swift PageLayouts.swift PanelKit.swift FolderRename.swift Interface.swift Komoot.swift Library.swift Loading.swift MapPress.swift MapStyles.swift MapTiles.swift PhotoImport.swift PhotoNotes.swift PhotoPeriod.swift PhotoSearch.swift Places.swift Projects.swift Providers.swift Review.swift StageList.swift Stages.swift TextStyles.swift TextWriting.swift Tours.swift Welcome.swift -o "$stage/$arch"
done
lipo -create "$stage/arm64" "$stage/x86_64" -output "$app/Contents/MacOS/Bildauswahl"

# Das Hilfsprogramm für Vorschläge zu Bildunterschriften braucht das SDK von macOS 27. Fehlt es, entsteht die App ohne diese Vorschläge.
describe="$app/Contents/Helpers/Describe"
mkdir -p "$app/Contents/Helpers"
while IFS= read -r sdk; do
  if SDKROOT="$sdk" xcrun swiftc -O -parse-as-library -module-cache-path "$stage/modules-helper" -target arm64-apple-macos27.0 helper/Describe.swift -o "$describe" >/dev/null 2>&1; then break; fi
done < <({ find /Library/Developer/CommandLineTools/SDKs -maxdepth 1 -type d -name 'MacOSX[0-9]*.sdk' 2>/dev/null | sort -rV; env -u SDKROOT xcrun --sdk macosx --show-sdk-path 2>/dev/null; } || true)
if [[ -x "$describe" ]]; then codesign --force --sign - "$describe"; echo "Mit Vorschlägen für Bildunterschriften"
else rm -rf "$app/Contents/Helpers"; echo "Ohne Vorschläge für Bildunterschriften: Dafür fehlt das SDK von macOS 27."; fi
codesign --force --sign - "$app"
codesign --verify --strict "$app"
ditto "$app" "build/Bildauswahl.app"
ditto -c -k --sequesterRsrc --keepParent "$app" "$stage/Bildauswahl.zip"
mv "$stage/Bildauswahl.zip" build/
echo "Fertig: build/Bildauswahl.app"
