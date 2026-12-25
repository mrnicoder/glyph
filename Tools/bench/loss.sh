#!/bin/bash
# Не теряются ли нажатия под нагрузкой. Каждый раз запускает «Glyph» заново: важны именно первые исправления.
#   Tools/bench/loss.sh [путь к Glyph.app] [сколько запусков]
# Запускать из терминала, у которого есть доступ («Обход защиты системы и приложений», до macOS 27.3 — «Универсальный доступ»). Установленный «Glyph» перед этим закройте.
# Во время проверки ничего не печатайте. Нажатия начинаются, как только «Glyph» включит перехват: под нагрузкой это 4–20 с и дольше, предел 90 с.
# Норма: правки есть, «в начале нет 0», «в конце нет 0», «отключений 0», худшее — до десятка мс. Хоть один запуск не прошёл (худшее не судится) — код 1.
set -eu
if [ -d /Library/Developer/CommandLineTools ]; then export DEVELOPER_DIR=/Library/Developer/CommandLineTools; fi
D="$(cd "$(dirname "$0")" && pwd)"; APP="${1:-$D/../../.build/Glyph.app}"; N="${2:-3}"
if pgrep -x Tumbler >/dev/null; then echo "Сначала закройте Glyph"; exit 1; fi
T="$(mktemp -d)"
# Закрывает только своё: прямых потомков скрипта и копии load из своей временной папки.
cleanup() { local s=$?; set +e; for p in $(jobs -pr); do kill "$p"; done; pkill -f "$T/load"; rm -rf "${T:?}"; exit "$s"; }
trap cleanup EXIT; trap 'exit 130' INT; trap 'exit 143' TERM HUP
swiftc -O "$D/loss.swift" -o "$T/loss" 2>/dev/null; cc -O2 "$D/load.c" -o "$T/load"
# Срок нагрузки с запасом: закрывает её cleanup, а срок — на случай, если скрипт убили.
"$T/load" $(( $(sysctl -n hw.ncpu) * 2 )) 200 $(( N * 600 )) & bad=0
for _ in $(seq "$N"); do
  sleep 5   # loss ждёт 5 с тишины; пусть они пройдут до запуска, а не съедят первые секунды работы «Glyph»
  "$APP/Contents/MacOS/Tumbler" >/dev/null 2>&1 & P=$!
  "$T/loss" "$P" & wait $! || bad=1   # через wait, чтобы прерывание срабатывало сразу
  kill "$P" && { wait "$P" || [ $? -eq 143 ]; } || bad=1   # 143 — закрыт нашим сигналом; закрылся сам — тоже неудача
done
exit "$bad"
