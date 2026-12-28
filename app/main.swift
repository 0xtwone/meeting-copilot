// 会议助手：菜单栏小程序。⌃⌥M 或 mm 开始会议，再来一次就结束，写纪要，传飞书。
import AppKit
import Carbon.HIToolbox
import ServiceManagement
import UniformTypeIdentifiers

let root = Bundle.main.object(forInfoDictionaryKey: "CopilotRoot") as! String
let python = root + "/.venv/bin/python"

final class App: NSObject, NSApplicationDelegate, NSMenuDelegate {
    enum Phase { case idle, starting, live, finishing }
    var phase = Phase.idle { didSet { icon() } }
    var item: NSStatusItem!, hot: EventHotKeyRef?, link = "", hotOK = false

    func applicationDidFinishLaunching(_ n: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu(); menu.delegate = self; item.menu = menu
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            DispatchQueue.main.async { app.toggle() }; return noErr
        }, 1, &type, nil, nil)
        hotOK = RegisterEventHotKey(UInt32(kVK_ANSI_M), UInt32(controlKey | optionKey), EventHotKeyID(signature: 0x4D454554, id: 1),
                                    GetApplicationEventTarget(), 0, &hot) == noErr
        if !hotOK { alert("快捷键 ⌃⌥M 被别的程序占用了", "可以先从菜单栏图标开始会议。") }
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(toggle), name: .init("local.meeting-copilot.toggle"),
                                                            object: nil, suspensionBehavior: .deliverImmediately)
        icon()
        if CommandLine.arguments.contains("--start") && !running() { start() }
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.sync() }
    }

    /// 会议也可能由 Claude 里的 /meeting 启动，或到了时间上限自己停，所以以实际进程为准。
    func sync() {
        let on = running()
        if phase == .idle && on { phase = .live }
        if phase == .starting && on { phase = .live }
        if phase == .live && !on { finish() }
    }

    func running() -> Bool {
        guard let s = try? String(contentsOfFile: root + "/state/run.pid", encoding: .utf8), let pid = Int32(s) else { return false }
        return kill(pid, 0) == 0
    }

    func icon() {
        let (name, title): (String, String) = switch phase {
        case .idle: ("waveform", "")
        case .starting: ("waveform", " 启动中")
        case .live: ("record.circle.fill", " 会议中")
        case .finishing: ("pencil.line", " 写纪要")
        }
        let duck = Bundle.main.image(forResource: "duck")
        duck?.size = NSSize(width: 18, height: 18)
        item.button?.image = phase == .idle || phase == .starting ? duck : NSImage(systemSymbolName: name, accessibilityDescription: "会议助手")
        item.button?.contentTintColor = phase == .live ? .systemRed : nil
        item.button?.title = title
    }

    func menuNeedsUpdate(_ m: NSMenu) {
        m.removeAllItems()
        func add(_ t: String, _ a: Selector?, on: Bool = true, key: String = "") {
            let i = NSMenuItem(title: t, action: on ? a : nil, keyEquivalent: key)
            i.target = self
            if !key.isEmpty { i.keyEquivalentModifierMask = [.control, .option] }
            m.addItem(i)
        }
        switch phase {
        case .idle: add("开始会议", #selector(toggle), key: hotOK ? "m" : "")
        case .starting: add("正在启动…", nil, on: false)
        case .live: add("结束会议", #selector(toggle), key: hotOK ? "m" : "")
        case .finishing: add("正在写纪要…", nil, on: false)
        }
        if phase == .live { add("重新打开字幕窗口", #selector(window)) }
        let f = (try? String(contentsOfFile: root + "/state/material", encoding: .utf8)).map { ($0 as NSString).lastPathComponent }
        add(f.map { "会议资料：\($0)" } ?? "选择会议资料…", #selector(material))
        m.addItem(.separator())
        if !link.isEmpty { add("打开刚上传的飞书文档", #selector(openLink)) }
        add("会议记录文件夹", #selector(folder))
        add("修改我的资料", #selector(me))
        add("修改设置", #selector(settings))
        m.addItem(.separator())
        add("登录电脑时自动启动", #selector(login))
        m.items.last?.state = SMAppService.mainApp.status == .enabled ? .on : .off
        add("退出", #selector(quit))
    }

    @objc func toggle() {
        switch phase {
        case .idle: start()
        case .live: stop()
        default: NSSound.beep()
        }
    }

    func start() {
        guard allowed() else { askPermission(); return }
        phase = .starting
        launch(["copilot.py", "run", "--name", "会议"]) { code, out in
            if code != 0 && self.phase == .starting { self.phase = .idle; self.alert("会议没有启动", String(out.suffix(400))) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.launch(["coach.py", "live"]) { _, _ in } }
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { if self.phase == .starting { self.phase = .idle } }
    }

    /// 每次用新进程查，因为系统会让已经在运行的程序一直记着旧结果。只查，不弹窗。
    func allowed() -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: root + "/capture"); p.arguments = ["--check"]
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return false }
        p.waitUntilExit()
        return p.terminationStatus == 0
    }

    /// 没有权限就不开始，只提示一次。
    func askPermission() {
        let a = NSAlert()
        a.messageText = "还差一个权限，才能听到对方的声音"
        a.informativeText = "在「录屏与系统录音」里打开「会议助手」。如果系统提示「退出并重新打开」，就选它。然后再开始一次会议。\n\n如果开关已经开着却还看到这个提示，先关掉再打开。"
        a.addButton(withTitle: "打开系统设置"); a.addButton(withTitle: "取消")
        a.window.level = .floating
        NSApp.activate(ignoringOtherApps: true)
        guard a.runModal() == .alertFirstButtonReturn else { return }
        CGRequestScreenCaptureAccess()                 // 让「会议助手」出现在设置的列表里
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
    }

    func stop() {
        phase = .finishing
        launch(["copilot.py", "stop"]) { code, out in
            if code != 0 { self.phase = .live; self.alert("还没停下来", out); return }
            self.write()
        }
    }

    func finish() { phase = .finishing; write() }

    func write() {
        if let s = try? String(contentsOfFile: root + "/state/window.pid", encoding: .utf8), let pid = Int32(s),
           let w = NSRunningApplication(processIdentifier: pid), w.executableURL?.path == root + "/captions" { w.terminate() }
        launch(["coach.py", "notes"]) { _, out in
            try? FileManager.default.removeItem(atPath: root + "/state/material")
            self.phase = .idle
            let line = out.split(separator: "\n").last { $0.hasPrefix("{") } ?? ""
            guard let d = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: String] else {
                self.alert("纪要没有写成", "文字稿已经存好，在会议记录文件夹里。\n" + out.suffix(300)); return
            }
            self.deliver(d)
        }
    }

    /// 按设置自动上传。没写成纪要、没连过飞书，或完整记录里有不宜外传的内容时，改成先问。
    func deliver(_ d: [String: String]) {
        let mode = d["upload"] ?? "ask", secret = d["private"] ?? ""
        guard d["error"] == "", mode == "notes" || (mode == "full" && secret.isEmpty) else {
            if mode == "off" && d["error"] == "" { folder() } else { ask(d) }
            return
        }
        let args = ["copilot.py", "upload", d["transcript"]!, "--title", d["title"]!] + (mode == "notes" ? ["--notes-only"] : [])
        launch(args) { code, out in
            if code == 3 { self.ask(d); return }
            self.uploaded(code, out)
            if code == 0 && !secret.isEmpty { self.alert("纪要已传到飞书", "这些内容不宜外传，没有写进纪要：\n\(secret)") }
        }
    }

    func uploaded(_ code: Int32, _ out: String) {
        guard code == 0, let u = out.split(separator: "\n").first(where: { $0.hasPrefix("https://") }) else {
            alert("没有传到飞书", "会议记录还在电脑里。\n" + out.suffix(500)); return
        }
        link = String(u); openLink()
    }

    func ask(_ d: [String: String]) {
        let err = d["error"] ?? "", file = d["transcript"] ?? "", secret = d["private"] ?? ""
        if err == "empty" { alert("这场会议没有录到内容", "如果刚才有人说话，请检查系统设置里「录屏与系统录音」和「麦克风」的权限。"); return }
        let a = NSAlert()
        if err.isEmpty {
            a.messageText = "纪要写好了，要传到飞书吗？"
            a.informativeText = secret.isEmpty ? "文档只建在你自己的文档库。"
                : "完整记录里有这些不宜外传的内容，纪要里没有写：\n\(secret)"
            a.addButton(withTitle: "只传纪要")
            a.addButton(withTitle: "纪要和完整记录")
            let scroll = NSTextView.scrollableTextView()
            scroll.frame = NSRect(x: 0, y: 0, width: 460, height: 260)
            let v = scroll.documentView as! NSTextView
            v.string = (d["title"] ?? "") + "\n\n" + (d["notes"] ?? "")
            v.font = .systemFont(ofSize: 13); v.isEditable = false; v.textContainerInset = NSSize(width: 8, height: 8)
            a.accessoryView = scroll
        } else {
            a.messageText = "纪要没有写成：\(err)"
            a.informativeText = "文字稿已经存好。要把完整记录传到飞书吗？传之前没有检查过里面有没有不宜外传的内容。"
            a.addButton(withTitle: "上传完整记录")
        }
        a.addButton(withTitle: "不上传").keyEquivalent = "\u{1b}"
        a.window.level = .floating
        NSApp.activate(ignoringOtherApps: true)
        let r = a.runModal()
        var args = ["copilot.py", "upload", file]
        if err.isEmpty {
            if r == .alertThirdButtonReturn { return }
            args += ["--title", d["title"] ?? "会议"] + (r == .alertFirstButtonReturn ? ["--notes-only"] : [])
        } else if r != .alertFirstButtonReturn { return }
        upload(args, retry: true)
    }

    func upload(_ args: [String], retry: Bool) {
        launch(args) { code, out in
            if code == 3 && retry {                    // 登录过期：打开浏览器授权，完成后接着传
                self.launch(["copilot.py", "feishu-login"]) { c, o in
                    if c == 0 { self.upload(args, retry: false) } else { self.alert("飞书没有登录成功", o) }
                }
                return
            }
            self.uploaded(code, out)
        }
    }

    /// 在后台运行 Python 程序，结束后回到主线程。
    func launch(_ args: [String], done: @escaping (Int32, String) -> Void) {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: python)
        p.arguments = args
        p.currentDirectoryURL = URL(fileURLWithPath: root)
        var env = ProcessInfo.processInfo.environment
        env["COPILOT_APP"] = "会议助手"
        env["PATH"] = "/usr/local/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        env["PYTHONIOENCODING"] = "utf-8"; env["PYTHONUTF8"] = "1"
        p.environment = env
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = pipe; p.standardError = pipe
        do { try p.run() } catch { done(-1, "\(error.localizedDescription)"); return }
        DispatchQueue.global().async {
            let d = pipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            DispatchQueue.main.async { done(p.terminationStatus, String(decoding: d, as: UTF8.self)) }
        }
    }

    func alert(_ t: String, _ s: String) {
        let a = NSAlert(); a.messageText = t; a.informativeText = s; a.window.level = .floating
        NSApp.activate(ignoringOtherApps: true); a.runModal()
    }

    @objc func window() { launch(["copilot.py", "window"]) { _, _ in } }
    @objc func openLink() { if let u = URL(string: link) { NSWorkspace.shared.open(u) } }
    @objc func folder() { NSWorkspace.shared.open(URL(fileURLWithPath: root + "/transcripts")) }
    @objc func me() { NSWorkspace.shared.open([URL(fileURLWithPath: root + "/about-me.md")], withApplicationAt: URL(fileURLWithPath: "/System/Applications/TextEdit.app"), configuration: NSWorkspace.OpenConfiguration()) }
    @objc func settings() { NSWorkspace.shared.open([URL(fileURLWithPath: root + "/config.json")], withApplicationAt: URL(fileURLWithPath: "/System/Applications/TextEdit.app"), configuration: NSWorkspace.OpenConfiguration()) }
    @objc func material() {
        let o = NSOpenPanel()
        o.message = "选一份这场会议的准备资料（Markdown 或纯文本），建议会更有针对性"
        o.allowedContentTypes = [.plainText, UTType(filenameExtension: "md")!]
        NSApp.activate(ignoringOtherApps: true)
        if o.runModal() == .OK, let u = o.url { try? u.path.write(toFile: root + "/state/material", atomically: true, encoding: .utf8) }
    }
    @objc func login() {
        do { SMAppService.mainApp.status == .enabled ? try SMAppService.mainApp.unregister() : try SMAppService.mainApp.register() }
        catch { alert("没有改成", error.localizedDescription) }
    }
    @objc func quit() {
        if running() { alert("会议还在进行", "请先结束会议，再退出。"); return }
        NSApp.terminate(nil)
    }
}

let app = App()
NSApplication.shared.setActivationPolicy(.accessory)
NSApplication.shared.delegate = app
NSApplication.shared.run()
