#!/bin/bash
# Независимая проверка приватности. Пользуется только инструментами macOS и ничего не меняет.
#   ./verify.sh [путь к Glyph.app]
# Код выхода: 0 — всё проверено и в порядке, 1 — есть проблемы, 2 — программа не найдена, 3 — проверено не всё.
cd "$(dirname "$0")"
if [ -x /Library/Developer/CommandLineTools/usr/bin/cc ]; then export DEVELOPER_DIR=/Library/Developer/CommandLineTools; fi
APP="${1:-}"
if [ -z "$APP" ]; then for a in "/Applications/Glyph.app" "$HOME/Applications/Glyph.app" ".build/Glyph.app"; do [ -d "$a" ] && APP="$a" && break; done; fi
[ -d "$APP" ] || { echo "Не найден Glyph.app. Сначала запустите ./build.sh"; exit 2; }
BIN="$APP/Contents/MacOS/Tumbler"; FAIL=0; SKIP=0
ok()  { echo "✓ $1"; }
bad() { echo "✗ $1"; FAIL=1; }
skip() { echo "? НЕ ПРОВЕРЕНО: $1"; SKIP=1; }
echo "Проверяю: $APP"; echo

echo "1. Подпись и права"
codesign --verify --strict "$APP" 2>/dev/null && ok "программа не изменена после сборки" || bad "подпись повреждена: файлы программы изменены"
SIGN="$(codesign -d -r- "$APP" 2>&1)"
case "$SIGN" in
  *'certificate leaf = H"'*) echo "  подписана постоянным ключом: разрешение переживёт пересборку (${SIGN##*certificate leaf = })" ;;
  *'designated => cdhash'*) echo "  подписана ad-hoc, без ключа: каждая пересборка сбрасывает разрешение" ;;
  *) skip "чем подписана программа: $SIGN" ;;
esac
RIGHTS="$(codesign -d --entitlements - --xml "$APP" 2>/dev/null | plutil -convert json -o - - 2>/dev/null)"
[[ "$RIGHTS" == *'"com.apple.security.app-sandbox":true'* ]] && ok "включена песочница macOS" || bad "песочница выключена"
[[ "$RIGHTS" == *'com.apple.security.network'* ]] && bad "есть право на сеть" || ok "права на сеть нет"
[[ "$RIGHTS" == *'(allow'* || "$RIGHTS" == *'com.apple.security.files'* || "$RIGHTS" == *'com.apple.security.temporary-exception.mach'* ]] && bad "есть дополнительные разрешения" || ok "дополнительных разрешений нет, только запреты"
echo "  открывать адреса песочница разрешает: это нужно кнопке «Открыть настройки»"
LOUD="$(sed 's/\\"//g' <<<"$RIGHTS" | grep -o '"(deny[^"]*' | grep -v no-report)"
[[ "$RIGHTS" == *no-report* && -z "$LOUD" ]] && ok "запреты не останавливают программу ради отчёта" || bad "запреты с отчётом: macOS будет замораживать программу, и нажатия пропадут"
FLAGS="$(codesign -dv "$APP" 2>&1 | grep -o 'flags=[^ ]*')"
[[ "$FLAGS" == *runtime* ]] && ok "защита от внедрения чужого кода включена" || bad "защита от внедрения кода выключена"

echo; echo "2. Из чего состоит программа"
if LIBS="$(otool -L "$BIN")"; then
  OTHER="$(awk '/^\t/{print $1}' <<<"$LIBS" | sort -u | grep -v -E '^(/System/Library/|/usr/lib/)')"
  [ -z "$OTHER" ] && ok "только библиотеки самой macOS" || bad "посторонние библиотеки: $OTHER"
else skip "библиотеки: otool не сработал"; fi
if SYMS="$(nm -u "$BIN")"; then
  NET="$(grep -E '_(socket|connect|connectx|send|sendto|sendmsg|getaddrinfo|gethostbyname|nw_[a-z_]+|CFSocket[A-Za-z]*|CFStreamCreate[A-Za-z]*|CFHTTP[A-Za-z]*|CFNetwork[A-Za-z]*)$|URLSession|URLRequest|NWConnection|NWListener|NSURLConnection|NSStream|WKWebView|NetService|MCSession' <<<"$SYMS")"
  [ -z "$NET" ] && ok "программа не обращается ни к одной сетевой функции" || bad "найдены сетевые функции: $NET"
else skip "сетевые функции: nm не сработал"; fi
if [ -d Sources ]; then
  SRC="$(grep -rnE 'URLSession|URLRequest|NWConnection|import Network|CFSocket|CFStream|socket\(|WKWebView|Process\(\)|NSAppleScript' Sources/Core Sources/Input Sources/Tumbler)"
  [ -z "$SRC" ] && ok "в исходном коде приложения сетевых вызовов нет" || bad "в исходном коде: $SRC"
  grep -q 'dependencies: \[\],' Package.swift && ok "внешних зависимостей нет" || bad "в Package.swift есть зависимости"
fi
# Ядро открытие адресов не запрещает, поэтому по исходникам: вызов один, и адрес один — раздел настроек.
if [ -d Sources ]; then
  APPSRC=(Sources/Core Sources/Input Sources/Tumbler)
  CALLS="$(grep -rhoE '\.open(URL|Application|File)?\b[[:space:]]*\(?|openURL|openApplication|launchApplication|\bLink[[:space:]]*\(|LSOpen|NSSharingService' "${APPSRC[@]}")"
  URLS="$(grep -rhoE '"[A-Za-z][A-Za-z0-9+.-]+:[^" \]+|[A-Za-z][A-Za-z0-9+.-]*://[^" )]*' "${APPSRC[@]}")"
  [[ "$CALLS" == '.open(' && "$URLS" == '"x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility' ]] &&
    grep -rqF 'NSWorkspace.shared.open(URL(string: Self.accessSettings)!)' "${APPSRC[@]}" &&
    ok "исходники в этой папке открывают только раздел настроек доступа" || bad "исходники в этой папке открывают не только раздел настроек: $CALLS $URLS"
else skip "открытие адресов: нет папки Sources"; fi

echo; echo "3. Что ядро macOS разрешает работающей программе"
# Ищем процесс, запущенный именно из проверяемого файла: рядом может работать другая копия.
PID="$(lsof -t -a -d txt "$BIN" 2>/dev/null | head -1)"
if [ -z "$PID" ]; then skip "запреты ядра и соединения: эта копия Glyph не запущена. Запустите её и повторите проверку"
else
  T="$(mktemp -d)"
  if cc -O2 Tools/sandbox-check.c -o "$T/check"; then
    "$T/check" "$PID"
    case $? in 0) ;; 1) FAIL=1 ;; *) skip "запреты ядра: файл проверки не сработал" ;; esac
    CONTROL="$("$T/check" $$)"; RC=$?
    case "$RC:$CONTROL" in
      1:*"НЕ в песочнице"*) ok "контроль: у обычного процесса (этого окна терминала) таких запретов нет" ;;
      0:*|1:*) bad "проверка не отличает песочницу от её отсутствия" ;;
      *) skip "контроль: файл проверки не сработал" ;;
    esac
  else skip "запреты ядра: Tools/sandbox-check.c не собрался"; fi
  rm -rf "$T"
  SOCK="$(lsof -nP -a -p "$PID" -i 2>/dev/null | tail -n +2)"
  [ -z "$SOCK" ] && ok "открытых сетевых соединений нет" || bad "соединения: $SOCK"
fi

echo; echo "4. Что лежит на диске"
D="$HOME/Library/Containers/local.tumbler/Data/Library/Preferences/local.tumbler.plist"
echo "  Единственный файл с данными: $D"
echo "  Его содержимое программа показывает сама: Настройки → Приватность → Показать файл настроек"
echo
if [ $FAIL = 1 ]; then echo "Итог: есть проблемы, см. строки с ✗"; exit 1; fi
if [ $SKIP = 1 ]; then echo "Итог: проверено не всё, см. строки с «НЕ ПРОВЕРЕНО»"; exit 3; fi
echo "Итог: все проверки пройдены"
