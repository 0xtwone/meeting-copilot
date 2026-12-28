// 浮在其他窗口上面的字幕窗口。读取 copilot.py 写的事件文件，逐条显示。
// 用法：captions 事件文件
import AppKit

struct Row { var time: String; var text: String; var other: String; var tip: Bool; var wait: Bool; var me: Bool }

final class App: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let path = CommandLine.arguments[1]
    var panel: NSPanel!, view: NSTextView!, scroll: NSScrollView!
    var rows: [Int: Row] = [:], order: [Int] = []
    var live = ["", ""], status = "正在启动…"
    var pin: NSTextField!, pinned = Date.distantPast    // 最新一条发言建议，固定在顶部两分钟
    var offset: UInt64 = 0, rest = Data(), size: CGFloat = 17

    func applicationDidFinishLaunching(_ n: Notification) {
        let s = NSScreen.main!.visibleFrame
        let w = min(760, s.width * 0.6), h: CGFloat = 300
        panel = NSPanel(contentRect: NSRect(x: s.midX - w / 2, y: s.minY + 24, width: w, height: h),
                        styleMask: [.titled, .closable, .resizable, .nonactivatingPanel, .utilityWindow],
                        backing: .buffered, defer: false)
        panel.title = "会议字幕"
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.backgroundColor = NSColor(white: 0.09, alpha: 0.94)
        panel.isOpaque = false
        panel.minSize = NSSize(width: 360, height: 140)
        panel.delegate = self
        panel.setFrameAutosaveName("captions")

        scroll = NSScrollView(frame: panel.contentView!.bounds)
        scroll.autoresizingMask = [.width, .height]
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        view = NSTextView(frame: scroll.bounds)
        view.isEditable = false
        view.drawsBackground = false
        view.textContainerInset = NSSize(width: 14, height: 10)
        view.autoresizingMask = [.width]
        view.isVerticallyResizable = true
        view.textContainer?.widthTracksTextView = true
        scroll.documentView = view
        panel.contentView!.addSubview(scroll)

        pin = NSTextField(wrappingLabelWithString: "")
        pin.textColor = .systemYellow
        pin.isSelectable = false
        pin.isHidden = true
        panel.contentView!.addSubview(pin)

        for (x, title, act) in [(CGFloat(60), "A−", #selector(smaller)), (28, "A+", #selector(bigger))] {
            let b = NSButton(title: title, target: self, action: act)
            b.isBordered = false
            b.font = .systemFont(ofSize: 11)
            b.contentTintColor = .secondaryLabelColor
            b.frame = NSRect(x: panel.contentView!.bounds.width - x - 18, y: panel.contentView!.bounds.height - 22, width: 30, height: 18)
            b.autoresizingMask = [.minXMargin, .minYMargin]
            panel.contentView!.addSubview(b)
        }
        layout()
        draw()
        panel.orderFrontRegardless()
        Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in self?.poll(); self?.layout() }
    }

    func layout() {
        let b = panel.contentView!.bounds
        let on = Date().timeIntervalSince(pinned) < 120
        if pin.isHidden == on { pin.isHidden = !on; draw() }
        pin.font = .systemFont(ofSize: size, weight: .semibold)
        let w = b.width - 100
        let h = on ? min(pin.sizeThatFits(NSSize(width: w, height: 1000)).height, b.height * 0.5) + 16 : 0
        pin.frame = NSRect(x: 16, y: b.height - h + 6, width: w, height: max(h - 12, 0))
        let f = NSRect(x: 0, y: 0, width: b.width, height: b.height - max(h, 24))
        if scroll.frame != f { scroll.frame = f; view.scrollToEndOfDocument(nil) }
    }

    func windowDidResize(_ n: Notification) { layout() }
    func windowWillClose(_ n: Notification) { NSApp.terminate(nil) }
    @objc func bigger() { size = min(size + 2, 32); draw() }
    @objc func smaller() { size = max(size - 2, 11); draw() }

    func poll() {
        guard let f = FileHandle(forReadingAtPath: path) else { return }
        defer { try? f.close() }
        try? f.seek(toOffset: offset)
        guard let d = try? f.readToEnd(), !d.isEmpty else { return }
        offset += UInt64(d.count)
        rest.append(d)
        while let i = rest.firstIndex(of: 10) {
            let line = rest[rest.startIndex..<i]
            if let e = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any] { apply(e) }
            rest = Data(rest[(i + 1)...])
        }
        draw()
    }

    func apply(_ e: [String: Any]) {
        let text = e["text"] as? String ?? "", id = e["id"] as? Int ?? 0
        switch e["t"] as? String {
        case "status": status = text
        case "live": live[e["me"] as? Bool == true ? 1 : 0] = text
        case "line", "tip":
            if rows[id] == nil { order.append(id) }
            if e["t"] as? String == "tip" { pin.stringValue = "🎤 " + text; pinned = Date(); pin.isHidden = false }
            rows[id] = Row(time: e["time"] as? String ?? "", text: text, other: "", tip: e["t"] as? String == "tip",
                           wait: e["wait"] as? Bool ?? false, me: e["me"] as? Bool ?? false)
            if e["t"] as? String == "line" { live[e["me"] as? Bool == true ? 1 : 0] = "" }
        case "trans": rows[id]?.other = text
        default: break
        }
    }

    func draw() {
        let atEnd = view.visibleRect.maxY >= view.bounds.maxY - 40
        let out = NSMutableAttributedString()
        func add(_ s: String, _ size: CGFloat, _ color: NSColor, _ weight: NSFont.Weight = .regular, gap: CGFloat = 2) {
            let p = NSMutableParagraphStyle()
            p.paragraphSpacing = gap
            p.lineSpacing = 2
            out.append(NSAttributedString(string: s + "\n", attributes: [
                .font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color, .paragraphStyle: p]))
        }
        let top = pin.isHidden ? nil : order.last { rows[$0]?.tip == true }     // 正固定在顶部的建议，下面不重复显示
        for id in order.suffix(200) where id != top {
            guard let r = rows[id] else { continue }
            if r.tip {
                add("🎤 " + r.text, size, .systemYellow, .semibold, gap: 12)
            } else {
                add(r.me ? "我：" + r.text : r.text, size - 3, r.me ? .systemTeal : .secondaryLabelColor)
                if !r.other.isEmpty || r.wait { add(r.other.isEmpty ? "…" : r.other, size, .labelColor, .medium, gap: 12) }
            }
        }
        if !live[0].isEmpty { add(live[0], size - 3, .tertiaryLabelColor, gap: 8) }
        if !live[1].isEmpty { add("我：" + live[1], size - 3, .systemTeal.withAlphaComponent(0.6), gap: 8) }
        if !status.isEmpty { add(status, 11, .systemOrange) }
        view.textStorage?.setAttributedString(out)
        // 用户往上翻看时，不把画面拉回底部
        if atEnd { view.layoutManager?.ensureLayout(for: view.textContainer!); view.scrollToEndOfDocument(nil) }
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = App()
app.delegate = delegate
app.run()
