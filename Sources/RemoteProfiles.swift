import AppKit
import IOKit.hid

extension ButtonCode: Codable {
    static let physical:[Self] = [.up,.down,.left,.right,.center,.mic,.back,.home,.menu,.power,.plus,.minus,.tv]
    var slot:String { "key-\(rawValue)" }
}

enum RemoteSkin:String,CaseIterable,Codable {
    case silver = "小米银", graphite = "石墨黑", ivory = "云朵白", mint = "薄荷绿", keypad = "键盘"
}

struct Shortcut:Codable,Equatable {
    var key:UInt16 = 48
    var command = false, option = false, control = false, shift = false
    static let choices:[(UInt16,String)] = [
        (48,"Tab"),(36,"回车"),(49,"空格"),(53,"Esc"),(51,"退格"),(117,"向前删除"),(115,"Home"),(119,"End"),
        (116,"Page Up"),(121,"Page Down"),(123,"←"),(124,"→"),(126,"↑"),(125,"↓"),
        (33,"["),(30,"]"),(27,"-"),(24,"="),(44,"/"),(43,","),(47,"."),(50,"\u{60}"),
        (0,"A"),(11,"B"),(8,"C"),(2,"D"),(14,"E"),(3,"F"),(5,"G"),(4,"H"),(34,"I"),
        (38,"J"),(40,"K"),(37,"L"),(46,"M"),(45,"N"),(31,"O"),(35,"P"),(12,"Q"),(15,"R"),
        (1,"S"),(17,"T"),(32,"U"),(9,"V"),(13,"W"),(7,"X"),(16,"Y"),(6,"Z"),
        (29,"0"),(18,"1"),(19,"2"),(20,"3"),(21,"4"),(23,"5"),(22,"6"),(26,"7"),(28,"8"),(25,"9"),
        (122,"F1"),(120,"F2"),(99,"F3"),(118,"F4"),(96,"F5"),(97,"F6"),(98,"F7"),(100,"F8"),(101,"F9"),(109,"F10"),(103,"F11"),(111,"F12"),
        (105,"F13"),(107,"F14"),(113,"F15"),(106,"F16"),(64,"F17"),(79,"F18"),(80,"F19"),(90,"F20"),
        (41,";"),(39,"'"),(42,"反斜杠")
    ]
    var title:String {
        let mods = (control ? "⌃" : "") + (option ? "⌥" : "") + (shift ? "⇧" : "") + (command ? "⌘" : "")
        return mods + (Self.choices.first(where:{ $0.0 == key })?.1 ?? "未知键")
    }
    var flags:CGEventFlags {
        var flags:CGEventFlags = []
        if command { flags.insert(.maskCommand) }
        if option { flags.insert(.maskAlternate) }
        if control { flags.insert(.maskControl) }
        if shift { flags.insert(.maskShift) }
        return flags
    }
    @MainActor func perform() throws {
        guard safe, let focus = LiveFocus.capture(readText:false) else { throw LiveFocus.unavailable }
        let root = AXUIElementCreateApplication(focus.app.processIdentifier)
        guard let element = Desktop.element(root,kAXFocusedUIElementAttribute),
              Desktop.get(element,"AXProtectedContent") as? Bool != true,
              !(Desktop.get(element,kAXSubroleAttribute) as? String ?? "").lowercased().contains("secure")
        else { throw Notice("当前焦点不支持快捷键") }
        try focus.checkWindow()
        try Desktop.sendKey(key,flags:flags,app:focus.app)
    }
}

enum KeyAssignment:Equatable,Codable {
    case action(ButtonCode), shortcut(Shortcut), disabled, sequence([KeyStep]), repeatArrow(ButtonCode), sound(SoundKey)
    var title:String {
        switch self {
        case .action(.center): "聚焦 / 确认 / 发送"
        case .action(.back): "返回 / 清空 / 恢复"
        case .action(.mic): "语音输入"
        case .action(let key): key.liveEffect
        case .shortcut(let shortcut): shortcut.title
        case .disabled: "不执行"
        case .sequence(let steps): steps.count == 1 ? (steps.first?.title ?? "未设置") : "组合 · \(steps.count) 步"
        case .repeatArrow(let key): key == .up ? "连续向上" : "连续向下"
        case .sound(let operation): operation.rawValue
        }
    }
    var code:ButtonCode? { if case .action(let code) = self { code } else { nil } }
}

struct RemoteProfile:Codable,Equatable {
    var layers:KeyLayers?
    var skin:RemoteSkin = .silver
    var systemMic = false
    var toggleMic = false
    var bindings = [String:KeyAssignment]()
    var extras = [String:String]()
    var nativeVoice:Bool { !systemMic && assignment(.mic) == .action(.mic) }
    func assignment(_ key:ButtonCode) -> KeyAssignment { bindings[key.slot] ?? .action(key) }
    func assignment(slot:String,physical:ButtonCode?) -> KeyAssignment {
        bindings[slot] ?? physical.map(KeyAssignment.action) ?? .disabled
    }
    static func initial(_ device:RemoteDevice) -> Self {
        device.isMi ? Self() : Self(skin:.graphite,systemMic:true)
    }
}

enum CloudTextStyle:String,CaseIterable,Codable {
    case smart = "智能整理"
    case original = "原文直输"
    case quick = "快速纠错"
}

enum NavigationPolicy:String,CaseIterable {
    case always, ask, custom
    var title:String {
        switch self {
        case .always: "始终允许"
        case .ask: "每次询问"
        case .custom: "自定义"
        }
    }
}

struct RemoteSetup:Codable {
    static let storage = "remote-profiles-v1"
    var mcpEnabled:Bool?
    var focusAgentSession:Bool?
    var selected = RemoteDevice.mi
    var profiles = [String:RemoteProfile]()
    var dictionary = ""
    var localModel:LocalModel?
    private var computerChoice:String?
    private var localNavigation:Bool?
    private var warmConnection:Bool?
    // Older "local only" profiles must not silently start forwarding speech.
    var commandService:CommandService?
    enum ModelPolicy:String,Codable { case off,first,fallback,tools }
    private var modelChoice:String?
    var modelPolicy:ModelPolicy {
        get { computerMode == .local && useMacWork ? modelChoice.flatMap(ModelPolicy.init(rawValue:)) ?? .off : .off }
        set { modelChoice = newValue.rawValue }
    }
    var usesModel:Bool { modelPolicy != .off }
    var useMacWork:Bool {
        MacWorkContact.available && (computerMode == .local || prefersLocal)
    }
    var localControls:Bool { prefersLocal || useMacWork }
    var prewarmCodex:Bool {
        get { warmConnection ?? true }
        set { warmConnection = newValue }
    }
    private var diveSkyNavigation:Bool?
    private var diveSkyVision:Bool?
    var useVision:Bool {
        get { diveSkyVision == true }
        set { diveSkyVision = newValue }
    }
    var useDiveSky:Bool {
        get { DiveSkyNavigation.available && diveSkyNavigation == true }
        set { diveSkyNavigation = newValue }
    }
    var localFirst:Bool {
        get { localNavigation ?? true }
        set { localNavigation = newValue }
    }
    var prefersLocal:Bool { computerMode.flexible && localFirst }
    var navigationTitle:String {
        if modelPolicy == .tools {return "模型直接操作"}
        if usesModel { return modelPolicy == .first ? "模型优先" : "本机优先 · 模型" }
        if prefersLocal { return "自动 · 本机优先" }
        if computerMode == .local { return "仅本机" }
        return computerMode.title
    }
    // A missing field is a pre-policy profile; unknown values fail closed.
    private var navigationChoice:String?
    var navigationPolicy:NavigationPolicy {
        get {
            guard let navigationChoice else { return .always }
            return NavigationPolicy(rawValue:navigationChoice) ?? .ask
        }
        set { navigationChoice = newValue.rawValue }
    }
    private var navigationGrants:[String:Set<NavigationConsent.App>]?
    var allowedApps:Set<NavigationConsent.App> {
        guard let navigationGrants else { return [] }
        if let shared = navigationGrants["shared"] { return shared }
        // Keep the intersection of all three historical grants during migration.
        var common = navigationGrants[ComputerMode.display.rawValue] ?? []
        common.formIntersection(navigationGrants[ComputerMode.codex.rawValue] ?? [])
        common.formIntersection(navigationGrants["skydive"] ?? [])
        return common
    }
    mutating func setNavigation(_ app:NavigationConsent.App,enabled:Bool) {
        guard computerMode != .local || useMacWork, navigationPolicy == .custom else { return }
        var apps = allowedApps
        if enabled {
            apps = apps.filter { $0.bundle != app.bundle }
            apps.insert(app)
        } else { apps.remove(app) }
        navigationGrants = ["shared":apps]
    }
    @MainActor func allowsNavigation(_ id:String,mode:ComputerMode,temporary:NavigationConsent? = nil) -> Bool {
        guard mode != .local || useMacWork, computerMode == mode, navigationPolicy != .ask,
              let app = NavigationConsent.App.installed(id) else { return false }
        return navigationPolicy == .always || allowedApps.contains(app)
            || (mode == .display && temporary?.permits(app) == true)
    }
    var computerMode:ComputerMode {
        get { computerChoice.flatMap(ComputerMode.init(rawValue:)) ?? .local }
        set { computerChoice = newValue.rawValue }
    }
    // Decode older model tags as strings so a retired choice never
    // invalidates the user's button assignments and personal dictionary.
    private var chosenEngine:String? = SpeechEngine.doubao.rawValue
    private var textStyle:CloudTextStyle?
    var cloudStyle:CloudTextStyle {
        get { textStyle ?? .smart }
        set { textStyle = newValue }
    }
    var recognizer:SpeechEngine {
        get { chosenEngine.flatMap(SpeechEngine.init(rawValue:)) ?? .sense }
        set { chosenEngine = newValue.rawValue }
    }
    var current:RemoteProfile {
        get { profiles[selected.id] ?? .initial(selected) }
        set { profiles[selected.id] = newValue }
    }
    static func load(_ defaults:UserDefaults = .standard) -> RemoteSetup {
        guard let data = defaults.data(forKey:storage), let saved = try? JSONDecoder().decode(Self.self,from:data) else { var first = Self(); first.recognizer = .sense; return first }
        return saved
    }
    func save(_ defaults:UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data,forKey:Self.storage) }
    }
}

struct RemoteDevice:Identifiable,Hashable,Codable {
    var name:String, transport:String
    var vendor:Int, product:Int
    var identifier:String
    static let mi = RemoteDevice(name:"小米蓝牙遥控器 2",transport:"Bluetooth Low Energy",vendor:0x2717,product:0x32b8,identifier:"RC001-MS")
    var isMi:Bool { vendor == 0x2717 && product == 0x32b8 }
    var id:String { "\(transport)-\(vendor)-\(product)-\(identifier)" }
    var detail:String { isMi ? "RC001-MS" : String(format:"蓝牙 HID  ·  %04X %04X", vendor, product) }
    static func eligible(name:String,transport:String,builtIn:Bool,page:Int,usage:Int) -> Bool {
        guard !builtIn, transport.lowercased().hasPrefix("bluetooth"),!name.trimmed.isEmpty else { return false }
        let label = name.lowercased()
        let remote = ["remote","遥控","遙控","clicker","presenter","翻页","翻頁","airmouse","air mouse"].contains(where:label.contains)
        guard !["trackpad","mouse","触控板","鼠标","鍵盤","键盘","keyboard","touch bar"].contains(where:label.contains)
                || remote else { return false }
        return (page == 1 && [4,5,6,7,8,0x80].contains(usage)) || page == 12 || page == 9 || (remote && (page >= 0xff00 || page == 11 || (page == 1 && usage == 2)))
    }
    init(name:String,transport:String,vendor:Int,product:Int,identifier:String) {
        self.name = name; self.transport = transport; self.vendor = vendor; self.product = product; self.identifier = identifier
    }
    init?(_ device:IOHIDDevice) {
        func property(_ key:String) -> Any? { IOHIDDeviceGetProperty(device,key as CFString) }
        func int(_ key:String) -> Int { (property(key) as? NSNumber)?.intValue ?? 0 }
        let name = property("Product") as? String ?? "",transport = property("Transport") as? String ?? ""
        guard Self.eligible(name:name,transport:transport,builtIn:int("Built-In") != 0,page:int("PrimaryUsagePage"),usage:int("PrimaryUsage")) else { return nil }
        var identifier = property("SerialNumber") as? String ?? ""
        if identifier.isEmpty, int("LocationID") != 0 { identifier = "loc-\(int("LocationID"))" }
        if identifier.isEmpty {
            var entry:UInt64 = 0
            guard IORegistryEntryGetRegistryEntryID(IOHIDDeviceGetService(device),&entry) == KERN_SUCCESS else { return nil }
            identifier = "session-\(entry)"
        }
        self.init(name:name,transport:transport,vendor:int("VendorID"),product:int("ProductID"),identifier:identifier)
        if isMi { self = .mi }
    }
    // No manager open, no global callbacks. Read only device descriptors until the user selects one.
    static func attached() -> [(RemoteDevice,IOHIDDevice)] {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault,0x8 /* kIOHIDManagerOptionIndependentDevices */)
        IOHIDManagerSetDeviceMatching(manager,nil)
        guard let devices = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> else { return [] }
        return devices.compactMap { d in RemoteDevice(d).map { ($0,d) } }
    }
    static func sameRemote(_ devices:[IOHIDDevice]) -> Bool {
        guard devices.count > 1 else { return devices.count == 1 }
        let ids:[UInt64] = devices.compactMap { device in
            var parent:io_registry_entry_t = 0
            guard IORegistryEntryGetParentEntry(IOHIDDeviceGetService(device),kIOServicePlane,&parent) == KERN_SUCCESS else { return nil }
            defer { IOObjectRelease(parent) }
            var id:UInt64 = 0
            guard IORegistryEntryGetRegistryEntryID(parent,&id) == KERN_SUCCESS else { return nil }
            return id
        }
        return ids.count == devices.count && Set(ids).count == 1
    }
    static func choices(selected:RemoteDevice) -> [Self] {
        var result:[Self] = []
        for d in attached().map(\.0).sorted(by:{$0.name < $1.name}) + [selected,.mi] where !result.contains(where:{$0.id == d.id}) {
            result.append(d)
        }
        return result
    }
}

/// Incoming logical usages, never raw typed text.
struct RemoteUsage:Hashable {
    var page:Int, usage:Int
    var slot:String { standard?.slot ?? String(format:"HID %04X · %04X",page,usage) }
    var label:String {
        if let standard { return standard.label }
        if page == 9 { return "按钮 \(usage)" }
        if page == 12 {
            switch usage {
            case 0x221: return "搜索"
            case 0xcd: return "播放 / 暂停"
            case 0xe2: return "静音"
            case 0xb5: return "下一首"
            case 0xb6: return "上一首"
            default: break
            }
        }
        return slot
    }
    var standard:ButtonCode? {
        switch page {
        case 7: return [0x52:.up,0x51:.down,0x50:.left,0x4f:.right,0x28:.center,0x58:.center,0x29:.back,0x2a:.back,0x4a:.home,0x65:.menu,0x66:.power,0x80:.plus,0x81:.minus,0x3e:.mic][usage]
        case 1: return [0x90:.up,0x91:.down,0x92:.right,0x93:.left,0x81:.power][usage]
        case 12: return [0x30:.power,0x40:.menu,0x41:.center,0x42:.up,0x43:.down,0x44:.left,0x45:.right,0x46:.back,0x60:.menu,0x61:.tv,0xe9:.plus,0xea:.minus,0x223:.home,0x224:.back,0xcf:.mic][usage]
        default: return nil
        }
    }
}

struct GenericButtons {
    private(set) var held = Set<RemoteUsage>()
    private var hat:RemoteUsage?
    mutating func update(page:Int,usage:Int,value:Int,minimum:Int=0,maximum:Int=1) -> [(RemoteUsage,Bool)] {
        guard usage > 0 else { return [] }
        if page == 1 && usage == 0x39 {
            let index = value - minimum
            let four = maximum - minimum == 3
            let direction = (four ? [0:0x90,1:0x92,2:0x91,3:0x93] : [0:0x90,2:0x92,4:0x91,6:0x93])[index]
            let next = direction.map { RemoteUsage(page:1,usage:$0) }
            guard next != hat else { return [] }
            var events = [(RemoteUsage,Bool)]()
            if let hat { held.remove(hat); events.append((hat,false)) }
            hat = next
            if let next { held.insert(next); events.append((next,true)) }
            return events
        }
        let key = RemoteUsage(page:page,usage:usage)
        guard [7,9,12,0x0b].contains(page) || (page >= 0xff00 && minimum == 0 && maximum == 1) || key.standard != nil else { return [] }
        if value == 0 { return held.remove(key) != nil ? [(key,false)] : [] }
        guard value == 1,held.insert(key).inserted else { return [] }
        if key.standard == .center && held.count > 1 { return [] }
        return [(key,true)]
    }
}

/// Nothing is applied to the device profile until the user accepts the matches.
struct ButtonLearning {
    struct Match {
        let slot:String
        let label:String
        let action:ButtonCode
        let extra:Bool
    }
    static let order:[ButtonCode] = [.up,.down,.left,.right,.center,.back,.mic,.home,.menu,.plus,.minus,.tv,.power]
    private(set) var index = 0
    private(set) var matches:[Match] = []
    private(set) var warning = ""
    var next:ButtonCode? { Self.order.indices.contains(index) ? Self.order[index] : nil }
    mutating func take(slot:String,label:String,extra:Bool) {
        guard let next else { return }
        if let old = matches.first(where:{$0.slot == slot}) {
            warning = "这颗键已经配给「\(old.action.label)」，请换一颗或跳过。"
            return
        }
        matches.append(.init(slot:slot,label:label,action:next,extra:extra))
        skip()
    }
    mutating func skip() {
        warning = ""
        if next != nil { index += 1 }
    }
    mutating func back() {
        guard index > 0 else { return }
        index -= 1
        warning = ""
        let action = next
        matches.removeAll { $0.action == action }
    }
    func applied(to original:RemoteProfile) -> RemoteProfile {
        var result = original
        for match in matches {
            if match.extra { result.extras[match.slot] = match.label }
            result.bindings[match.slot] = .action(match.action)
        }
        return result
    }
}
