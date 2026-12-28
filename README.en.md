# Meeting Copilot

[中文](README.md)

Press one shortcut when an online meeting starts, or type `mm` in Spotlight or Raycast:

- **Live captions and translation.** Speech appears in a floating window as people talk, and other people's English is translated to Chinese.
- **Speaking suggestions.** When it is your turn, or there is a question worth asking, a line you can read out loud appears at the top. Otherwise it stays quiet.
- **Meeting notes.** Press the shortcut again and it writes the notes and uploads them to your Feishu (Lark) docs.

It works with Google Meet, Zoom, Tencent Meeting and others, because it listens to your Mac's audio. No bot joins the call.

> This is an early version. The interface and the notes are in Chinese.

## Requirements

- Apple silicon Mac, macOS 14 or later, about 10 GB of disk space
- 24 GB of memory for the default models; smaller models are available
- [uv](https://docs.astral.sh/uv/), Node.js and the Xcode command line tools
- Optional: a [Claude Code](https://claude.com/claude-code) account for suggestions and notes. Captions, translation and transcripts work without it
- Optional: a Feishu account

## Install

```bash
xcode-select --install        # skip if installed
brew install uv node          # skip if installed
git clone https://github.com/0xtwone/meeting-copilot.git
cd meeting-copilot
./setup.sh
```

Then:

1. Open `~/Applications/会议助手.app`. A duck appears in the menu bar.
2. Run `claude auth login` in a terminal.
3. Press `Control + Option + M`. The app takes you to the Screen & System Audio Recording setting. Allow it, reopen the app when macOS asks, and start again. Allow Microphone too.
4. After your first meeting, choose to upload and approve Feishu in the browser. Later meetings upload automatically.

To start or stop a meeting, open `mm` from Spotlight or Raycast (it launches the app if needed), or press `Control + Option + M`.

## Choosing models

```bash
.venv/bin/python copilot.py models                       # list models
.venv/bin/python copilot.py models whisper turbo-q4      # download and switch
```

| Memory | Speech (`whisper`) | Translation (`translate`) |
|---|---|---|
| 24 GB or more | `turbo` (1.6 GB, default) | `hy-mt3-7b` (4.4 GB, default) |
| 16 GB | `turbo` | `hy-mt3-1.8b` (1.1 GB) |
| 8 GB | `turbo-q4` (0.5 GB) | `hy-mt3-1.8b` or `none` |

I have only tested the two defaults; the others are suggested by size. You can also pass a full Hugging Face model name: mlx-whisper format for speech, an MLX build of Hy-MT for translation. Each model has its own licence.

## Settings

Edit `config.json`. `auto_upload` can be `notes` (default), `full` (notes and transcript), `ask` or `off`. `names` lists your name and common mishearings, so a suggestion can come quickly when someone calls on you.

## Where your data goes

- **Audio** is processed on your Mac. It is never uploaded or saved.
- **Meeting text** is sent to Claude if you use suggestions and notes, and counts towards your Claude usage.
- **Notes** go to your own Feishu library.
- **Ask for consent.** Many places require you to tell people before you record or transcribe them.
- Confidential items are left out of the notes where possible and listed for you separately. An AI makes that call and can miss things, so read the notes before sharing.
- **Feishu grants a new app many permissions by default.** To narrow them, open the app on the [Feishu Open Platform](https://open.feishu.cn/app), batch remove everything except `docx:document:create`, `docx:document:write_only`, `docx:document:readonly`, `docs:document.media:upload` and `offline_access`, then run `.venv/bin/python copilot.py feishu-login`.

## Limits

- It can tell you apart from everyone else, but not the other speakers from each other.
- Muting yourself in the meeting app does not stop local recording of your microphone.
- It recognises Chinese and English only.
- Other sounds from your Mac are captured too.
- People may see the caption window if you share your whole screen.

Code is under the [MIT License](LICENSE).
