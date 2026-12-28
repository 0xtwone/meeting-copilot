#!/bin/bash
# 只需运行一次：编译、安装环境、下载模型、生成小程序。重复运行是安全的，不会改你的设置。
set -e
cd "$(dirname "$0")"
[ "$(uname -sm)" = "Darwin arm64" ] || { echo "只支持 Apple 芯片的 Mac"; exit 1; }
[ "$(sw_vers -productVersion | cut -d. -f1)" -ge 14 ] || { echo "需要 macOS 14 或更新的系统"; exit 1; }
command -v swiftc >/dev/null || { echo "先安装命令行工具：xcode-select --install"; exit 1; }
command -v uv >/dev/null || { echo "先安装 uv：brew install uv"; exit 1; }
command -v npm >/dev/null || { echo "先安装 Node.js：brew install node"; exit 1; }

mkdir -p state transcripts
[ -f config.json ] || cp config.example.json config.json
[ -f about-me.md ] || cp about-me.example.md about-me.md
for f in capture captions mic; do swiftc -O "$f.swift" -o "$f"; done
npm ci --prefix feishu --no-fund --no-audit
[ -d .venv ] || uv venv -q --python 3.12 .venv
uv pip install -q --python .venv/bin/python -r requirements.txt

# 下载 config.json 里选的模型，默认一共约 6 GB
pick() { .venv/bin/python -c "import copilot; print(copilot.config()['$1'])"; }
.venv/bin/python copilot.py models whisper "$(pick whisper)"
.venv/bin/python copilot.py models translate "$(pick translate)"

app/build.sh
echo "安装完成。打开「会议助手」，按 Control + Option + M 开始会议。"
