import Foundation
import ScreenCaptureKit
import CoreMedia
func log(_ s:String){ FileHandle.standardError.write((s+"\n").data(using:.utf8)!) }
final class Out: NSObject, SCStreamOutput, SCStreamDelegate {
  func stream(_ s: SCStream, didOutputSampleBuffer b: CMSampleBuffer, of t: SCStreamOutputType) {
    guard t == .audio, b.isValid else { return }
    try? b.withAudioBufferList { l, _ in
      for x in l { if let p = x.mData { FileHandle.standardOutput.write(Data(bytes:p,count:Int(x.mDataByteSize))) }; break }
    }
  }
  func stream(_ s: SCStream, didStopWithError e: Error){ log("STOPPED \(e)"); exit(2) }
}
// 先问系统有没有权限，这一步不会弹窗。没有权限还去录，系统每次都会弹窗。
if !CGPreflightScreenCaptureAccess() { log("NO PERMISSION"); exit(5) }
if CommandLine.arguments.contains("--check") { exit(0) }
let out = Out(); var st: SCStream?
Task {
  do {
    let c = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly:false)
    guard let d = c.displays.first else { log("NO DISPLAY"); exit(3) }
    let f = SCContentFilter(display:d, excludingWindows:[])
    let g = SCStreamConfiguration()
    g.capturesAudio = true; g.sampleRate = 16000; g.channelCount = 1; g.excludesCurrentProcessAudio = true
    g.width = 2; g.height = 2; g.minimumFrameInterval = CMTime(value:1,timescale:1)
    let s = SCStream(filter:f, configuration:g, delegate:out)
    try s.addStreamOutput(out, type:.audio, sampleHandlerQueue:DispatchQueue(label:"a"))
    try await s.startCapture(); st = s; log("CAPTURING")
  } catch { log("CAPTURE ERROR \(error)"); exit(1) }
}
RunLoop.main.run()
