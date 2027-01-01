#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
app="$stage/Fotobuch.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$stage/Fotobuch.iconset" build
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
    sips -z "$((size*scale))" "$((size*scale))" "$stage/icon.png" --out "$stage/Fotobuch.iconset/icon_${size}x${size}${suffix}.png" >/dev/null
  done
done
iconutil -c icns "$stage/Fotobuch.iconset" -o "$app/Contents/Resources/Fotobuch.icns"
for arch in arm64 x86_64; do
  xcrun swiftc -O -module-cache-path "$stage/modules" -target "$arch-apple-macos14.0" App.swift AllTexts.swift BookDates.swift BookGuide.swift Analysis.swift BookCheck.swift BookCover.swift BookDesign.swift BookMove.swift BookPages.swift BookPhotos.swift BookPreview.swift BookStages.swift BookReview.swift BookShelf.swift BookSpan.swift BookText.swift BookWall.swift BookStrip.swift BookZoom.swift CaptionIdeas.swift SmartCrop.swift Commands.swift CoverLayouts.swift Dates.swift DigitalBook.swift Editor.swift Edits.swift ExportProgress.swift FolderCleanup.swift PageLayouts.swift PanelKit.swift FolderRename.swift Glass.swift Interface.swift Komoot.swift Library.swift Loading.swift MapPress.swift MapStyles.swift MapTiles.swift PhotoImport.swift PhotoLook.swift PhotoSense.swift PhotoSteps.swift PhotoWords.swift PhotoNotes.swift PhotoPeriod.swift PhotoSearch.swift Places.swift Projects.swift Providers.swift Review.swift StageList.swift Stages.swift TextStyles.swift TextWriting.swift Tours.swift Welcome.swift -o "$stage/$arch"
done
lipo -create "$stage/arm64" "$stage/x86_64" -output "$app/Contents/MacOS/Fotobuch"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
ditto "$app" "build/Fotobuch.app"
ditto -c -k --sequesterRsrc --keepParent "$app" "$stage/Fotobuch.zip"
mv "$stage/Fotobuch.zip" build/
echo "Fertig: build/Fotobuch.app"
