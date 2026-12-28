# 会议助手 Meeting Copilot

[English](README.en.md)

开线上会议时，按一下快捷键，或在 Spotlight、Raycast 里输入 `mm` 回车：

- **实时字幕和翻译。** 双方说的话边说边显示在浮动窗口里，对方说的英文会翻成中文。中文和你自己说的话不翻译，省下时间给更需要的部分。
- **发言建议。** 轮到你说话、或有问题值得问时，窗口顶部会出现一句可以直接念的话，附中文意思。不需要你说话时，它不打扰。
- **会后纪要。** 再按一次快捷键，它会写好纪要，自动传到你的飞书文档。

Google Meet、Zoom、腾讯会议都能用，因为它录的是电脑播放的声音，不需要机器人进会议。

> 这是早期版本，欢迎试用和提 issue。

## 需要什么

- Apple 芯片的 Mac，macOS 14 或更新
- 约 10 GB 硬盘空间。默认模型推荐 24 GB 内存，内存小可以换小模型，见下面的「选模型」
- [uv](https://docs.astral.sh/uv/)、Node.js、Xcode 命令行工具
- 可选：[Claude Code](https://claude.com/claude-code) 账号，用来给建议和写纪要。没有也能用字幕、翻译和文字稿
- 可选：飞书账号

## 安装

```bash
xcode-select --install        # 装过就跳过
brew install uv node          # 装过就跳过
git clone https://github.com/0xtwone/meeting-copilot.git
cd meeting-copilot
./setup.sh
```

`setup.sh` 会下载约 6 GB 的模型，最后在 `~/Applications` 里生成「会议助手」和快捷入口「mm」。

**第一次使用：**

1. 打开「会议助手」，菜单栏会出现一只小鸭子。
2. 登录 Claude：在终端运行 `claude auth login`。
3. 按 `Control + Option + M`。它会带你打开「录屏与系统录音」权限，允许后按系统提示重新打开小程序，再开始一次。「麦克风」权限也要允许。
4. 第一次结束会议时，它会问要不要传飞书。选上传，浏览器会打开飞书的授权页，确认两次就连好了。以后自动上传。

## 使用

| 想做什么 | 怎么做 |
|---|---|
| 开始或结束会议 | 在 Spotlight 或 Raycast 里输入 `mm` 回车，小程序没开也能用。或按 `Control + Option + M`，或点菜单栏图标 |
| 让建议更有针对性 | 菜单里「选择会议资料」，选一份准备稿（Markdown 或纯文本） |
| 介绍你自己 | 菜单里「修改我的资料」，写上你的工作、不能当场答应的事 |
| 字幕窗口关掉了 | 菜单里「重新打开字幕窗口」 |
| 开机就能用快捷键 | 菜单里勾选「登录电脑时自动启动」 |

文字稿和纪要都存在 `transcripts/`。

## 选模型

```bash
.venv/bin/python copilot.py models                       # 看列表和现在用的
.venv/bin/python copilot.py models whisper turbo-q4      # 下载并换成这个
```

**语音识别**（[Whisper](https://github.com/openai/whisper) 的 MLX 版）

| 简称 | 大小 | 适合 |
|---|---|---|
| `turbo`（默认） | 1.6 GB | 大多数人，又快又准 |
| `turbo-q4` | 0.5 GB | 内存 8 到 16 GB |
| `large-v3` | 3.1 GB | 口音重、中英混说时可以试，比较慢 |
| `small` | 0.5 GB | 只想最省资源，准确度明显低一些 |

**翻译**（腾讯混元 Hy-MT 的 MLX 版）

| 简称 | 大小 | 适合 |
|---|---|---|
| `hy-mt3-7b`（默认） | 4.4 GB | 24 GB 以上内存 |
| `hy-mt3-1.8b` | 1.1 GB | 8 到 16 GB 内存 |
| `none` | 0 | 不需要翻译 |

**建议：**

- 24 GB 以上内存：用默认的就好。M4 Pro 上用合成语音测试，开口不到 1 秒出字，对方说完一句约 1 秒译完。
- 16 GB：`turbo` 加 `hy-mt3-1.8b`。
- 8 GB：`turbo-q4` 加 `hy-mt3-1.8b`，还卡就把翻译设成 `none`。

我自己只测过两个默认模型，其他几个是按大小推荐的，用过的话欢迎告诉我效果。
也可以填 Hugging Face 上的完整模型名：语音识别要 mlx-whisper 格式，翻译要 MLX 格式的 Hy-MT。模型有各自的许可证，使用前请看模型页面。

## 设置

菜单里「修改设置」，或直接改 `config.json`：

| 名称 | 说明 |
|---|---|
| `names` | 你的名字和常见的误听，用逗号分开。有人叫到你时，会马上判断要不要给建议 |
| `whisper`、`translate` | 用哪个模型 |
| `auto_upload` | `notes` 自动传纪要（默认）；`full` 连完整记录一起传；`ask` 每次问；`off` 不传 |
| `live_model`、`notes_model` | 给建议和写纪要用的 Claude 模型 |

## 数据去了哪里

| 内容 | 去向 |
|---|---|
| 声音 | 只在你的电脑里处理，不上传，也不保存录音 |
| 转写和翻译 | 在本机完成 |
| 会议的文字 | 用建议和纪要时发给 Claude，会占用你的 Claude 用量 |
| 纪要 | 传到你自己的飞书文档库，要不要分享由你决定 |

- **先征得同意。** 很多地方规定，录音或转写前要告诉对方。每次开始时，窗口里会给你一句可以直接念的开场白。
- 保密的事、对别人的私下评价和合同金额，会尽量不写进纪要，单独列给你看。这由 AI 判断，可能有遗漏，分享前请自己看一遍。
- **飞书权限偏大。** 飞书给新应用默认开了很多权限，不只是文档。建议到[飞书开放平台](https://open.feishu.cn/app)打开这个应用的「权限管理」，用批量移除，只留下面五项，再运行 `.venv/bin/python copilot.py feishu-login` 重新授权：
  `docx:document:create`、`docx:document:write_only`、`docx:document:readonly`、`docs:document.media:upload`、`offline_access`

## 目前的限制

- 只能分出「我」和「对方」，对方有几个人时分不出是谁。
- 外放也能用：麦克风用了系统自带的回声消除，会去掉扬声器里对方的声音。戴耳机还是更准。
- 你在会议软件里静音，本机照样会录。
- 电脑里的其他声音也会被录进去。
- 共享整个屏幕时，对方可能看到字幕窗口。只共享某个窗口就不会。
- 只识别中文和英文，只把对方的英文翻成中文。界面只有中文。
- 飞书登录大约 7 天不用会过期，到时会再打开一次授权页。

## 代码

| 文件 | 作用 |
|---|---|
| `copilot.py` | 录音、断句、翻译、上传 |
| `hear.py` | 语音识别，只认中文和英文 |
| `coach.py` | 让 Claude 给建议、写纪要。提示词也在这里，可以改成你的场景 |
| `capture.swift`、`mic.swift` | 录电脑的声音和麦克风 |
| `captions.swift` | 字幕窗口 |
| `app/` | 菜单栏小程序。改完运行 `app/build.sh`，之后要重新给一次权限。图标由 `icon.py` 画出来 |

不用小程序，也可以在终端里运行：

```bash
.venv/bin/python copilot.py run --name "会议名"
.venv/bin/python copilot.py stop
```

## 用到的项目

[mlx-whisper](https://github.com/ml-explore/mlx-examples/tree/main/whisper) · [mlx-lm](https://github.com/ml-explore/mlx-lm) · [Hy-MT3-7B MLX 4-bit](https://huggingface.co/Xylolabs/Hy-MT3-7B-MLX-4bit) · [飞书 CLI](https://github.com/larksuite/cli) · [Claude Code](https://claude.com/claude-code)

代码使用 [MIT 许可证](LICENSE)。
