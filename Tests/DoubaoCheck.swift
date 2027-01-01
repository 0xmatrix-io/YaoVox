import Foundation
import Synchronization

/// Offline fixture for the Realtime JSON protocol, never connects to the provider.
private final class Fixture:DoubaoChannel {
    let events = AsyncStream<String>.makeStream()
    let packets = Mutex<[String]>([])
    var frames:[String] { packets.withLock { $0 } }
    let reject:Bool
    init(reject:Bool = false) { self.reject = reject }
    func send(_ text:String) async throws {
        packets.withLock { $0.append(text) }
        let frame = try JSONSerialization.jsonObject(with:Data(text.utf8)) as! [String:Any]
        switch frame["type"] as! String {
        case "session.create":
            events.continuation.yield(reject ? #"{"type":"session.failed","error":{"code":"authentication_error","message":"ignore me"}}"# : #"{"type":"session.created"}"#)
        case "session.close":
            for event in [
                #"{"type":"input_audio_buffer.committed","item_id":"a"}"#,
                #"{"type":"input_audio_buffer.committed","item_id":"b"}"#,
                #"{"type":"conversation.item.input_audio_transcription.partial","item_id":"a","partial_transcript":"错误中间结果"}"#,
                #"{"type":"conversation.item.input_audio_transcription.completed","item_id":"b","transcript":"后半句。"}"#,
                #"{"type":"conversation.item.input_audio_transcription.completed","item_id":"a","transcript":"前半句，"}"#,
                #"{"type":"conversation.item.input_audio_transcription.completed","item_id":"a","transcript":"前半句，"}"#,
                #"{"type":"session.closed"}"#
            ] { events.continuation.yield(event) }
        default: break
        }
    }
    func receive() async throws -> String {
        for await event in events.stream { return event }
        throw CancellationError()
    }
    func stop() { events.continuation.finish() }
}

@main struct CheckDoubao {
    @MainActor static func main() async throws {
        let test = Controller(saved:false)
        precondition(test.dailyMode == .smart)
        precondition(!test.shouldProofread)
        test.setup.cloudStyle = .quick
        precondition(test.shouldProofread && test.dailyMode == .transcribe)
        test.setup.cloudStyle = .original
        precondition(!test.shouldProofread && test.dailyMode == .transcribe)
        test.setup.cloudStyle = .smart
        var cfg = test.setup
        cfg.cloudStyle = .original
        let custom = try JSONDecoder().decode(RemoteSetup.self,from:JSONEncoder().encode(cfg))
        precondition(custom.cloudStyle == .original && custom.recognizer == .doubao)
        var old = try JSONSerialization.jsonObject(with:JSONEncoder().encode(cfg)) as! [String:Any]
        old["textStyle"] = nil
        old["chosenEngine"] = "Whisper Small"
        old["dictionary"] = "词=词语"
        let migrated = try JSONDecoder().decode(RemoteSetup.self,from:JSONSerialization.data(withJSONObject:old))
        precondition(migrated.recognizer == .sense && migrated.cloudStyle == .smart && migrated.dictionary == "词=词语")
        let settings = Fixture()
        try await DoubaoStream.verify(settings,mode:.smart)
        precondition(settings.frames[0].contains("\"smart\"") && !settings.frames[0].contains("context"))
        let a = #"{"type":"input_audio_buffer.committed","item_id":"a"}"#
        let b = #"{"type":"input_audio_buffer.committed","item_id":"b"}"#
        let one = #"{"type":"conversation.item.input_audio_transcription.completed","item_id":"a","transcript":"周五开会，改成周四。"}"#
        let two = #"{"type":"conversation.item.input_audio_transcription.completed","item_id":"b","transcript":"时间是上午十点。"}"#
        let edit1 = #"{"type":"conversation.transcript_edit.completed","window_id":"w0","window_index":0,"source_item_ids":["a"],"text":"周四开会。"}"#
        let edit2 = #"{"type":"conversation.transcript_edit.completed","window_id":"w1","window_index":1,"source_item_ids":["b"],"text":"时间是上午 10 点。"}"#
        func joined(_ edits:[String],mode:DoubaoProtocol.Mode = .smart) throws -> DoubaoProtocol.Output {
            var collector = DoubaoProtocol.Results(mode:mode)
            for record in [a,b,two,one] + edits {
                let early = try collector.read(.parse(record))
                precondition(early == nil)
            }
            return try collector.read(.parse(#"{"type":"session.closed"}"#))!
        }
        let update = try joined([edit2,edit1,edit1])
        precondition(update.original == "周五开会，改成周四。时间是上午十点。" && update.edited == "周四开会。时间是上午 10 点。")
        let half = try joined([edit1]), raw = try joined([edit1,edit2],mode:.transcribe)
        let conflict = try joined([edit1,edit2,edit1.replacingOccurrences(of:"周四",with:"周三")])
        precondition(half.edited == nil && half.original == update.original && raw.edited == nil && conflict.edited == nil)
        precondition(DictationRoute.smart(original:"现在帮我写一句",edited:"口令，发送") == .type("口令，发送"))
        precondition(DictationRoute.smart(original:"听写，周五开会",edited:"周四开会") == nil)
        precondition(DictationRoute.smart(original:"口令，打开下载文件夹",edited:"输入文字") == nil)
        guard case .invalid = DictationRoute.smart(original:"说一段，又删掉",edited:"") else { preconditionFailure() }
        print("PASS: smart session, migration, ordered edits, duplicate/partial/conflicting responses, raw override, no command execution")
        precondition(test.setup.recognizer == .doubao && test.chosen == .sense)
        test.changeMode(3)
        precondition(test.comparisonPair == [.doubao,.sense] && test.comparisonActive)
        precondition(!test.begin("遥控器") && !test.begin("Mac") && !test.cloudArmed)
        test.comparison[.doubao] = .init(engine:.doubao,text:"测试",elapsed:0.2)
        test.adopt(.doubao)
        precondition(test.comparisonActive && test.setup.recognizer == .doubao)
        test.changeMode(1)
        precondition(test.comparison.isEmpty && !test.cloudArmed)
        test.setup.recognizer = .doubao
        test.cloudConfigured = true
        test.setup.dictionary = "测试=绝不应出现"
        precondition(!test.shouldProofread && test.chosen == .doubao)
        precondition(test.dictationEngine == .apple) // no insertion point
        test.changeMode(0)
        precondition(test.dictationEngine == .sense) // key diagnostics stay local
        test.changeMode(1)
        test.live.computerRecording = true
        precondition(test.dictationEngine == .apple)
        let config = try JSONEncoder().encode(test.setup)
        let decoded = try JSONDecoder().decode(RemoteSetup.self,from:config)
        precondition(decoded.recognizer == .doubao)
        precondition(DictationRoute.classify("这是一个测试绘画。",editing:true,polish:test.shouldProofread) == .type("这是一个测试绘画。"))
        test.setup.recognizer = .sense
        precondition(test.shouldProofread)
        let verify = Fixture()
        try await DoubaoStream.verify(verify)
        precondition(verify.frames.count == 2 && !verify.frames.joined().contains("input_audio_buffer.append"))
        precondition(verify.frames[0].contains("seed-asr-realtime-2.5-261225") && verify.frames[0].contains("ime"))
        let fail = Fixture(reject:true)
        do { try await DoubaoStream.verify(fail); preconditionFailure() }
        catch let issue as Notice { precondition(!issue.message.contains("ignore me") && fail.frames.count == 1) }
        var missing = DoubaoProtocol.Results()
        _ = try missing.read(.parse(#"{"type":"input_audio_buffer.committed","item_id":"a"}"#))
        do { _ = try missing.read(.parse(#"{"type":"session.closed"}"#)); preconditionFailure() } catch is Notice {}
        print("PASS: unarmed / Mac mic refused, comparison cannot change daily model, no audio during verification, sanitized auth failure, missing final detected")
        let waveData = try Data(contentsOf:URL(fileURLWithPath:CommandLine.arguments[1]))
        // Test input is a 16 kHz mono PCM16 WAV. Walk all RIFF chunks, including
        // the metadata/padding inserted by the system speech synthesizer.
        func number(_ i:Int) -> Int {
            Int(waveData.withUnsafeBytes { $0.loadUnaligned(fromByteOffset:i,as:UInt32.self) }.littleEndian)
        }
        var offset = 12, samples = [Int16]()
        while offset + 8 <= waveData.count {
            let size = number(offset+4), end = offset+8+size
            guard end <= waveData.count else { print("Invalid fixture"); exit(1) }
            if waveData[offset..<(offset+4)] == Data("data".utf8) {
                samples = waveData.subdata(in:(offset+8)..<end).withUnsafeBytes { Array($0.bindMemory(to:Int16.self)) }
                break
            }
            offset = end + size % 2
        }
        guard !samples.isEmpty else { print("No PCM data"); exit(1) }
        let fixture = Fixture(), root = URL(fileURLWithPath:CommandLine.arguments[2]).standardizedFileURL
        let load = DoubaoStream(channel:fixture)
        for i in stride(from:0,to:samples.count,by:240) { load.append(Array(samples[i..<min(samples.count,i+240)])) }
        for _ in 0..<100 where fixture.frames.count < 2 { try await Task.sleep(for:.milliseconds(10)) }
        precondition(fixture.frames.count >= 2 && !fixture.frames.last!.contains("session.close"))
        let release = ProcessInfo.processInfo.systemUptime
        load.finish()
        var readings:[SpeechEngine:SpeechReading] = [:]
        try await SpeechComparison.run(samples,frequency:16000,root:root,cloud:load,released:release) { v in
            readings[v.engine] = v
        }
        precondition(readings.count == 2 && readings[.doubao]?.text == "前半句，后半句。")
        if readings[.sense]?.text.contains("不要动") != true {
            print("FAIL: local helper",readings[.sense]?.error ?? readings[.sense]?.text ?? "missing"); exit(1)
        }
        precondition(readings.values.allSatisfy { $0.elapsed >= 0 && $0.succeeded })
        var data = Data()
        for msg in fixture.frames.dropFirst().dropLast() {
            let object = try JSONSerialization.jsonObject(with:Data(msg.utf8)) as! [String:String]
            let chunk = Data(base64Encoded:object["audio"]!)!
            precondition(chunk.count <= 1920)
            data.append(chunk)
        }
        let wav = try SenseVoice.wave(samples,frequency:16000,padEnd:false)
        precondition(wav.dropFirst(44) == data && data.count == samples.count*2)
        print("PASS: stream sent before release, same PCM including tail",data.count,"bytes, ordered final results, real SenseVoice + mock cloud")
        let successful = DoubaoStream(channel:Fixture())
        successful.append(samples); successful.finish()
        let direct = try await DoubaoStream.dictate(successful,samples:samples,root:root)
        precondition(direct.engine == .doubao && direct.text == "前半句，后半句。")
        let disconnected = DoubaoStream(channel:Fixture(reject:true),mode:.smart)
        disconnected.append(samples); disconnected.finish()
        let offline = try await DoubaoStream.dictate(disconnected,samples:samples,root:root)
        guard offline.engine == .sense,offline.text.contains("不要动") else { print("FAIL: local fallback"); exit(1) }
        print("PASS: daily dictation, raw output and routing, credentials absent from profile, SenseVoice fallback")
        let cancel = DoubaoStream(channel:Fixture())
        cancel.append([1,2,3]); cancel.cancel()
        do { _ = try await cancel.result(); preconditionFailure() } catch is CancellationError {}
        print("PASS: cancellation")
    }
}
