// 录麦克风，向标准输出写 16 kHz 单声道 float32。换耳机或设备变化时退出，由 copilot.py 重新启动。
// 用系统自带的回声消除，外放时也只留下用户自己的声音。加 --raw 关掉。
import AVFoundation
func log(_ s: String) { FileHandle.standardError.write((s + "\n").data(using: .utf8)!) }

let engine = AVAudioEngine()
let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!

func start() {
    let input = engine.inputNode
    if !CommandLine.arguments.contains("--raw") {
        do {
            try input.setVoiceProcessingEnabled(true)
            // 尽量不压低电脑里其他声音的音量
            input.voiceProcessingOtherAudioDuckingConfiguration = .init(enableAdvancedDucking: false, duckingLevel: .min)
        } catch { log("NO ECHO CANCELLATION") }
    }
    let from = input.outputFormat(forBus: 0)
    // 开了回声消除会有多个声道，处理好的声音在第一个
    guard from.sampleRate > 0, from.channelCount > 0,
          let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: from.sampleRate, channels: 1, interleaved: false),
          let conv = AVAudioConverter(from: mono, to: target) else {
        log("NO MICROPHONE"); exit(3)
    }
    input.installTap(onBus: 0, bufferSize: 4096, format: from) { buf, _ in
        guard let src = buf.floatChannelData?[0], let one = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: buf.frameLength) else { return }
        one.frameLength = buf.frameLength
        let step = buf.stride
        for i in 0..<Int(buf.frameLength) { one.floatChannelData![0][i] = src[i * step] }
        let cap = AVAudioFrameCount(Double(buf.frameLength) * 16000 / from.sampleRate) + 32
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: cap) else { return }
        var used = false
        conv.convert(to: out, error: nil) { _, st in
            if used { st.pointee = .noDataNow; return nil }
            used = true; st.pointee = .haveData; return one
        }
        if out.frameLength > 0, let p = out.floatChannelData?[0] {
            FileHandle.standardOutput.write(Data(bytes: p, count: Int(out.frameLength) * 4))
        }
    }
    NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { _ in
        log("DEVICE CHANGED"); exit(4)
    }
    do { try engine.start(); log("CAPTURING") } catch { log("MIC ERROR \(error)"); exit(1) }
}

AVCaptureDevice.requestAccess(for: .audio) { ok in
    DispatchQueue.main.async { if ok { start() } else { log("MIC DENIED"); exit(2) } }
}
RunLoop.main.run()
