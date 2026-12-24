#!/bin/bash
# Не теряются ли нажатия под нагрузкой. Каждый раз запускает «Glyph» заново: важны именно первые исправления.
#   Tools/bench/loss.sh [путь к Glyph.app] [сколько запусков]
# Запускать из терминала, у которого есть доступ («Обход защиты системы и приложений», до macOS 27.3 — «Универсальный доступ»). Установленный «Glyph» перед этим закройте.
# Во время проверки ничего не печатайте. Норма: «в конце нет 0», худшее — до десятка мс.
set -eu
if [ -d /Library/Developer/CommandLineTools ]; then export DEVELOPER_DIR=/Library/Developer/CommandLineTools; fi
D="$(cd "$(dirname "$0")" && pwd)"; APP="${1:-$D/../../.build/Glyph.app}"; N="${2:-3}"; T="$(mktemp -d)"
if pgrep -x Tumbler >/dev/null; then echo "Сначала закройте Glyph"; exit 1; fi
swiftc -O "$D/loss.swift" -o "$T/loss" 2>/dev/null; cc -O2 "$D/load.c" -o "$T/load"
"$T/load" $(( $(sysctl -n hw.ncpu) * 2 )) 200 $(( N * 13 + 5 )) & sleep 3
for _ in $(seq "$N"); do "$APP/Contents/MacOS/Tumbler" >/dev/null 2>&1 & P=$!; sleep 2.5; "$T/loss" || true; kill $P; sleep 0.5; done
pkill -f "$T/load" || true; rm -rf "$T"
