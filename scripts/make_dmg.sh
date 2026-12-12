#!/bin/sh
# Установщик для GitHub Releases: универсальная сборка (Apple Silicon + Intel), ad-hoc подпись,
# DMG с ярлыком «Программы» и короткой инструкцией первого запуска.
set -e
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" ForceClickManager/Info.plist)
OUT="dist"
rm -rf build/release "$OUT"
xcodebuild -project ForceClickManager.xcodeproj -scheme ForceClickManager -configuration Release \
  -derivedDataPath build/release ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO build
APP="build/release/Build/Products/Release/Force Click Manager.app"
codesign --force --deep --sign - "$APP"
lipo -archs "$APP/Contents/MacOS/Force Click Manager"

STAGE="$OUT/stage"
mkdir -p "$STAGE"
ditto "$APP" "$STAGE/Force Click Manager.app"
ln -s /Applications "$STAGE/Applications"
cp scripts/first-launch.txt "$STAGE/First launch — Первый запуск.txt"
hdiutil create -volname "Force Click Manager $VERSION" -srcfolder "$STAGE" -ov -format UDZO -fs HFS+ \
  "$OUT/ForceClickManager.dmg"
rm -rf "$STAGE"
shasum -a 256 "$OUT/ForceClickManager.dmg"
