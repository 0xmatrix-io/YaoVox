import Foundation
import AVFoundation
@main struct VoiceCheck {
    @MainActor static func main() async {
        do {
            if CommandLine.arguments.contains("--prepare") { try await Voice.prepare() }
            guard await Voice.installed() else { throw Notice("中文模型未安装") }
            let url = URL(fileURLWithPath:CommandLine.arguments[1])
            let file = try AVAudioFile(forReading:url,commonFormat:.pcmFormatInt16,interleaved:false)
            guard let buf = AVAudioPCMBuffer(pcmFormat:file.processingFormat,frameCapacity:AVAudioFrameCount(file.length)) else { throw Notice("buffer") }
            try file.read(into:buf)
            let samples = Array(UnsafeBufferPointer(start:buf.int16ChannelData?[0],count:Int(buf.frameLength)))
            let words = try await Voice.transcribe(samples,frequency:file.processingFormat.sampleRate)
            if CommandLine.arguments.contains("--stream") {
                guard file.processingFormat.sampleRate == 16000 else { throw Notice("请使用 16 kHz 的单声道样本") }
                let session = RemoteTranscript()
                for i in stride(from:0,to:samples.count,by:240) {
                    session.append(Array(samples[i..<min(i+240,samples.count)]))
                    try await Task.sleep(for:.milliseconds(2))
                }
                session.finish()
                let streamed = try await session.result()
                guard streamed == words else { throw Notice("分包与整段转录不同") }
                print("PASS: streaming matched entire batch, characters:",streamed.count)
            }
            if let i = CommandLine.arguments.firstIndex(of:"--sense") {
                let bundle = URL(fileURLWithPath:CommandLine.arguments[i+1]).standardizedFileURL
                let text = try await SenseVoice.transcribe(samples,frequency:file.processingFormat.sampleRate,root:bundle)
                print("SenseVoice Small",text)
                if CommandLine.arguments.contains("--check-tail") {
                    guard text.contains("最后一句"), text.contains("789"), words.contains("789") else { throw Notice("未识别尾句") }
                    let silent = [Int16](repeating:0,count:16000)
                    guard (try? SenseVoice.wave(silent,frequency:16000)) == nil else { throw Notice("空白音频误识别") }
                    let up = samples.flatMap { [$0,$0,$0] }
                    let mac = try await SenseVoice.transcribe(up,frequency:48000,root:bundle)
                    guard mac.contains("789") else { throw Notice("系统麦克风转换失败") }
                    print("PASS: 16/48 kHz, pauses and ending retained, silence rejected")
                }
            }
            if CommandLine.arguments.contains("--literal") {
                guard !words.isEmpty, DictationRoute.classify("听写，"+words,editing:true) == .type(words)
                else { throw Notice("听写结果与本机转录不一致") }
                print("PASS: on-device transcription matches typed text, characters:",words.count)
            } else {
                print("识别", words, "指令",Intent.parse(words,choices:[]))
            }
        } catch { print(error); exit(1) }
    }
}
