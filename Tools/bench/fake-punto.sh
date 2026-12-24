#!/bin/bash
# Безвредная заглушка с идентификатором Punto Switcher. Живёт 7 секунд, потом удаляется.
# «Glyph» должен убрать перехват (0), а после её закрытия вернуть (3).
set -eu
if [ -d /Library/Developer/CommandLineTools ]; then export DEVELOPER_DIR=/Library/Developer/CommandLineTools; fi
D="$(cd "$(dirname "$0")" && pwd)"; T="$(mktemp -d)"; F="$T/FakeRival.app"; mkdir -p "$F/Contents/MacOS"
PID="$(pgrep -x Tumbler | head -1)" || { echo "Glyph не запущен"; exit 1; }
cat > "$T/m.swift" <<'S'
import AppKit
let a = NSApplication.shared; a.setActivationPolicy(.accessory)
DispatchQueue.main.asyncAfter(deadline: .now() + 7) { exit(0) }; a.run()
S
cat > "$F/Contents/Info.plist" <<'S'
<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd"><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>ru.yandex.desktop.PuntoSwitcher</string><key>CFBundleExecutable</key><string>FakeRival</string><key>CFBundlePackageType</key><string>APPL</string><key>LSUIElement</key><true/></dict></plist>
S
swiftc "$T/m.swift" -o "$F/Contents/MacOS/FakeRival"; swiftc -O "$D/taps.swift" -o "$T/taps"; codesign -f -s - "$F" 2>/dev/null
echo "до:      $("$T/taps" "$PID" | tail -1)"; open -g "$F"; sleep 3
echo "открыт:  $("$T/taps" "$PID" | tail -1)"; sleep 7
echo "закрыт:  $("$T/taps" "$PID" | tail -1)"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$F" || true
rm -rf "$T"
