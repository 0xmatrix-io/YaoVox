import Foundation

/// One ledger for the entire desktop controller, not per device or per API key.
/// Users opt in with a starting balance. Never reset on launch.
struct SpeechBudget {
    static let total = 20 * 3600
    static let reserve = 10 * 60
    static let rate = 16_000
    struct Record:Codable,Equatable {
        var remainingSeconds:Int
        let stopBefore:Int64
        var localOnly:Bool
        func valid() -> Bool {
            (0...SpeechBudget.total).contains(remainingSeconds) && stopBefore > 0
        }
    }
    private(set) var record:Record?
    private let store:Store?
    static var location:URL {
        URL.applicationSupportDirectory.appendingPathComponent(Bundle.main.bundleIdentifier ?? "io.github.0xmatrix-io.YaoVox",isDirectory:true)
            .appendingPathComponent("speech-budget-v1.json")
    }
    init(location:URL = SpeechBudget.location) {
        let disk = Store(url:location)
        store = disk
        record = try? disk.read()
    }
    // Used by the offline test suite and SwiftUI preview. No writes.
    init(preview:Record) { store = nil; record = preview.valid() ? preview : nil }
    mutating func initialize(minutes:Int,until:Date) throws {
        guard record == nil,let store,(11...Self.total/60).contains(minutes),until > Date(),
              !FileManager.default.fileExists(atPath:store.url.appendingPathExtension("lock").path)
        else { throw Notice("无法初始化本机余量") }
        let first = Record(remainingSeconds:minutes*60,stopBefore:Int64(until.timeIntervalSince1970),localOnly:false)
        try FileManager.default.createDirectory(at:store.url.deletingLastPathComponent(),withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        try JSONEncoder().encode(first).write(to:store.url,options:.withoutOverwriting)
        record = first
    }
    var remaining:Int { record?.remainingSeconds ?? 0 }
    var spendable:Int { max(0,remaining - Self.reserve) }
    var formatted:String {
        guard record != nil else { return "未核实" }
        return String(format:"%02d:%02d:%02d",remaining / 3600,(remaining / 60) % 60,remaining % 60)
    }
    func stopReason(at now:Date = Date()) -> String? {
        guard let record else { return "额度记录不可用，已切回本机" }
        guard now.timeIntervalSince1970 < Double(record.stopBefore) else { return "到达保护日期，已切回本机" }
        guard !record.localOnly else { return "已阻止云端识别，使用本机" }
        guard spendable > 0 else { return "已到预留额度，使用本机" }
        return nil
    }
    var available:Bool { stopReason() == nil }
    /// Save the charge before allowing any of the corresponding samples into
    /// the upload queue. Failed and cancelled requests do not get refunded.
    mutating func debit(_ seconds:Int,at now:Date = Date()) -> Bool {
        guard seconds > 0,stopReason(at:now) == nil,seconds <= spendable,
              var next = record else { return false }
        next.remainingSeconds -= seconds
        return commit(next)
    }
    mutating func restrict(to seconds:Int) -> Bool {
        guard var next = record,seconds >= 0,seconds <= remaining else { return false }
        next.remainingSeconds = seconds
        return commit(next)
    }
    mutating func block() {
        guard var next = record else { return }
        next.localOnly = true
        _ = commit(next)
    }
    private mutating func commit(_ next:Record) -> Bool {
        do {
            if let store { try store.replace(record,with:next) }
            record = next
            return true
        } catch {
            record = nil
            return false
        }
    }

    private struct Store {
        let url:URL
        func read() throws -> Record {
            let data = try Data(contentsOf:url)
            let result = try JSONDecoder().decode(Record.self,from:data)
            guard result.valid() else { throw Notice("无效的语音时长记录") }
            return result
        }
        // A second running copy may have depleted the same allowance. Never
        // replace a newer balance or restore a missing ledger automatically.
        func replace(_ previous:Record?,with next:Record) throws {
            let fd = open(url.appendingPathExtension("lock").path,O_RDWR|O_CREAT|O_NOFOLLOW,0o600)
            guard fd >= 0 else { throw Notice("无法打开额度记录") }
            defer { close(fd) }
            guard flock(fd,LOCK_EX|LOCK_NB) == 0,try read() == previous,
                  next.valid(),next.remainingSeconds <= (previous?.remainingSeconds ?? 0)
            else { throw Notice("额度记录已变化") }
            try JSONEncoder().encode(next).write(to:url,options:.atomic)
        }
    }
}

/// Counts a started second once per utterance, regardless of BLE packet sizes.
struct SpeechMeter {
    private(set) var admitted = 0
    private var charged = 0
    mutating func accept(_ count:Int,at now:Date = Date(),budget:inout SpeechBudget) -> Bool {
        guard count > 0,count <= SpeechBudget.rate * (VoiceSession.maxSeconds+2),
              let current = budget.record,!current.localOnly,
              now.timeIntervalSince1970 < Double(current.stopBefore) else { return false }
        let next = admitted + count
        let required = (next + SpeechBudget.rate - 1) / SpeechBudget.rate
        if required > charged {
            guard budget.debit(required - charged,at:now) else { return false }
            charged = required
        }
        admitted = next
        return true
    }
}
