// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import CoreAudio
import AudioToolbox

enum KeyTrigger:String,CaseIterable,Identifiable {
    case tap = "单击", double = "双击", hold = "长按"
    var id:Self { self }
    func address(_ slot:String) -> String {
        switch self { case .tap: slot; case .double: "double/"+slot; case .hold: "hold/"+slot }
    }
}

struct KeyApp:Codable,Equatable,Identifiable {
    let id:String
    let name:String
    let path:String
    init?(url:URL) {
        guard url.pathExtension.lowercased() == "app", let bundle = Bundle(url:url),
              let id = bundle.bundleIdentifier,!id.isEmpty, id != Bundle.main.bundleIdentifier else { return nil }
        self.id = id; path = url.path
        name = (bundle.object(forInfoDictionaryKey:"CFBundleDisplayName") as? String) ?? url.deletingPathExtension().lastPathComponent
    }
    @MainActor func resolve() throws -> Destination {
        let file = URL(fileURLWithPath:path)
        guard let location = Bundle(url:file)?.bundleIdentifier == id ? file : NSWorkspace.shared.urlForApplication(withBundleIdentifier:id),
              Bundle(url:location)?.bundleIdentifier == id else { throw Notice("找不到「\(name)」，请重新选择") }
        return Destination(name:name,kind:.application,path:location.path)
    }
}

enum KeyStep:Codable,Equatable {
    case open(KeyApp), wait, focus, shortcut(Shortcut)
    var title:String {
        switch self {
        case .open(let app): "打开 " + app.name
        case .wait: "等待窗口就绪"
        case .focus: "聚焦输入框"
        case .shortcut(let key): key.title
        }
    }
    static func valid(_ steps:[Self]) -> Bool {
        guard (1...5).contains(steps.count) else { return false }
        return steps.enumerated().allSatisfy { i,step in
            switch step {
            case .open: return i == 0
            case .wait,.focus: return true
            case .shortcut(let chord): return chord.safe && chord.key != 36
            }
        }
    }
}

extension Shortcut {
    var safe:Bool { Self.choices.contains(where:{ $0.0 == key }) && (key != 36 || !flags.isEmpty) }
}
extension KeyAssignment {
    var summary:String {
        if case .sequence(let steps) = self { return steps.map(\.title).joined(separator:" → ") }
        return title
    }
}

struct AppBindings:Equatable,Codable {
    let app:KeyApp
    var overrides:[String:KeyAssignment] = [:]
}

struct KeyLayers:Equatable,Codable {
    var gestures:[String:KeyAssignment] = [:]
    var apps:[String:AppBindings] = [:]
}

struct KeyMap:Equatable {
    let tap:KeyAssignment
    let double:KeyAssignment?
    let hold:KeyAssignment?
    var immediate:Bool { double == nil && hold == nil }
    subscript(_ trigger:KeyTrigger) -> KeyAssignment? {
        switch trigger { case .tap: tap; case .double: double; case .hold: hold }
    }
}

extension RemoteProfile {
    // Materialize editable overrides for installed applications only. The
    // generic map stays fast in apps that don't need a double-tap delay.
    static let navigationApps = ["com.openai.codex","com.apple.MobileSMS","com.apple.Safari",
                                 "com.google.Chrome","com.tinyspeck.slackmacgap"]
    static func adjacentShortcut(_ id:String,key:ButtonCode) -> Shortcut? {
        guard key == .up || key == .down else { return nil }
        let previous = key == .up
        switch id {
        case "com.openai.codex","com.apple.MobileSMS","com.apple.Safari":
            return Shortcut(key:48,control:true,shift:previous)
        case "com.google.Chrome":
            return Shortcut(key:previous ? 123 : 124,command:true,option:true)
        case "com.tinyspeck.slackmacgap":
            return Shortcut(key:previous ? 126 : 125,option:true)
        default: return nil
        }
    }
    mutating func suggestNavigation(_ apps:[KeyApp]) {
        for app in apps {
            for key in [ButtonCode.up,.down] {
                let slot = key.slot
                guard let shortcut = Self.adjacentShortcut(app.id,key:key),
                      mapping(slot:slot,key:key,app:app.id).tap == .action(key),
                      binding(slot,.double,app:app.id) == nil, binding(slot,.double,app:nil) == nil else { continue }
                if keyLayers.apps[app.id] == nil { keyLayers.apps[app.id] = AppBindings(app:app) }
                setBinding(.shortcut(shortcut),slot:slot,trigger:.double,app:app.id)
            }
        }
    }

    mutating func suggestHolds(app:String?) {
        let defaults:[(ButtonCode,KeyAssignment)] = [(.center,.sequence([.focus])),(.up,.repeatArrow(.up)),(.down,.repeatArrow(.down)),(.plus,.sound(.louder)),(.minus,.sound(.softer))]
        for (key,action) in defaults {
            guard binding(key.slot,.hold,app:app) == nil,binding(key.slot,.hold,app:nil) == nil,
                  mapping(slot:key.slot,key:key,app:app).tap != .action(.mic) else { continue }
            setBinding(action,slot:key.slot,trigger:.hold,app:app)
        }
    }
    var keyLayers:KeyLayers {
        get { layers ?? KeyLayers() }
        set { layers = newValue }
    }
    func binding(_ slot:String, _ trigger:KeyTrigger,app:String?) -> KeyAssignment? {
        let address = trigger.address(slot)
        if let app { return layers?.apps[app]?.overrides[address] }
        return trigger == .tap ? bindings[slot] : layers?.gestures[address]
    }
    mutating func setBinding(_ value:KeyAssignment?,slot:String,trigger:KeyTrigger,app:String?) {
        let address = trigger.address(slot)
        if let app {
            guard slot != ButtonCode.mic.slot, layers?.apps[app] != nil else { return }
            keyLayers.apps[app]?.overrides[address] = value
        } else if trigger == .tap { bindings[slot] = value }
        else if slot != ButtonCode.mic.slot { keyLayers.gestures[address] = value }
    }
    func mapping(slot:String,key:ButtonCode?,app:String?) -> KeyMap {
        let standard = assignment(slot:slot,physical:key)
        // Microphone down/up belongs to one capture session, never a deferred tap.
        if key == .mic || standard == .action(.mic) {
            return KeyMap(tap:standard,double:nil,hold:nil)
        }
        func resolve(_ trigger:KeyTrigger) -> KeyAssignment? {
            let value = binding(slot,trigger,app:app) ?? binding(slot,trigger,app:nil)
            if trigger != .tap && (value == .disabled || value == .action(.mic)) { return nil }
            return value
        }
        let tap = resolve(.tap) ?? standard
        return KeyMap(tap:tap,double:tap == .action(.mic) ? nil : resolve(.double),hold:tap == .action(.mic) ? nil : resolve(.hold))
    }
}

// One pending decision per physical key. Only a configured double tap incurs a wait.
@MainActor final class KeyGestureRouter {
    private final class Pending {
        let route:KeyMap, context:String
        let fire:(KeyTrigger,KeyAssignment)->Void
        var timer:Task<Void,Never>?
        var released = false, consumed = false, second = false
        init(_ route:KeyMap,_ context:String,_ fire:@escaping (KeyTrigger,KeyAssignment)->Void) {
            self.route = route; self.context = context; self.fire = fire
        }
        deinit { timer?.cancel() }
    }
    private var pending:[String:Pending] = [:]
    func reset() { pending.values.forEach { $0.timer?.cancel() }; pending.removeAll() }
    func down(_ slot:String,map:KeyMap,context:String,fire:@escaping (KeyTrigger,KeyAssignment)->Void) {
        let old = pending[slot]
        guard old?.released != false else { return }
        old?.timer?.cancel()
        let press = Pending(map,context,fire)
        press.second = old?.context == context && old?.route == map && map.double != nil
        pending[slot] = press
        if map.immediate {
            press.consumed = true; fire(.tap,map.tap)
        } else if let action = map.hold {
            press.timer = Task { [weak press] in
                do { try await Task.sleep(for:.milliseconds(470)) } catch { return }
                guard let press,!press.released else { return }
                press.consumed = true
                press.fire(.hold,action)
            }
        }
    }
    func up(_ slot:String) {
        guard let press = pending[slot],!press.released else { return }
        press.timer?.cancel(); press.released = true
        if press.consumed { pending[slot] = nil; return }
        if press.second,let double = press.route.double {
            pending[slot] = nil; press.fire(.double,double)
        } else if press.route.double != nil {
            press.timer = Task { [weak self,weak press] in
                do { try await Task.sleep(for:.milliseconds(255)) } catch { return }
                guard let self,let press,self.pending[slot] === press else { return }
                self.pending[slot] = nil; press.fire(.tap,press.route.tap)
            }
        } else {
            pending[slot] = nil; press.fire(.tap,press.route.tap)
        }
    }
}

enum SoundKey:String,CaseIterable,Codable {
    case louder = "调高音量", softer = "调低音量", mute = "切换静音"
    func perform() throws {
        let fail = Notice("当前音频设备不支持音量控制")
        var device = AudioObjectID(0), size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = AudioObjectPropertyAddress(mSelector:kAudioHardwarePropertyDefaultOutputDevice,mScope:kAudioObjectPropertyScopeGlobal,mElement:kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject),&address,0,nil,&size,&device) == noErr else { throw fail }
        address.mScope = kAudioDevicePropertyScopeOutput
        address.mSelector = self == .mute ? kAudioDevicePropertyMute : kAudioHardwareServiceDeviceProperty_VirtualMainVolume
        var value:UInt32 = 0
        guard AudioObjectGetPropertyData(device,&address,0,nil,&size,&value) == noErr else { throw fail }
        if self == .mute { value = value == 0 ? 1 : 0 }
        else { value = min(1,max(0,Float(bitPattern:value) + (self == .louder ? 0.0625 : -0.0625))).bitPattern }
        guard AudioObjectSetPropertyData(device,&address,0,nil,size,&value) == noErr else { throw fail }
    }
}

extension Controller {
    func startRepeat(_ code:ButtonCode,slot:String) {
        guard let window = LiveFocus.capture(readText:false) else { return }
        repeater?.cancel()
        repeatSlot = slot
        repeater = Task { [weak self] in
            for _ in 0..<65 {
                guard !Task.isCancelled,let self,self.repeatSlot == slot,self.remote.exclusive,
                      self.liveMode,!self.locked,!self.live.codexActive,!self.live.computerArmed,
                      (try? window.checkWindow()) != nil else { return }
                self.press(code)
                do { try await Task.sleep(for:.milliseconds(155)) } catch { return }
            }
        }
    }
    func runKeySteps(_ steps:[KeyStep]) {
        guard KeyStep.valid(steps),lastSource == "实体" else { status = "组合动作无效"; return }
        let device = setup.selected.id
        let initial = NSWorkspace.shared.frontmostApplication
        live.cancelPrompt(); live.arrowWindow = nil
        let epoch = keyEpoch
        performLive {
            var app = initial
            var focus = LiveFocus.capture(readText:false)
            var editor:LiveFocus?
            @MainActor func check() throws {
                guard self.remote.exclusive,self.setup.selected.id == device,self.liveMode,self.keyEpoch == epoch,
                      !self.configuring,!self.sheet else { throw Notice("操作已取消") }
            }
            for (index,step) in steps.enumerated() {
                try check()
                self.status = "\(index+1)/\(steps.count)  " + step.title
                if case .open(let target) = step {
                    guard initial?.processIdentifier == NSWorkspace.shared.frontmostApplication?.processIdentifier else { throw LiveFocus.changed }
                    app = try await Desktop.open(target.resolve())
                    guard let app,Desktop.foreground(app) else { throw Notice("目标应用没有置前，已停止") }
                    focus = LiveFocus.capture(readText:false)
                    continue
                }
                guard let app,Desktop.foreground(app) else { throw LiveFocus.changed }
                try focus?.checkWindow()
                switch step {
                case .open: break
                case .wait:
                    for _ in 0..<30 {
                        try await Task.sleep(for:.milliseconds(90))
                        try check()
                        guard Desktop.foreground(app) else { throw LiveFocus.changed }
                        if let next = LiveFocus.capture(readText:false) {
                            if let focus,!focus.sameWindow(next) { throw LiveFocus.changed }
                            focus = next; break
                        }
                    }
                    guard focus != nil else { throw Notice("目标窗口尚未就绪，已停止") }
                case .focus:
                    guard let current = focus ?? LiveFocus.capture(readText:false),current.app == app else { throw LiveFocus.changed }
                    editor = try await current.focusInput()
                    focus = editor
                case .shortcut(let chord):
                    guard let current = focus,current.app == app else { throw LiveFocus.changed }
                    try current.checkWindow()
                    try chord.perform()
                    editor = nil
                    try await Task.sleep(for:.milliseconds(95))
                }
            }
            try check()
            if let editor, self.prepareCenterSend(editor,source:"已聚焦输入框") { return "" }
            return steps.count == 1 ? steps[0].title : "已完成 \(steps.count) 步"
        }
    }
}
