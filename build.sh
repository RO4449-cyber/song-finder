#!/bin/bash
# Builds "Song Finder.app" next to this script (Apple silicon + Intel).
# ./build.sh --dmg also makes SongFinder.dmg.
set -euo pipefail
cd "$(dirname "$0")"
NAME="Song Finder.app"
TMP=$(mktemp -d); APP="$TMP/$NAME"; trap 'rm -rf "$TMP"' EXIT
pids=()
for arch in arm64 x86_64; do
  swiftc -O -swift-version 6 -parse-as-library -target $arch-apple-macosx14.0 SongFinder.swift -o "$TMP/$arch" & pids+=($!)
done
for pid in "${pids[@]}"; do wait "$pid"; done
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
lipo -create "$TMP/arm64" "$TMP/x86_64" -output "$APP/Contents/MacOS/SongFinder"
strip -S "$APP/Contents/MacOS/SongFinder"  # no debug info, so no paths from this Mac
cp engine.py AppIcon.icns "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.songfinder</string>
<key>CFBundleName</key><string>Song Finder</string>
<key>CFBundleExecutable</key><string>SongFinder</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>NSHumanReadableCopyright</key><string>MIT License</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
P
# Signed in the temp folder: iCloud-synced folders add attributes that codesign rejects.
xattr -cr "$APP"
codesign --force --sign - "$APP"
codesign --verify --strict "$APP"
rm -rf "$NAME"; ditto "$APP" "$NAME"
echo "Built $PWD/$NAME"
if [ "${1:-}" = "--dmg" ]; then
  mkdir "$TMP/dmg"; ditto "$APP" "$TMP/dmg/$NAME"; ln -s /Applications "$TMP/dmg/Applications"
  hdiutil create -quiet -ov -volname "Song Finder" -srcfolder "$TMP/dmg" -fs HFS+ -format UDZO SongFinder.dmg
  echo "Built $PWD/SongFinder.dmg"
fi
