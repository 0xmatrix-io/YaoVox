import Foundation

// Realtime JSON protocol. This channel is created for opted-in dictation
// and explicitly armed comparisons. No transcript, reference, hotword or application context is sent.
protocol DoubaoChannel: Sendable {
    func send(_ frame:String) async throws
    func receive() async throws -> String
    func stop()
}

private final class SpeechTransport:NSObject,URLSessionTaskDelegate {
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,
                    newRequest request:URLRequest) async -> URLRequest? { nil }
}

final class DoubaoSocket:DoubaoChannel {
    private let session:URLSession
    private let socket:URLSessionWebSocketTask
    init(key:String) {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = TimeInterval(VoiceSession.maxSeconds + 35)
        session = URLSession(configuration:config,delegate:SpeechTransport(),delegateQueue:nil)
        var request = URLRequest(url:URL(string:"wss://openspeech.bytedance.com/api/v3/speech-to-text/realtime")!)
        request.setValue(key,forHTTPHeaderField:"X-Api-Key")
        socket = session.webSocketTask(with:request)
        socket.maximumMessageSize = 1_048_576
        socket.resume()
    }
    func send(_ frame:String) async throws { try await socket.send(.string(frame)) }
    func receive() async throws -> String {
        switch try await socket.receive() {
        case .string(let string): return string
        case .data(let bytes): return String(decoding:bytes,as:UTF8.self)
        @unknown default: throw Notice("豆包返回了未知格式")
        }
    }
    func stop() {
        socket.cancel(with:.goingAway,reason:nil)
        session.invalidateAndCancel()
    }
    var failure:Notice {
        switch (socket.response as? HTTPURLResponse)?.statusCode {
        case 401,403: Notice("豆包拒绝访问，请检查语音 API Key 和流式识别开通状态")
        case 429: Notice("豆包限流，请稍后重试")
        default: Notice("豆包连接中断，请检查网络、语音 API Key 和服务状态")
        }
    }
}

enum DoubaoProtocol {
    enum Mode:String,Sendable { case smart,transcribe }
    struct Output:Sendable {
        let original:String
        let edited:String?
    }
    static let model = "seed-asr-realtime-2.5-261225"
    static func validKey(_ key:String) -> Bool {
        (8...1024).contains(key.utf8.count) && key.utf8.allSatisfy { (33...126).contains($0) }
    }
    static func frame(_ type:String,audio:Data? = nil,mode:Mode = .transcribe) throws -> String {
        var object:[String:Any] = ["event_id":UUID().uuidString,"type":type]
        if type == "session.create" {
            let input:[String:Any] = [
                "format":["type":"pcm","rate":16000] as [String:Any],
                "transcription":["model":model,"delay":"medium"],
                "turn_detection":NSNull()
            ]
            object["session"] = ["type":"transcription","audio":["input":input]] as [String:Any]
            object["extension"] = ["request":["mode":mode.rawValue,"recognition_scenario":"ime"]]
        }
        if let audio { object["audio"] = audio.base64EncodedString() }
        return String(decoding:try JSONSerialization.data(withJSONObject:object),as:UTF8.self)
    }

    struct Event:Decodable {
        let type:String
        let item_id:String?
        let transcript:String?
        let partial_transcript:String?
        let source_item_ids:[String]?
        let text:String?
        let error:Failure?
        struct Failure:Decodable { let code:String? }
        static func parse(_ json:String) throws -> Self {
            guard let event = try? JSONDecoder().decode(Self.self,from:Data(json.utf8)) else {
                throw Notice("豆包返回的数据无法解析")
            }
            if ["session.failed","error","conversation.item.input_audio_transcription.failed"].contains(event.type) {
                // Do not expose raw server messages or request headers to the UI.
                let code = event.error?.code?.lowercased() ?? ""
                if code.contains("auth") || code.contains("key") || code.contains("permission") {
                    throw Notice("请检查豆包语音 API Key 和流式识别权限")
                }
                if code.contains("quota") || code.contains("limit") || code.contains("balance") {
                    throw Notice("请检查豆包的可用额度与并发限制")
                }
                throw Notice("豆包未完成识别，请检查 API Key 和流式语音识别 2.0/2.5 开通状态")
            }
            return event
        }
    }

    struct Results {
        let mode:Mode
        init(mode:Mode = .transcribe) { self.mode = mode }
        private var order:[String] = []
        private var final:[String:String] = [:]
        private var edits:[String:String] = [:]
        private var partial:[String:String] = [:]
        private var partialOrder:[String] = []
        var preview:String {
            let ids = order + partialOrder.filter{!order.contains($0)}
            return ids.compactMap { id in
                if mode == .smart, !uncertain, final[id] != nil, let edit = edits[id],
                   !edit.trimmed.isEmpty { return edit }
                return final[id] ?? partial[id]
            }.joined().trimmed
        }
        private var uncertain = false
        // Committed items define audio order. Partial transcripts are full revisions,
        // never append them or treat a disconnected socket as a final result.
        mutating func read(_ event:Event) throws -> Output? {
            switch event.type {
            case "conversation.item.input_audio_transcription.partial":
                guard let id = event.item_id,!id.isEmpty, final[id] == nil,
                      let text = event.partial_transcript else {break}
                if partial[id] == nil {partialOrder.append(id)}
                partial[id] = text
            case "input_audio_buffer.committed","conversation.item.input_audio_transcription.completed":
                guard let id = event.item_id,!id.isEmpty else { throw Notice("豆包缺少语音段编号") }
                if !order.contains(id) { order.append(id) }
                if event.type.hasSuffix(".completed") {
                    guard let text = event.transcript else { throw Notice("豆包缺少最终文字") }
                    final[id] = text
                    partial[id] = nil
                }
            case "conversation.transcript_edit.completed":
                // Manual turn detection returns one complete edit per committed
                // item. Deduplicate by source, independent of delivery order.
                guard mode == .smart else { break }
                guard let ids = event.source_item_ids, ids.count == 1, let id = ids.first,
                      !id.isEmpty, let text = event.text, !text.utf8.contains(0),
                      edits[id] == nil || edits[id] == text else { uncertain = true; break }
                edits[id] = text
            case "session.closed":
                guard order.allSatisfy({ final[$0] != nil }) else { throw Notice("豆包有语音段未返回，不计分") }
                let text = order.compactMap { final[$0] }.joined().trimmed
                guard !text.isEmpty else { throw Notice("豆包没有识别出文字") }
                // Never mix edited and unedited windows or lose a missing tail.
                let complete = mode == .smart && !uncertain && Set(edits.keys) == Set(order)
                return Output(original:text,edited:complete ? order.compactMap { edits[$0] }.joined().trimmed : nil)
            default: break
            }
            return nil
        }
    }
}

/// Feed the exact remote PCM to one request. The single writer preserves packet
/// order even while TLS and session creation are still in progress.
final class DoubaoStream:Sendable {
    private let input:AsyncStream<[Int16]>.Continuation
    private let worker:Task<DoubaoProtocol.Output,Error>
    private let channel:any DoubaoChannel
    let mode:DoubaoProtocol.Mode

    typealias Preview = @MainActor @Sendable (String) -> Void
    init(channel:any DoubaoChannel,mode:DoubaoProtocol.Mode = .transcribe,preview:Preview? = nil) {
        self.channel = channel
        self.mode = mode
        let pipe = AsyncStream<[Int16]>.makeStream()
        input = pipe.continuation
        worker = Task(priority:.userInitiated) {
            defer { channel.stop(); pipe.continuation.finish() }
            do {
                return try await withTaskCancellationHandler {
                    try await Self.exchange(channel,pipe.stream,mode:mode,preview:preview)
                } onCancel: { channel.stop() }
            } catch {
                try Task.checkCancellation()
                if let issue = error as? Notice { throw issue }
                throw (channel as? DoubaoSocket)?.failure ?? Notice("豆包连接未完成")
            }
        }
    }
    func append(_ samples:[Int16]) { input.yield(samples) }
    func finish() { input.finish() }
    func cancel() { worker.cancel(); input.finish() }
    deinit { worker.cancel(); input.finish() }

    // A failed connection never discards the local PCM or retries an upload.
    static func dictate(_ stream:DoubaoStream?,samples:[Int16],root:URL = Bundle.main.bundleURL) async throws -> (text:String,engine:SpeechEngine,edited:String?) {
        if let stream {
            do {
                let result = try await stream.result(timeout:stream.mode == .smart ? 10 : 5)
                try Task.checkCancellation()
                return (result.original,.doubao,result.edited)
            } catch {
                try Task.checkCancellation()
                stream.cancel()
            }
        }
        try Task.checkCancellation()
        return (try await SenseVoice.transcribe(samples,frequency:16000,root:root),.sense,nil)
    }
    func result(timeout:Int = 15) async throws -> DoubaoProtocol.Output {
        let deadline = Task {
            try await Task.sleep(for:.seconds(timeout))
            channel.stop()
        }
        defer { deadline.cancel() }
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: { self.cancel() }
    }

    /// Check that this key can create a session with the exact model and settings.
    /// No microphone access and no input_audio_buffer.append in the probe.
    static func verify(_ channel:any DoubaoChannel,mode:DoubaoProtocol.Mode = .transcribe) async throws {
        defer { channel.stop() }
        do {
            try await withTaskCancellationHandler {
                try await open(channel,mode:mode)
                try Task.checkCancellation()
                try await channel.send(DoubaoProtocol.frame("session.close"))
                // Some services close an empty buffer with a no-audio error.
                // The session.created acknowledgement is the authorization check.
                let deadline = Task {
                    try await Task.sleep(for:.seconds(3))
                    channel.stop()
                }
                defer { deadline.cancel() }
                _ = try? await channel.receive()
                try Task.checkCancellation()
            } onCancel: { channel.stop() }
        } catch {
            try Task.checkCancellation()
            if let issue = error as? Notice { throw issue }
            throw (channel as? DoubaoSocket)?.failure ?? Notice("无法验证豆包语音服务")
        }
    }

    private static func open(_ channel:any DoubaoChannel,mode:DoubaoProtocol.Mode) async throws {
        let handshake = Task {
            try await Task.sleep(for:.seconds(12))
            channel.stop()
        }
        defer { handshake.cancel() }
        try Task.checkCancellation()
        try await channel.send(DoubaoProtocol.frame("session.create",mode:mode))
        guard try DoubaoProtocol.Event.parse(await channel.receive()).type == "session.created" else {
            throw Notice("豆包没有确认会话，未传输录音")
        }
    }

    private static func exchange(_ channel:any DoubaoChannel,_ stream:AsyncStream<[Int16]>,mode:DoubaoProtocol.Mode,preview:Preview?) async throws -> DoubaoProtocol.Output {
        try await open(channel,mode:mode)
        return try await withThrowingTaskGroup(of:DoubaoProtocol.Output?.self) { group in
            group.addTask {
                var buffer = Data()
                let packet = 1920 // 60 ms, PCM16 little-endian at 16 kHz
                for await chunk in stream {
                    try Task.checkCancellation()
                    chunk.withUnsafeBytes { buffer.append(contentsOf:$0) }
                    while buffer.count >= packet {
                        try Task.checkCancellation()
                        try await channel.send(DoubaoProtocol.frame("input_audio_buffer.append",audio:buffer.prefix(packet)))
                        buffer.removeFirst(packet)
                    }
                }
                try Task.checkCancellation()
                if !buffer.isEmpty {
                    try await channel.send(DoubaoProtocol.frame("input_audio_buffer.append",audio:buffer))
                }
                // session.close also commits short tails. An extra commit can be
                // rejected if less than 300 ms follows a server-side segmentation.
                try await channel.send(DoubaoProtocol.frame("session.close"))
                return nil
            }
            group.addTask {
                var results = DoubaoProtocol.Results(mode:mode)
                var last = ""
                while true {
                    try Task.checkCancellation()
                    let event = try DoubaoProtocol.Event.parse(await channel.receive())
                    if let final = try results.read(event) { return final }
                    if let preview, event.type.hasPrefix("conversation.item.input_audio_transcription.") ||
                        event.type == "conversation.transcript_edit.completed" {
                        let text = results.preview
                        if last != text { last = text; await preview(text) }
                    }
                }
            }
            do {
                var text:DoubaoProtocol.Output?
                for try await value in group {
                    if let value { text = value }
                }
                guard let text else { throw Notice("豆包未返回最终结果") }
                return text
            } catch {
                group.cancelAll()
                channel.stop()
                throw error
            }
        }
    }
}
