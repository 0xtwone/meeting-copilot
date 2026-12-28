#!/bin/bash
# 生成 ~/Applications/会议助手.app。重新生成后，系统会要求重新给录音权限。
set -e
cd "$(dirname "$0")"
ROOT="$(cd .. && pwd)"; A="${APP_DIR:-$HOME/Applications}/会议助手.app"
mkdir -p "$A/Contents/MacOS"
swiftc -O main.swift -o "$A/Contents/MacOS/MeetingCopilot"
cat > "$A/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.meeting-copilot</string>
<key>CFBundleName</key><string>会议助手</string>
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

# mm：给 Spotlight 和 Raycast 用的快捷入口
B="$(dirname "$A")/mm.app"
mkdir -p "$B/Contents/MacOS"
swiftc -O mm.swift -o "$B/Contents/MacOS/mm"
cat > "$B/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.meeting-copilot.mm</string>
<key>CFBundleName</key><string>mm</string>
<key>CFBundleExecutable</key><string>mm</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
</dict></plist>
P
codesign --force -s - "$B"
echo "已生成 $A 和 $B"
