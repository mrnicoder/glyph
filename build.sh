#!/bin/bash
# Собирает «Glyph» и установочный файл из исходников в этой папке. Ничего не скачивает: внешних зависимостей нет.
#   ./build.sh          — собрать установочный файл Glyph.dmg
#   ./build.sh test     — ещё и прогнать проверки движка и ввода
set -euo pipefail
cd "$(dirname "$0")"
# Достаточно Command Line Tools: Xcode и его лицензия не нужны.
if [ -x /Library/Developer/CommandLineTools/usr/bin/swift ]; then export DEVELOPER_DIR=/Library/Developer/CommandLineTools; fi
command -v swift >/dev/null || { echo "Нужны инструменты Apple. Установите: xcode-select --install"; exit 1; }
# В Command Line Tools с SDK 27.3 нет плагина SwiftUIMacros, и SwiftUI с ним не собирается. Поэтому SDK задан явно.
export SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk
[ -d "$SDKROOT" ] || { echo "Ошибка: нет $SDKROOT. Нужны Command Line Tools с SDK macOS 26.5."; exit 1; }

# Постоянный ключ подписи: с ним разрешение «Универсальный доступ» переживает пересборку.
KEYCHAIN="${GLYPH_KEYCHAIN:-$HOME/Library/Keychains/glyph-signing.keychain-db}"; SERVICE="${GLYPH_KEY_SERVICE:-glyph-signing}"
if [ ! -f "$KEYCHAIN" ] || ! security find-generic-password -a glyph -s "$SERVICE" >/dev/null 2>&1; then
  echo "Ошибка: нет ключа подписи. Сначала выполните Tools/signing-key.sh"; exit 1
fi

# Всё собирается во временной папке. Прежние Glyph.app и Glyph.dmg заменяются в самом конце, если не было ни одной ошибки.
mkdir -p .build; WORK="$(mktemp -d "$PWD/.build/work.XXXXXX")"; trap 'rm -rf "${WORK:?}"' EXIT
compile() {
  swift build "$@" >"$WORK/swift.log" 2>&1 && return
  echo "Ошибка компиляции:"; grep "error:" "$WORK/swift.log" || cat "$WORK/swift.log"
  exit 1
}

BINS=()
for ARCH in arm64 x86_64; do
  echo "Компиляция для $ARCH…"
  OPT=(-c release --triple "$ARCH-apple-macosx14.0" --scratch-path ".build/$ARCH")
  compile "${OPT[@]}" --product Tumbler
  BINS+=("$(swift build "${OPT[@]}" --show-bin-path)/Tumbler")
done
# Рядом с моделью лежат суммы списков, из которых она собрана. Списки изменились — модель собирается заново.
# По времени файлов судить нельзя: в свежей копии репозитория оно случайное.
SUMS=Resources/model.data.sha256
if [ ! -f Resources/model.bin ] || [ ! -f "$SUMS" ] || ! shasum -a 256 --status -c "$SUMS"; then
  echo "Списки слов изменились, собираю модель. Resources/model.bin и $SUMS сохраните в git вместе."
  swift run -c release modelbuilder Data "$WORK/model.bin"
  shasum -a 256 Data/{en,ru}.{common,words} >"$WORK/model.sums"
  mv -f "$WORK/model.bin" Resources/model.bin; mv -f "$WORK/model.sums" "$SUMS"
fi
if [ ! -f Resources/AppIcon.icns ]; then
  mkdir -p .build/icon
  swiftc -O Tools/make-icon.swift -o .build/icon/make-icon
  .build/icon/make-icon .build/icon/AppIcon.iconset
  iconutil -c icns .build/icon/AppIcon.iconset -o Resources/AppIcon.icns
fi

NAME="Glyph.app"; APP="$WORK/$NAME"; DMG="Glyph.dmg"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
lipo -create "${BINS[@]}" -output "$APP/Contents/MacOS/Tumbler"
strip -x "$APP/Contents/MacOS/Tumbler"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/model.bin Resources/AppIcon.icns "$APP/Contents/Resources/"
cp -R Resources/ru.lproj Resources/en.lproj "$APP/Contents/Resources/"
# Пароль идёт через стандартный ввод: в аргументах его увидел бы любой процесс.
PASS="$(security find-generic-password -a glyph -s "$SERVICE" -w)"
printf 'unlock-keychain -p %s "%s"\n' "$PASS" "$KEYCHAIN" | security -i
KEY="$(security find-certificate -c Glyph -Z "$KEYCHAIN" | awk '/^SHA-1/{print $3}')"
codesign --force --sign "$KEY" --keychain "$KEYCHAIN" --options runtime --timestamp=none --entitlements Resources/Tumbler.entitlements "$APP"
codesign --verify --strict --all-architectures "$APP"
REQ="$(codesign -d -r- "$APP" 2>&1)"
[[ "$REQ" == *"certificate leaf"* ]] || { echo "Ошибка: подпись не привязана к постоянному ключу: $REQ"; exit 1; }

STAGE="$WORK/dmg"; mkdir "$STAGE"
ditto "$APP" "$STAGE/$NAME"
cp "Installer/Как установить.txt" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
hdiutil create -quiet -volname "Glyph" -srcfolder "$STAGE" -fs HFS+ -format UDZO "$WORK/$DMG"
hdiutil verify -quiet "$WORK/$DMG"
rm -rf ".build/$NAME"; mv "$APP" ".build/$NAME"; mv -f "$WORK/$DMG" "$DMG"
echo "Готово: установочный файл $DMG ($(du -h "$DMG" | cut -f1 | tr -d ' '))"

if [ "${1:-}" = test ]; then
  compile -c release --product selftest
  compile -c release --product livetest
  T=.build/release/selftest; "$T" units; "$T" gate; "$T" fuzz 5 "$RANDOM"; "$T" speed
  .build/release/livetest units
fi
