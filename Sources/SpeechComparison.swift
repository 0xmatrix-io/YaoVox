import Foundation

enum SpeechEngine:String,CaseIterable,Sendable,Codable {
    case sense = "SenseVoice Small"
    case custom = "自选 ONNX"
    case apple = "Apple 中文"
    case doubao = "豆包流式 2.5"
    static let cloudPair:[Self] = [.doubao,.sense]
    func installed(_ root:URL = Bundle.main.bundleURL) -> Bool {
        switch self {
        case .doubao,.custom: return false // Cloud availability is checked separately via the speech credential.
        case .apple: return true // Asset status is checked separately by Voice.
        case .sense:
            let contents = root.appendingPathComponent("Contents")
            return FileManager.default.isExecutableFile(atPath:contents.appendingPathComponent("Helpers/sensevoice").path) &&
                LocalModel.recommended(root) != nil && [
                 "Helpers/libsherpa-onnx-c-api.dylib","Helpers/libonnxruntime.dylib"].allSatisfy {
                    FileManager.default.isReadableFile(atPath:contents.appendingPathComponent($0).path)
                }
        }
    }
}

struct SpeechReading:Sendable {
    let engine:SpeechEngine
    let text:String
    let elapsed:Double
    var error:String?
    var succeeded:Bool { error == nil && !text.isEmpty }
}

enum SpeechComparison {
    static let sample = "今天上午十点开会，下午三点去图书馆。记得带上借书卡和笔记本。"
    /// Both clocks start on release. Doubao has already received the live PCM.
    static func run(_ samples:[Int16],frequency:Double,root:URL = Bundle.main.bundleURL,
                    cloud:DoubaoStream,released:TimeInterval = ProcessInfo.processInfo.systemUptime,
                    cloudStopped:Bool = false,
                    publish:@MainActor @Sendable (SpeechReading) -> Void) async throws {
        try Task.checkCancellation()
        defer { cloud.cancel() }
        let wav = try SenseVoice.wave(samples,frequency:frequency,padEnd:false)
        try await withThrowingTaskGroup(of:SpeechReading.self) { group in
            for engine in SpeechEngine.cloudPair {
                group.addTask(priority:.userInitiated) {
                    let start = released
                    do {
                        let text:String
                        if engine == .doubao,cloudStopped { throw Notice("已到保护线，停止上传，不计分") }
                        if engine == .doubao { text = try await cloud.result().original }
                        else { text = try await SenseVoice.recognize(wav:wav,root:root) }
                        return SpeechReading(engine:engine,text:text,elapsed:ProcessInfo.processInfo.systemUptime-start)
                    } catch {
                        try Task.checkCancellation()
                        return SpeechReading(engine:engine,text:"",elapsed:ProcessInfo.processInfo.systemUptime-start,error:error.localizedDescription)
                    }
                }
            }
            for try await reading in group {
                try Task.checkCancellation()
                await publish(reading)
            }
        }
    }
    // Ignore spacing, punctuation and case. Preserve words, order and digits.
    static func distance(_ original:String,_ text:String) -> Int? {
        let a = Array(original.normalized), b = Array(text.normalized)
        guard !a.isEmpty,!b.isEmpty,a.count <= 512,b.count <= 1024 else { return nil }
        var previous = Array(0...b.count)
        for (i,x) in a.enumerated() {
            var diagonal = previous[0]
            previous[0] = i + 1
            for (j,y) in b.enumerated() {
                let temp = previous[j+1]
                previous[j+1] = min(previous[j]+1,temp+1,diagonal + (x == y ? 0 : 1))
                diagonal = temp
            }
        }
        return previous[b.count]
    }
}
