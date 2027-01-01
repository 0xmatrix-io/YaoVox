import Foundation
import AVFoundation
import Speech
import os

enum Voice {
    static func module() async throws -> SpeechTranscriber {
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier:"zh-CN")) else {
            throw Notice("此 Mac 不支持中文离线识别")
        }
        return SpeechTranscriber(locale:locale, preset:.transcription)
    }
    static func installed() async -> Bool {
        guard let engine = try? await module() else { return false }
        return await AssetInventory.status(forModules:[engine]) == .installed
    }
    static func prepare() async throws {
        let engine = try await module()
        if let job = try await AssetInventory.assetInstallationRequest(supporting:[engine]) {
            try await job.downloadAndInstall()
        }
        guard await installed() else { throw Notice("中文模型尚未就绪，请检查网络和系统语言资源") }
    }
    static func transcribe(_ samples: [Int16], frequency: Double) async throws -> String {
        guard samples.count > Int(frequency * 0.15), frequency > 0 else { throw Notice("录音时间太短，请按住说话") }
        let module = try await module()
        guard await AssetInventory.status(forModules:[module]) == .installed else { throw Notice("请先准备中文语音模型") }
        let batch = AsyncStream<[Int16]>.makeStream()
        batch.continuation.yield(samples)
        batch.continuation.finish()
        return try await analyze(batch.stream,module:module,frequency:frequency)
    }
    static func input(_ samples:[Int16],frequency:Double,required:AVAudioFormat) throws -> AnalyzerInput {
        AnalyzerInput(buffer:try convert(samples,frequency:frequency,required:required))
    }
    static func convert(_ samples:[Int16],frequency:Double,required:AVAudioFormat) throws -> AVAudioPCMBuffer {
        guard let native = AVAudioFormat(commonFormat:.pcmFormatInt16, sampleRate:frequency, channels:1, interleaved:false),
              let pcm = AVAudioPCMBuffer(pcmFormat:native, frameCapacity:AVAudioFrameCount(samples.count)),
              let pointer = pcm.int16ChannelData?[0] else { throw Notice("无法建立音频缓冲区") }
        pcm.frameLength = pcm.frameCapacity
        samples.withUnsafeBufferPointer { source in
            if let head = source.baseAddress { pointer.update(from:head, count:source.count) }
        }
        let output: AVAudioPCMBuffer
        if native == required { output = pcm }
        else {
            let count = AVAudioFrameCount(ceil(Double(samples.count) * required.sampleRate / frequency) + 128)
            guard let converter = AVAudioConverter(from:native, to:required),
                  let dest = AVAudioPCMBuffer(pcmFormat:required, frameCapacity:count) else { throw Notice("不支持当前录音格式") }
            let supplied = OSAllocatedUnfairLock(initialState:false)
            var problem: NSError?
            let status = converter.convert(to:dest, error:&problem) { _, state in
                if supplied.withLock({ sent in if sent { return true }; sent = true; return false }) {
                    state.pointee = .endOfStream; return nil
                }
                state.pointee = .haveData
                return pcm
            }
            if let problem { throw problem }
            guard status != .error, dest.frameLength > 0 else { throw Notice("转换音频失败") }
            output = dest
        }
        return output
    }
    static func analyze(_ chunks:AsyncStream<[Int16]>,module:SpeechTranscriber,frequency:Double,streaming:Bool = false) async throws -> String {
        guard let required = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith:[module]) else {
            throw Notice("不支持当前录音格式")
        }

        // Use the single-buffer converter if a future system needs resampling across packets.
        if streaming && required.sampleRate != frequency { throw Notice("请整段转换采样率") }
        let analyzer = SpeechAnalyzer(modules:[module])
        let stream = AsyncStream<AnalyzerInput>.makeStream()
        let reader = Task {
            var phrases = [String]()
            for try await result in module.results where result.isFinal {
                phrases.append(String(result.text.characters))
            }
            return phrases.joined().trimmed
        }
        do {
            try await analyzer.start(inputSequence:stream.stream)
            for await packet in chunks {
                try Task.checkCancellation()
                guard !packet.isEmpty else { continue }
                stream.continuation.yield(try input(packet,frequency:frequency,required:required))
            }
            // Give the decoder a quiet endpoint even when release immediately follows speech.
            try Task.checkCancellation()
            let tail = [Int16](repeating:0,count:Int(frequency * 0.42))
            stream.continuation.yield(try input(tail,frequency:frequency,required:required))
            stream.continuation.finish()
            try Task.checkCancellation()
            try await analyzer.finalizeAndFinishThroughEndOfInput()
            let words = try await reader.value
            guard !words.isEmpty else { throw Notice("没听清，请靠近麦克风再试一次") }
            return words
        } catch {
            stream.continuation.finish()
            reader.cancel()
            await analyzer.cancelAndFinishNow()
            throw error
        }
    }
}

@MainActor final class ComputerMic {
    private var engine: AVAudioEngine?
    private let buffer = OSAllocatedUnfairLock(initialState:[Int16]())
    private(set) var rate = 0.0
    func start() throws {
        let input = AVAudioEngine()
        let node = input.inputNode
        let format = node.outputFormat(forBus:0)
        guard format.channelCount > 0, format.sampleRate > 0 else { throw Notice("找不到 Mac 输入设备") }
        rate = format.sampleRate
        let limit = Int(rate * Double(VoiceSession.maxSeconds))
        let storage = buffer
        storage.withLock { $0.removeAll() }
        node.installTap(onBus:0,bufferSize:2048,format:format) { @Sendable data, _ in
            guard let samples = data.floatChannelData?[0] else { return }
            storage.withLockUnchecked { dest in
                let count = min(Int(data.frameLength),limit - dest.count)
                for j in 0..<count {
                    let v = samples[j * data.stride]
                    dest.append(Int16(clamping:Int(max(-1,min(1,v))*32767)))
                }
            }
        }
        do { try input.start(); engine = input }
        catch { node.removeTap(onBus:0); throw error }
    }
    @discardableResult func end() -> [Int16] {
        engine?.inputNode.removeTap(onBus:0); engine?.stop(); engine = nil
        return buffer.withLock { data in defer { data = [] }; return data }
    }
}

/// Decode while the user holds the button. Never insert a partial transcript.
@MainActor final class RemoteTranscript {
    private var pending = [Int16]()
    private let sink:AsyncStream<[Int16]>.Continuation
    private let task:Task<String,Error>

    init() {
        let stream = AsyncStream<[Int16]>.makeStream()
        sink = stream.continuation
        task = Task.detached(priority:.userInitiated) {
            let engine = try await Voice.module()
            try Task.checkCancellation()
            guard await AssetInventory.status(forModules:[engine]) == .installed else { throw Notice("中文语音未就绪") }
            return try await Voice.analyze(stream.stream,module:engine,frequency:16000,streaming:true)
        }
    }
    func append(_ data:[Int16]) {
        pending.append(contentsOf:data)
        if pending.count >= 3840 { sink.yield(pending); pending = [] }
    }
    func finish() {
        if !pending.isEmpty { sink.yield(pending); pending = [] }
        sink.finish()
    }
    func result() async throws -> String {
        let worker = task
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: { worker.cancel() }
    }
    func cancel() {
        pending = []
        task.cancel()
        sink.finish()
    }
}
