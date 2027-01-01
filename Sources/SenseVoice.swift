import AVFoundation
import Foundation

/// A fresh offline worker per dictation. No microphone, audio files, or persistent history.
enum SenseVoice {
    static func wave(_ samples:[Int16],frequency:Double,padEnd:Bool = true) throws -> Data {
        guard frequency >= 8000,frequency <= 192000,samples.count > Int(frequency * 0.15),
              samples.count <= Int(frequency * Double(VoiceSession.maxSeconds+2)),
              let format = AVAudioFormat(commonFormat:.pcmFormatInt16,sampleRate:16000,channels:1,interleaved:false)
        else { throw Notice("请按住说话，录音时间太短或格式不支持") }
        let pcm = try Voice.convert(samples,frequency:frequency,required:format)
        guard let start = pcm.int16ChannelData?[0] else { throw Notice("无法读取声音") }
        let frames = Int(pcm.frameLength)
        let signal = UnsafeBufferPointer(start:start,count:frames)
        guard signal.lazy.filter({abs(Int($0)) > 120}).prefix(120).count >= 120 else { throw Notice("没听清，请靠近话筒") }
        let pad = padEnd ? 6400 : 0
        let bytes = UInt32((frames+pad)*2)
        var wav = Data("RIFF".utf8)
        func put<T:FixedWidthInteger>(_ n:T) { withUnsafeBytes(of:n.littleEndian) { wav.append(contentsOf:$0) } }
        put(bytes+36); wav.append(contentsOf:"WAVEfmt ".utf8)
        put(UInt32(16)); put(UInt16(1)); put(UInt16(1)); put(UInt32(16000))
        put(UInt32(32000)); put(UInt16(2)); put(UInt16(16))
        wav.append(contentsOf:"data".utf8); put(bytes)
        wav.append(Data(bytes:start,count:frames*2))
        wav.append(Data(count:pad*2))
        return wav
    }

    static func transcribe(_ samples:[Int16],frequency:Double,root:URL = Bundle.main.bundleURL,model:LocalModel? = nil) async throws -> String {
        try Task.checkCancellation()
        let wav = try wave(samples,frequency:frequency)
        return try await recognize(wav:wav,root:root,model:model)
    }
    static func validate(_ model:LocalModel,root:URL = Bundle.main.bundleURL) async throws {
        guard model.ready, model.model.pathExtension.lowercased() == "onnx",
              model.tokens.pathExtension.lowercased() == "txt" else { throw Notice("请选择 ONNX 模型和配套词表") }
        let probe = try wave([Int16](repeating:150,count:16000),frequency:16000,padEnd:false)
        guard try await recognize(wav:probe,root:root,model:model,check:true) == "OK" else { throw Notice("本地模型试运行失败") }
    }
    static func recognize(wav:Data,root:URL = Bundle.main.bundleURL,model:LocalModel? = nil,check:Bool = false) async throws -> String {
        guard let chosen = model ?? LocalModel.recommended(root),chosen.ready else { throw Notice("请在语音设置中下载或选择本地模型") }
        try Task.checkCancellation()
        let process = Process(), input = Pipe(), output = Pipe()
        _ = fcntl(input.fileHandleForWriting.fileDescriptor,F_SETNOSIGPIPE,1)
        process.executableURL = root.appendingPathComponent("Contents/Helpers/sensevoice")
        process.arguments = [chosen.family.rawValue,chosen.model.path,chosen.tokens.path] + (check ? ["--check"] : [])
        process.currentDirectoryURL = root.appendingPathComponent("Contents/Resources")
        process.environment = ["PATH":"/usr/bin:/bin","LANG":"en_US.UTF-8","HOME":NSHomeDirectory(),"TMPDIR":NSTemporaryDirectory()]
        process.standardInput = input; process.standardOutput = output; process.standardError = FileHandle.nullDevice
        try process.run()
        let deadline = Task {
            do { try await Task.sleep(for:.seconds(35 + wav.count / 160000)) } catch { return }
            if process.isRunning { process.terminate() }
        }
        defer { deadline.cancel() }
        return try await withTaskCancellationHandler {
            let body = try await Task.detached(priority:.userInitiated) {
                // The helper consumes the entire WAV before decoding.
                do { try input.fileHandleForWriting.write(contentsOf:wav) }
                catch { if process.isRunning { process.terminate() } }
                try? input.fileHandleForWriting.close()
                let data = try? output.fileHandleForReading.readToEnd()
                for _ in 0..<150 where process.isRunning { try await Task.sleep(for:.milliseconds(10)) }
                guard !process.isRunning,process.terminationStatus == 0,let data,data.count < 65536,
                      let raw = String(data:data,encoding:.utf8) else {
                    if process.isRunning { process.terminate() }
                    throw Notice(check ? "模型试运行失败，请检查模型类型和词表是否配套" : "本机识别失败，请检查模型文件")
                }
                return raw
            }.value
            try Task.checkCancellation()
            let lines = body.split(whereSeparator:\.isNewline).map { String($0).trimmed }.filter { !$0.isEmpty }
            let line = lines.joined().trimmed
            guard !line.isEmpty, !line.hasPrefix("[BLANK_AUDIO]"),
                  lines.count < 4 || Set(lines).count > 1 else { throw Notice("没听清，请再试一次") }
            return line
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
    }
}
