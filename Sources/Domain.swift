import Foundation

struct Notice: LocalizedError {
    let message: String
    init(_ text: String) { message = text }
    var errorDescription: String? { message }
}

enum SendKey:String,Codable,CaseIterable {
    case automatic = "仅自动识别"
    case enter = "回车 Enter"
    case commandReturn = "⌘ Enter"
    case controlReturn = "⌃ Enter"
}

struct Destination: Codable, Identifiable, Equatable {
    enum Kind: String, Codable { case application, cli }
    var id = UUID()
    var name: String
    var kind: Kind
    var path: String
    var directory: String = ""
    var args: [String] = []
    var sendKey:SendKey?
    var appID: String? { kind == .cli ? nil : Bundle(path: path)?.bundleIdentifier }
    var detail: String {
        switch kind {
        case .application: path.isEmpty ? "仅保存在本机" : "当前窗口"
        case .cli: directory.isEmpty ? "CLI 尚未选择项目" : "CLI / " + URL(fileURLWithPath: directory).lastPathComponent
        }
    }

}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var normalized: String {
        folding(options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "zh_CN"))
            .components(separatedBy: CharacterSet.alphanumerics.inverted).joined()
    }
}

enum Intent: Equatable {
    case step(Int), select(UUID), clear, read, show, draft(String)
    static func parse(_ raw: String, choices: [Destination]) -> Intent {
        let value = raw.normalized
        switch value {
        case "上一个", "上一个助手", "切换到上一个": return .step(-1)
        case "下一个", "下一个助手", "切换到下一个": return .step(1)
        case "清空草稿", "取消草稿": return .clear
        case "读一下草稿", "朗读草稿", "读出草稿": return .read
        case "打开目标", "打开当前助手": return .show
        default: break
        }
        for prefix in ["切换到", "切到", "选择"] where value.hasPrefix(prefix) {
            let key = String(value.dropFirst(prefix.count))
            if let ordinal = ["一","二","三","四","五","六","七","八","九","十"].firstIndex(of:key.replacingOccurrences(of:"号",with:"")), choices.indices.contains(ordinal) {
                return .select(choices[ordinal].id)
            }
            if let number = Int(key.replacingOccurrences(of:"号",with:"")), number > 0, number <= choices.count {
                return .select(choices[number-1].id)
            }
            if let d = choices.first(where: { $0.name.normalized == key }) { return .select(d.id) }
        }
        return .draft(raw.trimmed)
    }
}

enum ButtonCode: UInt16, CaseIterable {
    case mic = 0x3e, alternateMic = 0x0c, left = 0x50, right = 0x4f, up = 0x52, down = 0x51
    case center = 0x28, back = 0xf1, home = 0x4a, menu = 0x65, tv = 0x35, power = 0x66, plus = 0x80, minus = 0x81
}

struct Receiver {
    private var held = Set<ButtonCode>()
    mutating func update(id: UInt32, data: [UInt8]) -> [(ButtonCode, Bool)] {
        guard id == 1, (1...9).contains(data.count) else { return [] }
        let prefix = data.count % 2
        guard prefix == 0 || data[0] == 1, data.count > prefix else { return [] }
        var now = Set<ButtonCode>()
        for byte in stride(from: prefix, to: data.count, by: 2) where data[byte+1] == 0 {
            if let key = ButtonCode(rawValue: UInt16(data[byte])) { now.insert(key == .alternateMic ? .mic : key) }
        }
        let release = held.subtracting(now).map { ($0, false) }
        let press = now.subtracting(held).filter { $0 != .center || now.count == 1 && held.isEmpty }.map { ($0, true) }
        held = now
        return release + press
    }
}

/// The keyboard and ATVV paths arrive independently. A stream can start before
/// the HID down event. Only an explicit open request requires a host write.
/// HID pulses and ATVV stream-end reports can arrive in either order.
/// A first quick release keeps the same session alive for a second press.
struct VoiceToggle {
    enum Action { case hold, latch, stop }
    private(set) var latched = false
    private var first:TimeInterval?
    static let interval:TimeInterval = 0.42
    mutating func down(at now:TimeInterval,enabled:Bool) -> Action {
        if latched {self = Self();return .stop}
        guard enabled else {first = nil;return .hold}
        if let first,(0.045...Self.interval).contains(now - first) {
            latched = true;self.first = nil;return .latch
        }
        first = now
        return .hold
    }
    func remaining(at now:TimeInterval) -> TimeInterval {
        guard let first else {return 0}
        return max(0,first + Self.interval - now)
    }
}

struct VoiceSession {
    static let maxSeconds = 300
    static let gapTolerance:TimeInterval = 5
    enum End:String {
        case released = "已松开"
        case remote = "遥控器结束"
        case remoteEarly = "按住期间遥控器停麦"
        case gap = "蓝牙音频中断"
        case limit = "达到 5 分钟"
        case disconnected = "蓝牙断开"
        case noAudio = "等待开麦超时"
        case cancelled = "已取消"
        var incomplete:Bool { self == .remoteEarly || self == .gap || self == .limit || self == .disconnected }
    }
    private(set) var remoteStopped:TimeInterval?
    private(set) var resumes = 0
    private var segmentStart:TimeInterval?
    private(set) var awaitingResume = false
    private(set) var segments = 0
    private(set) var began: TimeInterval?
    private(set) var sessionID: UInt8?
    private(set) var hidDown: TimeInterval?
    private(set) var hidLength: Int?
    private(set) var packets = 0
    private(set) var byteCount = 0
    private(set) var lastPacket: TimeInterval?
    private(set) var events = [String]()
    private(set) var requested = false
    var running: Bool { began != nil }
    var opening: Bool { running && sessionID == nil }
    mutating func start(at time: TimeInterval) {
        self = VoiceSession()
        began = time
    }
    mutating func note(_ label: String, at time: TimeInterval) {
        guard let began, events.count < 9 else { return }
        events.append(label + "@" + String(Int(((time - began) * 1000).rounded())))
    }
    mutating func down(at time: TimeInterval) {
        hidDown = time
        note("按下",at:time)
    }
    mutating func request(at time: TimeInterval) -> [UInt8]? {
        guard opening, !requested else { return nil }
        requested = true
        note("0C",at:time)
        return [12,0]
    }
    mutating func up(at time: TimeInterval) -> Bool {
        guard let hidDown else { return false }
        let ms = Int(((time - hidDown) * 1000).rounded())
        hidLength = ms
        self.hidDown = nil
        return running && ms >= 180
    }
    mutating func stream(_ id: UInt8, at time: TimeInterval) {
        guard running else { return }
        remoteStopped = nil
        awaitingResume = false
        segments += 1
        segmentStart = time
        sessionID = id
        note("04",at:time)
    }
    mutating func packet(_ size: Int, at time: TimeInterval) {
        guard running else { return }
        if sessionID == nil { sessionID = 0 }
        if packets == 0 { note("音频",at:time) }
        lastPacket = time
        packets += 1
        byteCount += size
    }
    // A remote can finish a segment just before the matching key-up report.
    // Only join a new segment if the remote announces it while the key is still held.
    mutating func remoteEnd(at time:TimeInterval,continuous:Bool = false) -> End? {
        guard running else { return nil }
        guard continuous || (hidDown != nil && packets > 0) else { return .remote }
        if remoteStopped == nil {
            remoteStopped = time
            sessionID = nil
            requested = false
            note("00",at:time)
        }
        return nil
    }
    // Some remotes stop a long audio stream before the physical key is released.
    // Allow one host open per sustained segment, never retry an unacknowledged open.
    mutating func resumeIfHeld(at time:TimeInterval,continuous:Bool = false) -> [UInt8]? {
        guard let ended = remoteStopped, let start = hidDown, let began,
              time - began < Double(Self.maxSeconds)-2, continuous || ended - start >= 2,
              time - ended >= (continuous ? 0 : 0.4), time - ended < 1.5, resumes < 8, !requested,
              resumes == 0 || ended - (segmentStart ?? ended) >= 5,
              let command = request(at:time) else { return nil }
        resumes += 1
        awaitingResume = true
        return command
    }
    func extend(at time:TimeInterval,last:TimeInterval) -> [UInt8]? {
        guard running,let sessionID,let lastPacket,remoteStopped == nil,
              time - lastPacket < 1,time - last >= 6 else {return nil}
        return [14,sessionID]
    }
    func stopReason(at time:TimeInterval,continuous:Bool = false) -> End? {
        guard let began else { return nil }
        if time - began >= Double(Self.maxSeconds) { return .limit }
        if let remoteStopped {
            if hidDown == nil && !continuous { return .released }
            return time - remoteStopped >= (awaitingResume || requested ? 1.8 : 0.85) ? .remoteEarly : nil
        }
        if let lastPacket { return time - lastPacket >= Self.gapTolerance ? .gap : nil }
        return time - began >= 3 ? .noAudio : nil
    }
    func expired(at time:TimeInterval) -> Bool { stopReason(at:time) != nil }
    mutating func end() { began = nil; sessionID = nil }
}

struct AudioDecoder {
    private static let scale: [Int] = [
        7,8,9,10,11,12,13,14,16,17,19,21,23,25,28,31,34,37,41,45,50,55,60,66,73,80,88,
        97,107,118,130,143,157,173,190,209,230,253,279,307,337,371,408,449,494,544,
        598,658,724,796,876,963,1060,1166,1282,1411,1552,1707,1878,2066,2272,2499,
        2749,3024,3327,3660,4026,4428,4871,5358,5894,6484,7132,7845,8630,9493,10442,
        11487,12635,13899,15289,16818,18500,20350,22385,24623,27086,29794,32767
    ]
    private var level = 0
    private var index = 0
    private var pending = [UInt8]()
    var frame = 120
    init(frame: Int = 120) { self.frame = max(1, frame) }
    static func frameLength(_ bytes: [UInt8]) -> Int? {
        guard bytes.count >= 7, bytes[0] == 11, bytes[1] == 1,
              (bytes[3] == 0 && bytes.count >= 9 ? bytes[4] : bytes[3]) & 2 != 0 else { return nil }
        let count = Int(bytes[5]) * 256 + Int(bytes[6])
        return count > 2048 ? nil : (count == 0 ? 120 : count)
    }
    mutating func sync(_ payload: [UInt8]) {
        guard payload.count >= 7 else { return }
        pending.removeAll()
        level = Int(Int16(bitPattern: UInt16(payload[4]) * 256 + UInt16(payload[5])))
        index = min(88, Int(payload[6]))
    }
    mutating func push(_ data: Data) -> [Int16] {
        pending.append(contentsOf: data)
        var out = [Int16]()
        let end = pending.count - pending.count % frame
        guard end > 0 else { return out }
        out.reserveCapacity(end * 2)
        for pos in 0..<end {
            let raw = Int(pending[pos])
            out.append(sample(raw / 16))
            out.append(sample(raw % 16))
        }
        pending.removeFirst(end)
        return out
    }
    private mutating func sample(_ n: Int) -> Int16 {
        let unit = Self.scale[index]
        let size = n % 8
        let delta = (unit / 8) + (size % 2) * (unit / 4) + ((size >> 1) % 2) * (unit / 2) + (size >> 2) * unit
        let next = Int16(clamping: level + (n < 8 ? delta : -delta))
        index = min(88, max(0, index + (size < 4 ? -1 : 2 * (size - 3))))
        level = Int(next)
        return next
    }
}
