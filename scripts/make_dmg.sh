#!/bin/sh
# Установщик для GitHub Releases: универсальная сборка (Apple Silicon + Intel), ad-hoc подпись,
# DMG с привычным окном: иконка приложения → стрелка → «Программы», подсказка первого запуска на фоне.
set -e
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" ForceClickManager/Info.plist)
OUT="dist"
VOL="Force Click Manager"
APPNAME="Force Click Manager.app"
rm -rf build/release "$OUT"
mkdir -p "$OUT"
xcodebuild -project ForceClickManager.xcodeproj -scheme ForceClickManager -configuration Release \
  -derivedDataPath build/release ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO build
APP="build/release/Build/Products/Release/$APPNAME"
# Подпись постоянным сертификатом (тем же, что в install.sh): автообновление сверяет подпись новой версии
# с установленной, а «Универсальный доступ» не сбрасывается после обновления. Сертификат создаёт install.sh.
ID="Force Click Manager Local Signing"
KC="$HOME/Library/Keychains/login.keychain-db"
if security find-certificate -c "$ID" "$KC" >/dev/null 2>&1; then
  codesign --force --deep --sign "$ID" --keychain "$KC" "$APP"
else
  echo "ВНИМАНИЕ: нет сертификата «$ID» — сначала запустите scripts/install.sh. Подписываю ad-hoc, автообновление у пользователей работать не будет."
  codesign --force --deep --sign - "$APP"
fi
codesign -dr - "$APP" 2>&1 | tail -1
lipo -archs "$APP/Contents/MacOS/Force Click Manager"

# Фон окна: обычный и Retina в одном TIFF.
tiffutil -cathidpicheck scripts/dmg/background.png scripts/dmg/background@2x.png -out "$OUT/background.tiff"

# Если том с таким именем остался смонтирован с прошлой сборки — отключаем.
[ -d "/Volumes/$VOL" ] && hdiutil detach "/Volumes/$VOL" -force || true

RW="$OUT/rw.dmg"
hdiutil create -size 60m -fs HFS+ -volname "$VOL" -ov "$RW"
hdiutil attach "$RW" -readwrite -noverify -noautoopen -mountpoint "/Volumes/$VOL"
ditto "$APP" "/Volumes/$VOL/$APPNAME"
ln -s /Applications "/Volumes/$VOL/Applications"
mkdir "/Volumes/$VOL/.background"
cp "$OUT/background.tiff" "/Volumes/$VOL/.background/background.tiff"

# Оформление окна через Finder. Если macOS не разрешила управлять Finder — будет обычный DMG.
osascript <<OSA || echo "Finder: оформление окна пропущено"
tell application "Finder"
  tell disk "$VOL"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set the bounds of container window to {200, 120, 860, 582}
    set opts to the icon view options of container window
    set arrangement of opts to not arranged
    set icon size of opts to 112
    set text size of opts to 13
    set background picture of opts to file ".background:background.tiff"
    set position of item "$APPNAME" of container window to {170, 180}
    set position of item "Applications" of container window to {490, 180}
    update without registering applications
    delay 1
    close
  end tell
end tell
OSA
chflags hidden "/Volumes/$VOL/.background" 2>/dev/null || true
sync
hdiutil detach "/Volumes/$VOL" -force
hdiutil convert "$RW" -format UDZO -imagekey zlib-level=9 -ov -o "$OUT/ForceClickManager.dmg"
rm -f "$RW" "$OUT/background.tiff"
echo "VERSION=$VERSION"
shasum -a 256 "$OUT/ForceClickManager.dmg"
