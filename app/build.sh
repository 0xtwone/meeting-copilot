#!/bin/bash
# 生成 ~/Applications/会议助手.app 和 mm.app。代码没变就跳过，因为重新生成后，系统会要求重新给录音权限。
set -e
cd "$(dirname "$0")"
ROOT="$(cd .. && pwd)"; A="${APP_DIR:-$HOME/Applications}/会议助手.app"
BIN="$A/Contents/MacOS/MeetingCopilot"
if [ -x "$BIN" ] && [ -z "$(find . -type f -newer "$BIN")" ] && grep -q "<string>$ROOT</string>" "$A/Contents/Info.plist"; then
  echo "小程序没有变化，跳过"; exit 0
fi
mkdir -p "$A/Contents/MacOS" "$A/Contents/Resources"
T="$(mktemp -d)"
../.venv/bin/python icon.py "$T"
for n in 16 32 128 256 512; do
  sips -z $n $n "$T/icon-1024.png" --out "$T/icon.iconset/icon_${n}x${n}.png" >/dev/null
  sips -z $((n * 2)) $((n * 2)) "$T/icon-1024.png" --out "$T/icon.iconset/icon_${n}x${n}@2x.png" >/dev/null
done
iconutil -c icns "$T/icon.iconset" -o "$T/icon.icns"
cp "$T/icon.icns" "$T/duck.png" "$A/Contents/Resources/"
swiftc -O main.swift -o "$A/Contents/MacOS/MeetingCopilot"
cat > "$A/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.meeting-copilot</string>
<key>CFBundleName</key><string>会议助手</string>
<key>CFBundleIconFile</key><string>icon</string>
<key>CFBundleExecutable</key><string>MeetingCopilot</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
<key>NSMicrophoneUsageDescription</key><string>把你在会议里说的话转成文字。只在本机处理，不保存录音。</string>
<key>CopilotRoot</key><string>$ROOT</string>
</dict></plist>
P
codesign --force -s - "$A"
# 旧版本留下的权限对新版本无效，但设置里的开关看着还是开的，所以清掉，下次重新给
tccutil reset ScreenCapture local.meeting-copilot >/dev/null 2>&1 || true

# mm：给 Spotlight 和 Raycast 用的快捷入口
B="$(dirname "$A")/mm.app"
mkdir -p "$B/Contents/MacOS" "$B/Contents/Resources"
cp "$T/icon.icns" "$B/Contents/Resources/"
swiftc -O mm.swift -o "$B/Contents/MacOS/mm"
cat > "$B/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.meeting-copilot.mm</string>
<key>CFBundleName</key><string>mm</string>
<key>CFBundleIconFile</key><string>icon</string>
<key>CFBundleExecutable</key><string>mm</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
</dict></plist>
P
codesign --force -s - "$B"
echo "已生成 $A 和 $B"
