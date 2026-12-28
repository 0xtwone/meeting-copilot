"""会议实时转写和翻译：run 开始，follow 跟读新内容，tip 在字幕窗口显示发言建议，window 重新打开字幕窗口，stop 停止，status 查看状态，upload 上传飞书，feishu-login 登录飞书，models 查看和更换模型。"""
import argparse, difflib, json, os, queue, re, shlex, signal, subprocess, sys, threading, time
from collections import deque
from pathlib import Path

ROOT = Path(__file__).resolve().parent
STATE = ROOT / "state"
LOG, PID, CURSOR, VOICE = STATE / "live.log", STATE / "run.pid", STATE / "cursor", STATE / "voice"
EVENTS, WINDOW = STATE / "events.jsonl", STATE / "window.pid"   # 字幕窗口读的内容
CONFIG = ROOT / "config.json"                                  # 自己的设置，不进仓库
DEFAULTS = {
    "names": "",                 # 你的名字和语音识别常见的误听，用逗号分开；听到就立刻看要不要给建议
    "whisper": "turbo",          # 语音识别模型：下面的简称，或 Hugging Face 上任何 mlx-whisper 格式的模型
    "translate": "hy-mt3-7b",    # 翻译模型：下面的简称、Hugging Face 上 MLX 格式的 Hy-MT 模型，或 none
    "auto_upload": "notes",      # 会后：notes 自动传纪要，full 纪要和完整记录，ask 每次问，off 不传
    "live_model": "claude-sonnet-5-6", "notes_model": "claude-opus-5-6",
}
# 简称: (模型, 固定的版本, 大小 GB, 说明)
WHISPER = {
    "turbo": ("mlx-community/whisper-large-v3-turbo", None, 1.6, "默认。又快又准，推荐 16 GB 以上内存"),
    "turbo-q4": ("mlx-community/whisper-large-v3-turbo-q4", None, 0.5, "turbo 的压缩版，内存小时用"),
    "large-v3": ("mlx-community/whisper-large-v3-mlx", None, 3.1, "更大更慢，口音重或中英混说时可以试"),
    "small": ("mlx-community/whisper-small-mlx", None, 0.5, "最省资源，准确度明显低一些"),
}
TRANSLATE = {
    "hy-mt3-7b": ("Xylolabs/Hy-MT3-7B-MLX-4bit", "22a212f1d82e567dde8b6c50d33d285ed90822f6", 4.4, "默认。运行时约占 5 GB 内存，推荐 24 GB 以上"),
    "hy-mt3-1.8b": ("Xylolabs/Hy-MT3-1.8B-MLX-4bit", None, 1.1, "小得多，8 到 16 GB 内存用"),
    "none": (None, None, 0, "不翻译，只显示原文"),
}
APP = os.environ.get("COPILOT_APP", "Claude")   # 需要系统权限的程序名，用在提示里
SR, CHUNK = 16000, 3200          # 每块 0.2 秒
LOUD = 0.004                     # 电脑声音高于这个音量算有人说话
MIC_LOUD = 0.006                 # 麦克风有环境噪声，门槛更高，还会随噪声调整
QUIET = 5                        # 对方停下这么多秒，就先把攒着的内容发出去，可能在等用户说话
# 听到这些说法，多半有人在提问，不等合并
ASK = (r"what do you think|what's your opinion|do you (?:guys )?know|(?:can|could|would) you|if you could"
       r"|你觉得|你怎么看|你认为|你认识|你能不能|你可以")


def config():
    try:
        return {**DEFAULTS, **json.loads(CONFIG.read_text())}
    except FileNotFoundError:
        return dict(DEFAULTS)
    except ValueError as e:
        sys.exit(f"config.json 格式不对：{e}")


def model(kind):
    """返回设置里选的模型和版本。"""
    v = config()[kind]
    return {"whisper": WHISPER, "translate": TRANSLATE}[kind].get(v, (v, None))[:2]


def running():
    """返回正在转写的进程号；会核对命令，避免误认被系统复用的进程号。"""
    try:
        pid = int(PID.read_text())
    except (FileNotFoundError, ValueError):
        return None
    cmd = subprocess.run(["ps", "-p", str(pid), "-o", "command="], capture_output=True, text=True).stdout
    return pid if "copilot.py run" in cmd else None


def show(t, **e):
    """写一条给字幕窗口的内容。"""
    with EVENTS.open("a") as f:
        f.write(json.dumps({"t": t, **e}, ensure_ascii=False) + "\n")


def emit(line):
    with LOG.open("a") as f:
        f.write(line + "\n")
    if line.startswith("STATUS") and "文字稿" not in line:
        show("status", text=line[7:])


class Translator:
    """本机翻译：英文等译成中文，中文译成英文。"""
    def __init__(self, background):
        from huggingface_hub import snapshot_download
        from mlx_lm import load, stream_generate
        from mlx_lm.sample_utils import make_sampler
        repo, rev = model("translate")
        path = snapshot_download(repo, revision=rev, ignore_patterns=["*.png", "*.csv"])
        self.model, self.tok = load(path)
        self.stream, self.sampler = stream_generate, make_sampler(temp=0)
        self.background, self.previous = background, []

    def __call__(self, text, chinese):
        target = "英语" if chinese else "简体中文"
        notes = [n for n in (self.background, "上文：" + " ".join(self.previous) if self.previous else "") if n]
        msg = f"请将以下文本翻译为{target}，只输出译文。\n\n【待翻译文本】\n{text}"
        if notes:
            msg = "【背景信息】\n" + "\n".join(notes) + "\n\n" + msg.replace("请将", "请结合背景信息将", 1)
        self.previous = (self.previous + [text])[-2:]
        ids = self.tok.apply_chat_template([{"role": "user", "content": msg}], add_generation_prompt=True)
        out = ""
        for part in self.stream(self.model, self.tok, ids, max_tokens=400, sampler=self.sampler):
            out += part.text
            yield out.strip()


def open_window():
    try:                                               # 关掉上一场留下的窗口
        old = int(WINDOW.read_text())
        cmd = subprocess.run(["ps", "-p", str(old), "-o", "command="], capture_output=True, text=True).stdout
        if str(ROOT / "captions") in cmd:
            os.kill(old, signal.SIGTERM)
    except (FileNotFoundError, ValueError, ProcessLookupError):
        pass
    w = subprocess.Popen([str(ROOT / "captions"), str(EVENTS)], start_new_session=True,
                         stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    WINDOW.write_text(str(w.pid))


def run(a):
    if running():
        sys.exit("已经有一场会议在转写，先运行 stop")
    STATE.mkdir(exist_ok=True)
    (ROOT / "transcripts").mkdir(exist_ok=True)
    LOG.write_text(""); EVENTS.write_text(""); CURSOR.write_text("0"); PID.write_text(str(os.getpid()))
    name = re.sub(r"[^\w-]+", "-", a.name).strip("-") or "会议"
    out = ROOT / "transcripts" / f"{time.strftime('%Y-%m-%d-%H%M%S')}-{name}.md"
    out.write_text(f"# {a.name}\n\n")
    emit(f"STATUS 文字稿 {out}")
    if not a.no_window:
        open_window()
    show("status", text="正在启动…")

    done, audio, children = threading.Event(), queue.Queue(), {}

    def quit_(*_):
        done.set()
        for c in list(children.values()):
            if c.poll() is None:
                c.terminate()
    signal.signal(signal.SIGTERM, quit_)
    signal.signal(signal.SIGINT, quit_)

    try:
        import numpy as np
        def capture(who, cmd):
            last = None
            what = "对方的声音" if who == "对方" else "你的麦克风"
            while not done.is_set():
                p = children[who] = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
                if done.is_set():
                    p.terminate()

                def errors(p=p):
                    nonlocal last
                    for raw in p.stderr:
                        s = raw.decode(errors="replace").strip()
                        if s == "CAPTURING":
                            m = f"STATUS 正在录{what}"
                        elif s == "DEVICE CHANGED":
                            continue
                        elif s == "NO PERMISSION" or "-3801" in s:
                            m = f"STATUS 缺少权限：系统设置 > 隐私与安全性 > 录屏与系统录音，打开「{APP}」"
                        elif s == "MIC DENIED":
                            m = f"STATUS 录不到你说的话：系统设置 > 隐私与安全性 > 麦克风，打开「{APP}」"
                        else:
                            m = f"STATUS 录{what}出错，正在重试：{s[:200]}"
                        if m != last:
                            emit(m); last = m
                t = threading.Thread(target=errors, daemon=True); t.start()
                while b := p.stdout.read(CHUNK * 4):
                    audio.put((who, np.frombuffer(b[:len(b) // 4 * 4], dtype=np.float32).copy()))
                p.wait(); t.join(1)
                audio.put((who, None))                 # 录音中断时，先转写手上的内容
                done.wait(3)

        sources = {"对方": shlex.split(os.environ.get("COPILOT_CAPTURE", "")) or [str(ROOT / "capture")]}
        if not a.no_mic:
            sources["我"] = shlex.split(os.environ.get("COPILOT_MIC", "")) or [str(ROOT / "mic")]
        for who, cmd in sources.items():               # 先录音，模型加载期间的声音排队等着
            threading.Thread(target=capture, args=(who, cmd), daemon=True).start()

        os.environ.setdefault("HF_HUB_OFFLINE", "1")   # 模型已在本机，会议中不联网
        from huggingface_hub.errors import LocalEntryNotFoundError
        speech = model("whisper")[0]
        try:
            from hear import Heard, Recognizer
            recognizer = Recognizer(speech, a.terms)
        except LocalEntryNotFoundError:
            emit(f"STATUS 语音识别模型还没下载：{speech}。运行 copilot.py models 查看怎么下载")
            return
        translate = None
        if not a.no_translate and model("translate")[0]:
            try:
                translate = Translator(a.background)
                for _x in translate("Hello.", False):  # 预热，第一句就不会慢
                    pass
                translate.previous = []
            except Exception as e:
                emit(f"STATUS 本机翻译没启动，只显示原文：{type(e).__name__}: {str(e)[:150]}")
        emit("STATUS 识别模型就绪" + ("，本机翻译就绪" if translate else ""))

        class Speaker:
            def __init__(self, who):
                self.who, self.levels = who, deque(maxlen=150)   # 最近 30 秒的音量
                self.peeked = 0.0
                self.clear()

            def clear(self):
                self.buf, self.flags, self.silent, self.language = [], [], 0, None
                self.last, self.last_voiced, self.before = None, 0, ""

            @property
            def voiced(self):
                return sum(self.flags)

            def hear(self, quick=False):
                """听手上的内容。边说边显示用快的；说完后没有新内容，而且上次很有把握，就不再听一遍。"""
                if not quick and self.last and self.last.sure and self.last_voiced == self.voiced:
                    return self.last
                h = recognizer(np.concatenate(self.buf), self.language, quick)
                if len(self.buf) >= 10:                # 听到 2 秒以上，语言就定下来
                    self.language = h.language
                self.before = self.last.text if self.last else ""
                self.last, self.last_voiced = h, self.voiced
                return h

            def cut(self, sec):
                n = min(int(sec / 0.2), len(self.buf))
                lang, self.buf, self.flags = self.language, self.buf[n:], self.flags[n:]
                self.last, self.last_voiced, self.before = None, 0, ""
                self.language = lang

            def loud(self, c):
                v = float(np.sqrt(np.mean(c ** 2)))
                if self.who == "对方":
                    return v > LOUD
                self.levels.append(v)
                return v > max(MIC_LOUD, 3 * float(np.percentile(self.levels, 10)))

        speakers = {who: Speaker(who) for who in sources}
        heard = deque(maxlen=10)                        # 对方最近说的话，用来去掉外放时的回声
        count, jobs = 0, deque()                       # jobs：等着翻译的句子

        def echo(text, more=""):
            """没戴耳机时，麦克风会录到对方的声音；和对方刚说的话大部分重合就不算「我」说的。"""
            words = re.findall(r"[a-z']+|[\u4e00-\u9fff]", text.lower())
            other = [w for t in [*heard, more] for w in re.findall(r"[a-z']+|[\u4e00-\u9fff]", t.lower())]
            if len(words) < 4 or not other:
                return False
            m = difflib.SequenceMatcher(None, words, other, autojunk=False)
            return sum(b.size for b in m.get_matching_blocks() if b.size >= 2) / len(words) > 0.7

        def flush(sp):
            h = sp.hear() if sp.voiced >= 3 else None
            sp.clear()
            if h and h.text:
                say(sp.who, h.text, h.language)
            else:
                show("live", text="", me=sp.who == "我")

        def say(who, text, language):
            nonlocal count
            me = who == "我"
            if me and "对方" in speakers:
                near = speakers["对方"]                 # 对方的话可能还没转完，也拿来比
                if echo(text) or (near.voiced >= 3 and echo(text, near.hear(quick=True).text)):
                    show("live", text="", me=True)
                    return
            if not me:
                heard.append(text)
            now = time.strftime("%H:%M:%S")
            count += 1
            emit(f"[{now}] {who}：{text}")
            wants = bool(translate) and not me and language == "en"      # 只翻译对方说的英文
            show("line", id=count, time=now, text=text, me=me, wait=wants)
            jobs.append([count, f"**[{now}] {who}**\n\n{text}\n\n", translate(text, False) if wants else iter(()), ""])

        def letters(t):
            return re.sub(r"\W", "", t.lower())

        def peek(sp):
            """话没说完，先显示听到的部分；前面已经说完整的句子直接定下来，马上翻译。"""
            h = sp.hear(quick=True)
            sec, me = len(sp.buf) * 0.2, sp.who == "我"
            done_n = 0
            for n in range(1, len(h.parts)):
                text = Heard(h.parts[:n], h.language).text
                # 在句子结尾断开；说了 10 秒还没说完，才在逗号处断开。不能断在半句，否则意思会翻反
                if (h.sure and h.parts[n - 1][1] < sec - 1 and len(text) > 12 and re.search(r"[.?!。？！,，;；]$" if sec >= 10 else r"[.?!。？！]$", text)
                        and letters(sp.before).startswith(letters(text))):     # 连续两次听到的一样，才算定下来
                    done_n = n
            if done_n:
                say(sp.who, Heard(h.parts[:done_n], h.language).text, h.language)
                sp.cut(h.parts[done_n - 1][1])
            show("live", text=Heard(h.parts[done_n:], h.language).text, me=me)

        def step():
            """翻译往前走一个词。翻译和识别轮流进行，翻译时字幕也不会停住。"""
            job = jobs[0]
            n, head, words, other = job
            try:
                job[3] = next(words)
                show("trans", id=n, text=job[3])
                return
            except StopIteration:
                pass
            except Exception as e:
                other = other or "（这句没翻出来）"
                show("trans", id=n, text=other)
                print(f"translate: {e!r}", file=sys.stderr)
            jobs.popleft()
            with out.open("a") as f:
                f.write(head + (f"{other}\n\n" if other else ""))

        end = time.time() + a.max_hours * 3600
        while not (done.is_set() and audio.empty()):
            if time.time() > end and not done.is_set():
                emit(f"STATUS 已到 {a.max_hours:g} 小时上限，自动停止"); quit_()
            try:
                who, c = audio.get(block=not jobs, timeout=0.5)
            except queue.Empty:
                if jobs:
                    step()
                continue
            sp = speakers[who]
            if c is None:
                flush(sp); continue
            loud = sp.loud(c)
            sp.silent = 0 if loud else sp.silent + 1
            if loud:
                VOICE.touch()
            if loud or sp.voiced:
                sp.buf.append(c); sp.flags.append(loud)
            v, sec = sp.voiced, len(sp.buf) * 0.2
            ended = sp.last and sp.last.sure and sp.last_voiced == v and re.search(r"[.?!。？！]$", sp.last.text)
            # 停顿约 1 秒就断句，句子听着已经完整时只等 0.6 秒；一直没有停顿时最长 20 秒
            if v and ((sp.silent >= 3 and ended) or sp.silent >= 5 or sec >= 20):
                flush(sp)
            elif v >= 3 and v != sp.last_voiced and audio.qsize() < 6 and time.time() - sp.peeked > (1.6 if jobs else 0.8):
                peek(sp)
                sp.peeked = time.time()
        for sp in speakers.values():
            flush(sp)
        while jobs:
            step()
    except Exception as e:
        emit(f"STATUS 转写程序出错：{type(e).__name__}: {e}")
        raise
    finally:
        quit_()
        emit("STATUS 已停止")
        PID.unlink(missing_ok=True)


def batches(names="", every=120):
    """把约两分钟的内容合并成一批；有人叫到用户、提问或停下来时立刻给出。会议结束后停止。
    只有取走的内容才算读过，所以中断后重开，不漏也不重复。"""
    names = [re.escape(n.strip()) for n in names.split(",") if n.strip()]
    urgent = re.compile("|".join([rf"(?<![A-Za-z]){n}(?![A-Za-z])" for n in names] + [ASK]), re.I)
    for _i in range(50):                               # 等 run 启动
        if running():
            break
        time.sleep(0.2)
    pos = int(CURSOR.read_text() or 0) if CURSOR.exists() else 0
    pending, since = [], 0
    while True:
        alive, now = running(), False
        with LOG.open("rb") as f:
            f.seek(pos)
            for raw in f:
                if not raw.endswith(b"\n"):
                    break
                line = raw.decode(errors="replace").rstrip("\n")
                since = since if pending else time.time()
                pending.append(line); pos += len(raw)
                now = now or line.startswith("STATUS") or ("] 对方：" in line and bool(urgent.search(line)))
        quiet = not VOICE.exists() or time.time() - VOICE.stat().st_mtime > QUIET
        if pending and (now or quiet or not alive or time.time() - since >= every):
            yield "\n".join(pending)
            CURSOR.write_text(str(pos)); pending = []
        if not alive:
            return
        time.sleep(0.3)


def follow(a):
    for b in batches(a.names, a.every):
        print(b, flush=True)


def tip(a):
    show("tip", id=int(time.time() * 1000), text=a.text)
    print("已显示" if running() else "已写入，但现在没有在转写")


def stop(_):
    pid = running()
    if not pid:
        print("没有正在进行的转写"); return
    os.kill(pid, signal.SIGTERM)
    for _i in range(150):
        if not running():
            print("已停止"); return
        time.sleep(0.2)
    sys.exit(f"进程 {pid} 30 秒内没有退出")


def upload(a):
    """把会议纪要和完整记录合成一篇飞书文档，建在用户自己的「我的文档库」。"""
    folder = ROOT / "transcripts"
    if a.file:
        src = Path(a.file).resolve()
    else:
        files = sorted(f for f in folder.glob("*.md") if not f.stem.endswith("-纪要"))
        if not files:
            sys.exit("还没有会议记录")
        src = files[-1]
    notes = src.with_name(src.stem + "-纪要.md")
    lines = src.read_text().splitlines()
    title = a.title or f"{src.stem[:10]} {lines[0].lstrip('# ').strip()}"
    parts = [notes.read_text().strip()] if notes.exists() else []
    if not a.notes_only:
        body = [l if re.match(r"\*\*\[[\d:]+\] (我|对方)\*\*$", l)
                else re.sub(r"^(\s*)([#+>-])", r"\1\\\2", re.sub(r"([\\`*_\[\]$~<])", r"\\\1", l)) for l in lines[1:]]
        body = [re.sub(r"^\*\*\[([\d:]+)\] ", r"**\1 ", l) for l in body]
        parts.append("## 完整记录\n\n自动转写和翻译，可能有听错的地方。\n\n" + "\n".join(body).strip())
    elif not parts:
        sys.exit(f"没有找到会议纪要：{notes}")
    tmp = STATE / "upload.md"
    tmp.write_text("\n\n".join(parts) + "\n")
    cmd = [str(ROOT / "feishu/node_modules/.bin/lark-cli"), "docs", "+create", "--as", "user", "--doc-format", "markdown",
           "--title", title, "--content", "@./upload.md", "--parent-position", "my_library"]
    try:
        p = subprocess.run(cmd + (["--dry-run"] if a.dry_run else []), cwd=STATE, capture_output=True, text=True, timeout=120)
    finally:
        tmp.unlink(missing_ok=True)
    if a.dry_run:
        print(p.stdout or p.stderr); return
    try:
        d = json.loads(p.stdout)
    except ValueError:
        d = {}
    url = (d.get("data") or {}).get("document", {}).get("url")
    if not d.get("ok") or not url:
        try:
            kind = json.loads(p.stderr or p.stdout)["error"]["type"]
        except (ValueError, KeyError, TypeError):
            kind = ""
        if kind in ("authentication", "config"):       # 没连接或登录过期；文档还没建，登录后可以再传
            print("飞书还没有连接，或登录过期了"); sys.exit(3)
        sys.exit("上传失败：" + (p.stderr or p.stdout).strip()[:1500])
    print(f"已上传：{title}\n{url}")
    for w in d["data"].get("warnings") or []:
        print("注意：", w)


def feishu_login(_):
    """打开浏览器让用户授权，等到授权完成。只申请建文档需要的权限。"""
    lark = str(ROOT / "feishu/node_modules/.bin/lark-cli")
    p = subprocess.run([lark, "auth", "status"], capture_output=True, text=True, timeout=60)
    if "not_configured" in p.stdout + p.stderr:        # 第一次用：先在用户的飞书里建一个自己的应用
        p = subprocess.Popen([lark, "config", "init", "--new", "--brand", "feishu", "--lang", "zh"],
                             text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        for line in p.stdout:
            if m := re.search(r"https://\S+", line):
                print(f"请在浏览器里确认创建应用：{m[0]}", flush=True)
                subprocess.run(["open", m[0]])
        if p.wait():
            sys.exit("飞书应用没有建成")
    cli = [lark, "auth", "login"]
    scope = "docx:document:create docs:document.media:upload docx:document:write_only docx:document:readonly"
    p = subprocess.run(cli + ["--scope", scope, "--no-wait", "--json"], capture_output=True, text=True, timeout=60)
    try:
        d = json.loads(p.stdout)
        d = d.get("data") or d
        url, code = d["verification_url"], d["device_code"]
    except (ValueError, KeyError):
        sys.exit("拿不到飞书授权链接：" + (p.stderr or p.stdout).strip()[:500])
    print(f"请在浏览器里授权：{url}", flush=True)
    subprocess.run(["open", url])
    p = subprocess.run(cli + ["--device-code", code], capture_output=True, text=True, timeout=660)
    if p.returncode:
        sys.exit("飞书授权没有完成：" + (p.stderr or p.stdout).strip()[:500])
    print("飞书已登录")


def models(a):
    """不带参数列出模型；带参数就下载并设为使用。"""
    chosen = config()
    if not a.kind:
        for kind, name, table in (("whisper", "语音识别", WHISPER), ("translate", "翻译", TRANSLATE)):
            print(f"\n{name}（{kind}），现在用的是 {chosen[kind]}")
            for k, (repo, _r, gb, note) in table.items():
                print(f"  {k:<12} {f'{gb} GB' if repo else '-':<8} {note}")
        print("\n更换：copilot.py models whisper turbo-q4\n也可以写 Hugging Face 上的模型名，比如 mlx-community/whisper-medium-mlx")
        return
    if not a.name:
        sys.exit("还要写模型名，不带参数运行可以看列表")
    table = {"whisper": WHISPER, "translate": TRANSLATE}[a.kind]
    if a.name not in table and "/" not in a.name:
        sys.exit(f"没有这个简称：{a.name}")
    repo, rev = table.get(a.name, (a.name, None))[:2]
    if repo:
        from huggingface_hub import snapshot_download
        print(f"正在下载 {repo}，已经有了就会跳过", flush=True)
        path = Path(snapshot_download(repo, revision=rev, ignore_patterns=["*.png", "*.csv"]))
        if a.kind == "whisper" and not any((path / f).exists() for f in ("weights.safetensors", "weights.npz")):
            sys.exit("这个模型不是 mlx-whisper 能用的格式，没有更换")
    mine = json.loads(CONFIG.read_text()) if CONFIG.exists() else {}
    CONFIG.write_text(json.dumps({**mine, a.kind: a.name}, ensure_ascii=False, indent=2) + "\n")
    print(f"已改用 {a.name}，下一场会议生效")


def status(_):
    print("正在转写" if running() else "没有在转写")
    if LOG.exists():
        print("\n".join([l for l in LOG.read_text().splitlines() if l.startswith("STATUS")][-3:]))


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    sub = p.add_subparsers(required=True)
    r = sub.add_parser("run"); r.set_defaults(f=run)
    r.add_argument("--name", default="会议")
    r.add_argument("--terms", default="", help="人名、机构名、术语，帮助识别")
    r.add_argument("--background", default="", help="一两句会议背景，帮助翻译和更正听错的名字")
    r.add_argument("--max-hours", type=float, default=3)
    r.add_argument("--no-window", action="store_true")
    r.add_argument("--no-mic", action="store_true", help="不录用户自己说的话")
    r.add_argument("--no-translate", action="store_true")
    u = sub.add_parser("upload"); u.set_defaults(f=upload)
    u.add_argument("file", nargs="?", help="会议记录，默认最近一场")
    u.add_argument("--title")
    u.add_argument("--notes-only", action="store_true", help="只传纪要，不传完整记录")
    u.add_argument("--dry-run", action="store_true")
    m = sub.add_parser("models"); m.set_defaults(f=models)
    m.add_argument("kind", nargs="?", choices=["whisper", "translate"])
    m.add_argument("name", nargs="?")
    t = sub.add_parser("tip"); t.set_defaults(f=tip); t.add_argument("text")
    w = sub.add_parser("follow"); w.set_defaults(f=follow)
    w.add_argument("--names", default="", help="用户的名字和常见误听，用逗号分开；听到就立刻输出")
    w.add_argument("--every", type=float, default=120, help="平时每隔多少秒合并输出一次")
    for n, f in (("stop", stop), ("status", status), ("feishu-login", feishu_login), ("window", lambda _: open_window())):
        sub.add_parser(n).set_defaults(f=f)
    a = p.parse_args(); a.f(a)
