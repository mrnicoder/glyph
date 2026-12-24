#!/bin/bash
# Один раз создаёт постоянный ключ подписи. С ним macOS считает новую сборку той же программой и не сбрасывает разрешение.
#   Tools/signing-key.sh
# Ключ лежит в отдельной связке, её случайный пароль — в связке «Вход». Доверие системы и список связок не меняются.
# Для проверки можно взять другую связку и другую запись: GLYPH_KEYCHAIN=<путь> GLYPH_KEY_SERVICE=<имя>. Те же имена понимает build.sh.
set -euo pipefail
umask 077
KEYCHAIN="${GLYPH_KEYCHAIN:-$HOME/Library/Keychains/glyph-signing.keychain-db}"; SERVICE="${GLYPH_KEY_SERVICE:-glyph-signing}"
has_password() { security find-generic-password -a glyph -s "$SERVICE" >/dev/null 2>&1; }

if [ -e "$KEYCHAIN" ]; then
  has_password || { echo "Ошибка: связка $KEYCHAIN есть, а её пароля (запись $SERVICE в связке «Вход») нет. Ничего не изменено."; exit 1; }
  echo "Ключ уже есть, ничего не изменено: $KEYCHAIN"; exit 0
fi
if has_password; then echo "Ошибка: запись $SERVICE в связке «Вход» есть, а связки $KEYCHAIN нет. Ничего не изменено."; exit 1; fi

# Всё, что ниже, при любой ошибке или прерывании убирается целиком: полусозданной связки не остаётся.
T="$(mktemp -d)"; DONE=
cleanup() {
  rm -rf "${T:?}"
  [ -z "$DONE" ] || return 0
  if [ -e "$KEYCHAIN" ]; then security delete-keychain "$KEYCHAIN"; fi
  if has_password; then security delete-generic-password -a glyph -s "$SERVICE" >/dev/null; fi
  echo "Ключ не создан, всё начатое убрано."
}
trap cleanup EXIT; trap 'exit 130' INT TERM HUP

# Команды с паролем идут через стандартный ввод: в аргументах их увидел бы любой процесс.
secret() { printf '%s\n' "$1" | security -i >/dev/null; }
PASS="$(/usr/bin/openssl rand -hex 24)"
cat > "$T/cert.conf" <<'S'
[req]
distinguished_name = name
x509_extensions = ext
prompt = no
[name]
CN = Glyph
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
S
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 7300 -config "$T/cert.conf" -keyout "$T/key" -out "$T/cert" 2>"$T/log" || { cat "$T/log"; exit 1; }
printf '%s\n' "$PASS" | /usr/bin/openssl pkcs12 -export -name Glyph -inkey "$T/key" -in "$T/cert" -out "$T/key.p12" -passout stdin

secret "create-keychain -p $PASS \"$KEYCHAIN\""
security set-keychain-settings "$KEYCHAIN"      # без автоблокировки
secret "import \"$T/key.p12\" -k \"$KEYCHAIN\" -f pkcs12 -P $PASS -T /usr/bin/codesign"
secret "set-key-partition-list -S apple-tool:,apple: -s -k $PASS \"$KEYCHAIN\""
secret "add-generic-password -a glyph -s \"$SERVICE\" -T /usr/bin/security -w $PASS"

# Пробная подпись: ключ должен работать без вопросов на экране.
SHA="$(security find-certificate -c Glyph -Z "$KEYCHAIN" | awk '/^SHA-1/{print $3}')"
cp /usr/bin/true "$T/probe"
codesign --force --sign "$SHA" --keychain "$KEYCHAIN" --timestamp=none "$T/probe"
# Пароль из записи должен открывать связку: без него следующая сборка не подпишется, а новый ключ сбросит разрешение.
has_password || { echo "Ошибка: пароль не сохранился в связке «Вход»."; exit 1; }
SAVED="$(security find-generic-password -a glyph -s "$SERVICE" -w)"
security lock-keychain "$KEYCHAIN"
secret "unlock-keychain -p $SAVED \"$KEYCHAIN\"" || { echo "Ошибка: сохранённый пароль не открывает связку."; exit 1; }
DONE=1
echo "Готово: ключ $SHA в связке $KEYCHAIN"
