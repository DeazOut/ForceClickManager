#!/bin/sh
# Сборка, постоянная локальная подпись, установка в /Applications и запуск.
# Постоянная подпись нужна, чтобы разрешение «Универсальный доступ» не сбрасывалось после каждой пересборки.
set -e
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
xcodebuild -project ChtoEto.xcodeproj -scheme ChtoEto -configuration Release -derivedDataPath build build

ID="ChtoEto Local Signing"
KC="$HOME/Library/Keychains/login.keychain-db"
if ! security find-certificate -c "$ID" "$KC" >/dev/null 2>&1; then
  T=$(mktemp -d)
  printf '[req]\ndistinguished_name=dn\nx509_extensions=ext\nprompt=no\n[dn]\nCN=%s\n[ext]\nbasicConstraints=critical,CA:false\nkeyUsage=critical,digitalSignature\nextendedKeyUsage=critical,codeSigning\n' "$ID" > "$T/c.cnf"
  /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -keyout "$T/key.pem" -out "$T/cert.pem" -days 3650 -config "$T/c.cnf"
  /usr/bin/openssl pkcs12 -export -inkey "$T/key.pem" -in "$T/cert.pem" -out "$T/id.p12" -passout pass:chtoeto -name "$ID" \
    -keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-3DES -macalg sha1
  security import "$T/id.p12" -k "$KC" -P chtoeto -T /usr/bin/codesign
  rm -rf "$T"
fi

pkill -x ChtoEto || true
rm -rf /Applications/ChtoEto.app
ditto build/Build/Products/Release/ChtoEto.app /Applications/ChtoEto.app
codesign --force --deep --sign "$ID" --keychain "$KC" /Applications/ChtoEto.app
open /Applications/ChtoEto.app
echo "Готово: /Applications/ChtoEto.app"
