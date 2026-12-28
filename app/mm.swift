// mm：在 Spotlight 或 Raycast 里输入 mm 回车，开始会议；会议中再来一次就结束。
// 小程序没开就先打开它。
import AppKit
let id = "local.meeting-copilot"
if !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty {
    DistributedNotificationCenter.default().postNotificationName(.init(id + ".toggle"), object: nil, userInfo: nil, deliverImmediately: true)
    RunLoop.main.run(until: Date().addingTimeInterval(0.3))
} else {
    let app = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("会议助手.app")
    let c = NSWorkspace.OpenConfiguration()
    c.arguments = ["--start"]
    NSWorkspace.shared.openApplication(at: app, configuration: c) { _, e in
        if let e { NSLog("mm: \(e)") }
        exit(e == nil ? 0 : 1)
    }
    RunLoop.main.run(until: Date().addingTimeInterval(15))
}
