#!/bin/sh
# Builds build/FileWeb.app for Apple Silicon and Intel, ad-hoc signed.
# Set SIGN_IDENTITY to a Developer ID to sign a build you intend to distribute.
set -eu
cd "$(dirname "$0")/.."
version=$(cat VERSION)
app=build/FileWeb.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"

slices=""
for arch in arm64 x86_64; do
  triple="$arch-apple-macosx14.0"
  swift build -c release --product FileWeb --triple "$triple"
  slices="$slices $(swift build -c release --triple "$triple" --show-bin-path)/FileWeb"
done
# shellcheck disable=SC2086
lipo -create -output "$app/Contents/MacOS/FileWeb" $slices

cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>app.fileweb.FileWeb</string>
  <key>CFBundleName</key><string>FileWeb</string>
  <key>CFBundleExecutable</key><string>FileWeb</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$version</string>
  <key>CFBundleVersion</key><string>$version</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>LSUIElement</key><true/>
  <key>NSDesktopFolderUsageDescription</key><string>FileWeb reads file names and dates on your Desktop to find and organise what you ask for.</string>
  <key>NSDownloadsFolderUsageDescription</key><string>FileWeb reads file names and dates in Downloads to find and organise what you ask for.</string>
  <key>NSDocumentsFolderUsageDescription</key><string>FileWeb reads file names and dates in Documents to find and organise what you ask for.</string>
  <key>NSAppleEventsUsageDescription</key><string>FileWeb asks Finder where your desktop icons are, so the web can start from them.</string>
</dict></plist>
PLIST
plutil -lint -s "$app/Contents/Info.plist"
codesign --force --options runtime --sign "${SIGN_IDENTITY:--}" "$app"
echo "Built $app ($version, $(lipo -archs "$app/Contents/MacOS/FileWeb"))"
# `open` only brings a running copy forward, so the new build would not start.
if pgrep -x FileWeb >/dev/null; then
  echo "FileWeb is still running. Quit it from the menu bar before opening this build."
fi
