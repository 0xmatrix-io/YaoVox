import AppKit
import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

@MainActor final class Controller: ObservableObject {
    private let mcp = MCPListener()
    var mcpBusy = false
    var mcpGeneration = UUID()
    @Published var mcpError = ""
    func setMCP(_ enabled:Bool) {
        mcpGeneration = UUID()
        mcpError = ""
        if enabled {
            do { try mcp.start(self) }
            catch { mcpError = error.localizedDescription }
        } else { mcp.stop() }
        setup.mcpEnabled = enabled && mcpError.isEmpty
        saveSetup()
    }
    let remote = Remote()
    @Published var setup = RemoteSetup()
    @Published var configuring = false
    @Published var learning:ButtonLearning?
    @Published var testedSlots = [String:Int]()
    @Published var latestSlot = ""
    @Published var firstConnection = false
    var settingsTab = 0
    func applyLearning() {
        guard configuring, let learning, !learning.matches.isEmpty else { return }
        setup.current = learning.applied(to:profile)
        self.learning = nil; editingApp = nil
        saveSetup()
    }
    @Published var learningSlot = ButtonCode.center.slot
    @Published var pickedKey = ""
    @Published var observedExtras = [String:String]()
    var systemVoiceSlot:String?
    var keyEpoch = 0
    let gestures = KeyGestureRouter()
    let trialGestures = KeyGestureRouter()
    @Published var lastTrial:KeyTrigger = .tap
    @Published var trialSerial = 0
    @Published var trialMode = false
    @Published var editingApp:String?
    var repeater:Task<Void,Never>?
    var repeatSlot:String?
    var layerID:String? {
        guard liveMode, let bundle = NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
              profile.layers?.apps[bundle] != nil else { return nil }
        return bundle
    }
    func resetGestures() {
        keyEpoch &+= 1
        gestures.reset(); trialGestures.reset()
        activeBindings.removeAll()
        repeater?.cancel(); repeater = nil; repeatSlot = nil
    }
    private var activeBindings = [String:KeyAssignment]()
    let persistent:Bool
    var profile:RemoteProfile { setup.current }
    func saveSetup() {
        live.toolbarRecall.clear()
        if persistent { setup.save() }
    }
    func configure(devices:Bool = false,speech:Bool = false,computer:Bool = false) {
        guard !locked else { return }
        disarmCloud()
        live.stop(); resetStage(); pickedKey = ""; resetGestures()
        editingApp = layerID; trialMode = false; lastTrial = .tap
        learningSlot = ButtonCode.center.slot
        learning = nil; settingsTab = computer ? 3 : speech ? 2 : devices ? 1 : 0
        configuring = true
    }
    func useDevice(_ device:RemoteDevice) {
        guard configuring, recording.isEmpty, !busy, setup.selected != device else { return }
        resetGestures(); editingApp = nil; trialMode = false
        remote.disable()
        live.stop(); resetStage(); resetTest()
        resetComparison()
        observedExtras.removeAll(); pickedKey = ""; learning = nil
        setup.selected = device
        firstConnection = false
        saveSetup()
        learningSlot = ButtonCode.center.slot
        remote.target = device
        if persistent { remote.enable() }
    }
    @Published var senseInstalled = SpeechEngine.sense.installed()
    @Published var modelStatus = ""
    @Published var detectedModels = [LocalModel]()
    var modelTask:Task<Void,Never>?
    var localFallback:SpeechEngine { !persistent || senseInstalled ? .sense : .apple }
    var modelLabel:String { chosen == .custom ? (setup.localModel?.title ?? "自选 ONNX") : chosen.rawValue }
    @Published private(set) var speechBudget:SpeechBudget
    private var meter = SpeechMeter()
    private(set) var stoppedForBudget = false
    var dailyKey:String?
    @Published var cloudConfigured = false
    @Published var cloudMessage = ""
    var cloudSelected:Bool { setup.recognizer == .doubao }
    var dailyMode:DoubaoProtocol.Mode { setup.cloudStyle == .smart ? .smart : .transcribe }
    // A computer command must only use the verbatim ASR result. An edited
    // transcript could change a name, remove a negation or introduce a step.
    var liveSpeechMode:DoubaoProtocol.Mode {
        live.computerRecording ? .transcribe : dailyMode
    }
    var shouldProofread:Bool { cloudSelected && nativeMic ? setup.cloudStyle == .quick : proofreading }
    var chosen:SpeechEngine {
        switch setup.recognizer {
        case .doubao: return cloudConfigured && nativeMic && speechBudget.available && (senseInstalled || !persistent) ? .doubao : localFallback
        case .custom: return setup.localModel?.ready == true ? .custom : localFallback
        case .apple: return systemReady ? .apple : localFallback
        case .sense: return localFallback
        }
    }
    var dictationEngine:SpeechEngine {
        if liveMode && recording == "遥控器" && nativeMic && cloudSelected { return chosen }
        guard basic && (testOnly || (liveMode && !live.computerRecording && (live.capture?.caret != nil || live.capture?.marked != nil))) else { return .apple }
        if chosen == .doubao && (!liveMode || recording != "遥控器" || !nativeMic) { return .sense }
        return chosen
    }
    func startLiveStreamIfNeeded() {
        guard liveMode, recording == "遥控器", !live.switched, dictationEngine == .doubao,
              cloudStream == nil, !stoppedForBudget, let key = dailyKey else { return }
        transcript?.cancel(); transcript = nil
        let token = live.preview.token
        let stream = DoubaoStream(channel:DoubaoSocket(key:key),mode:liveSpeechMode) { [weak self] text in
            self?.previewSpeech(text,token:token)
        }
        cloudStream = stream
        // Some Electron editors expose a caret only on the second AX query.
        if !audio.isEmpty { sendCloudSamples(audio) }
    }
    private func sendCloudSamples(_ chunk:[Int16]) {
        guard let cloudStream,!chunk.isEmpty,!stoppedForBudget else { return }
        var balance = speechBudget
        let permitted = meter.accept(chunk.count,budget:&balance)
        if balance.record != speechBudget.record { speechBudget = balance }
        if permitted {
            cloudStream.append(chunk)
        } else {
            // Never submit a partial sentence as the user's complete instruction.
            // Local audio accumulation continues until release.
            stoppedForBudget = true
            cloudStream.cancel()
            status = "豆包已停止上传，松手后用本机识别整段"
        }
    }
    func startBudget(minutes:Int,until:Date) -> Bool {
        guard !busy,recording.isEmpty else { return false }
        do {
            try speechBudget.initialize(minutes:minutes,until:until)
            return true
        } catch { return false }
    }
    func lowerBalance(_ seconds:Int) {
        guard !locked, seconds >= 0, seconds < speechBudget.remaining else { return }
        if speechBudget.restrict(to:seconds) {
            if !speechBudget.available { disarmCloud() }
            status = speechBudget.stopReason() ?? "已调低豆包剩余时长"
        } else { status = "无法保存额度，已停止云端识别" }
    }
    @Published var comparing = false
    @Published var comparison:[SpeechEngine:SpeechReading] = [:]
    @Published var comparisonNote = ""
    @Published var referenceText = ""
    @Published var incompleteComparison = false
    @Published private(set) var cloudArmed = false
    @Published private(set) var checkingCloud = false
    private var nextKey:String?
    private var cloudStream:DoubaoStream?
    let comparisonPair = SpeechEngine.cloudPair
    func armCloud(_ raw:String) {
        guard comparisonActive,!locked,nativeMic,!cloudArmed else { return }
        guard senseInstalled || !persistent else { status = "请先在语音设置下载 SenseVoice Small"; return }
        if let reason = speechBudget.stopReason() { status = reason; return }
        let key = raw.trimmed
        guard DoubaoProtocol.validKey(key) else {
            status = "请粘贴豆包语音控制台的 API Key"; return
        }
        let stamp = UUID()
        generation = stamp
        checkingCloud = true
        busy = true
        status = "正在验证豆包 2.5 权限，不上传录音"
        activeTask = Task {
            defer {
                if stamp == generation { busy = false; checkingCloud = false; activeTask = nil }
            }
            do {
                try Task.checkCancellation()
                try await DoubaoStream.verify(DoubaoSocket(key:key))
                guard stamp == generation,!Task.isCancelled,comparisonActive else { return }
                if let reason = speechBudget.stopReason() { status = reason; return }
                nextKey = key
                cloudArmed = true
                status = "豆包 2.5 已验证，请按住遥控器话筒说话，松开看结果"
            } catch {
                guard stamp == generation else { return }
                status = error.localizedDescription
            }
        }
    }
    func disarmCloud() {
        nextKey = nil
        cloudArmed = false
    }
    var comparisonActive:Bool { basic && testOnly && comparing }
    func resetComparison() {
        comparison = [:]; comparisonNote = ""; incompleteComparison = false
    }
    func adopt(_ choice:SpeechEngine) {
        guard comparisonActive, !locked, choice != .doubao, comparison[choice]?.succeeded == true else { return }
        setup.recognizer = choice; saveSetup()
        changeMode(1)
        if liveMode { status = "当前听写使用 " + choice.rawValue + "，请切到输入框说话" }
    }
    func stopComparison() {
        guard comparisonActive else { return }
        if cloudArmed { disarmCloud(); status = "已取消本次云端对比"; return }
        if !recording.isEmpty { clear(); return }
        guard busy,activeTask != nil else { return }
        generation = UUID()
        activeTask?.cancel(); activeTask = nil
        busy = false; status = "对比已取消"
        if checkingCloud { checkingCloud = false } else { incompleteComparison = true }
    }
    private func compareRecording(_ array:[Int16],rate:Double,local:Bool,reason:VoiceSession.End?,stamp:UUID,cloud:DoubaoStream?,released:TimeInterval) {
        guard let cloud else { busy = false; status = "未建立对比连接"; return }
        let source = local ? "系统麦克风" : "遥控器"
        comparisonNote = String(format:"%@ · %.1f 秒",source,Double(array.count)/rate)
        incompleteComparison = reason?.incomplete == true
        if let reason,reason.incomplete { comparisonNote += " · " + reason.rawValue }
        status = "正在同时识别，只显示原始结果"
        activeTask = Task {
            defer {
                if stamp == generation { busy = false; activeTask = nil }
            }
            do {
                try await SpeechComparison.run(array,frequency:rate,cloud:cloud,released:released,
                    cloudStopped:stoppedForBudget) { [weak self] reading in
                    guard let self,self.generation == stamp,self.comparisonActive else { return }
                    self.comparison[reading.engine] = reading
                }
                guard stamp == generation,!Task.isCancelled else { return }
                if stoppedForBudget { status = "豆包达到保护线，仅显示本机结果" }
                else if incompleteComparison { status = "收音中断，两边对比的是已收到的部分" }
                else if comparison.count == 2 && comparison.values.allSatisfy(\.succeeded) {
                    status = "对比完成，本次连接已关闭。日常听写设置未改变。"
                }
                else { status = "部分识别未完成，未使用其他模型代替" }
            } catch {
                guard stamp == generation else { return }
                status = error.localizedDescription; incompleteComparison = true
            }
        }
    }
    var nativeMic:Bool { setup.selected.isMi && profile.nativeVoice }
    var usesSystemMic:Bool { !nativeMic || profile.bindings.contains(where: { $0.key != ButtonCode.mic.slot && $0.value == .action(.mic) }) }
    func assignment(_ key:ButtonCode) -> KeyAssignment {
        profile.mapping(slot:key.slot,key:key,app:configuring ? editingApp : layerID).tap
    }
    func labelForAction(_ code:ButtonCode) -> String {
        if assignment(code) == .action(code) { return code.label }
        if let key = ButtonCode.physical.first(where:{assignment($0) == .action(code)}) { return key.label }
        if let slot = profile.extras.keys.first(where:{profile.mapping(slot:$0,key:nil,app:layerID).tap == .action(code)}) { return profile.extras[slot] ?? slot }
        return "未分配"
    }
    var confirmKeyName:String {
        let label = labelForAction(.center)
        return label == ButtonCode.center.label ? "中键" : label
    }
    var backKeyName:String {
        let label = labelForAction(.back)
        return label == ButtonCode.back.label ? "返回" : label
    }
    private func systemVoice(_ slot:String,down:Bool) {
        guard remote.exclusive else { return }
        let toggle = profile.toggleMic
        if systemVoiceSlot == slot, recording == "Mac" {
            if toggle == down { finish(true) }
            return
        }
        guard down, !locked, systemVoiceSlot == nil else { return }
        switch AVCaptureDevice.authorizationStatus(for:.audio) {
        case .authorized:
            if begin("Mac") {
                systemVoiceSlot = slot
                status = toggle ? "系统麦克风收音中，再按一次结束" : "系统麦克风收音中，松开结束"
                if liveMode { live.hud.show(status,icon:"mic.fill",seconds:VoiceSession.maxSeconds+1) }
            }
        case .notDetermined:
            busy = true
            Task {
                let granted = await AVCaptureDevice.requestAccess(for:.audio)
                busy = false
                status = granted ? "麦克风已允许，请重新按语音键" : "请在隐私与安全性中允许麦克风访问"
                if liveMode { live.hud.show(status,icon:"mic",seconds:4) }
            }
        default:
            status = "请在隐私与安全性中允许麦克风访问"
            if liveMode { live.hud.show(status,icon:"mic.slash",seconds:4) }
        }
    }
    func physical(_ key:ButtonCode?,slot:String,name:String,down:Bool) {
        if down && mcpBusy {
            mcpGeneration = UUID()
            if key == .back { status = "已停止 MCP 操作"; return }
        }
        if configuring {
            if down {
                if key == nil { observedExtras[slot] = name }
                learningSlot = slot; pickedKey = name
                learning?.take(slot:slot,label:name,extra:key == nil)
            }
            if learning == nil && trialMode {
                if down {
                    let sample = KeyMap(tap:.disabled,double:key == .mic ? nil : .disabled,hold:key == .mic ? nil : .disabled)
                    trialGestures.down(slot,map:sample,context:editingApp ?? "") { [weak self] trigger,_ in
                        guard let self,self.configuring,self.trialMode else { return }
                        self.learningSlot = slot; self.lastTrial = trigger; self.trialSerial += 1
                    }
                } else { trialGestures.up(slot) }
            }
            return
        }
        let preview = key ?? profile.bindings[slot]?.code
        if let key { highlight(key,source:"实体",down:down) }
        else {
            if let preview { highlight(preview,source:"实体",down:down) }
            if down {
                if preview == nil { latestCode = nil; lastButton = nil }
                lastSource = "实体"; feedback = "实体  " + name
                observedExtras[slot] = name
            }
        }
        if !down {
            if repeatSlot == slot { repeater?.cancel(); repeatSlot = nil }
            gestures.up(slot)
            if systemVoiceSlot == slot { systemVoice(slot,down:false) }
            if let code = activeBindings.removeValue(forKey:slot)?.code {
                live.pointer.release(code)
                if code == .center, remote.exclusive, live.codexActive, live.codexWaiting,
                   live.navigationConsent.release(slot) {
                    live.codexAllowed = true
                    live.codexWaiting = false
                }
            }
            return
        }
        guard !sheet, NSApp?.modalWindow == nil, activeBindings[slot] == nil else { return }
        latestSlot = slot; testedSlots[slot,default:0] += 1
        if let key { mark(key) } else { received += 1 }
        let navigating = live.pointer.active || live.picker != nil || live.navigation != nil
        let app = layerID
        let map = profile.mapping(slot:slot,key:key,app:app)
        var act = map.tap
        // Navigation and authorization use press/release immediately, never a deferred gesture.
        if navigating, let key,key != .mic,act.code == nil { act = .action(key) }
        activeBindings[slot] = act
        if liveMode,!map.immediate,!navigating,!locked,!live.codexActive,!live.computerArmed {
            let owner = NSWorkspace.shared.frontmostApplication?.processIdentifier
            let focus = LiveFocus.capture(readText:false)
            let device = setup.selected.id
            gestures.down(slot,map:map,context:"\(device)/\(owner ?? -1)") { [weak self] trigger,value in
                guard let self,self.liveMode,!self.locked,self.remote.exclusive,self.setup.selected.id == device,
                      self.layerID == app,NSWorkspace.shared.frontmostApplication?.processIdentifier == owner,
                      !self.live.codexActive,!self.live.computerArmed,!self.live.pointer.active,
                      self.live.picker == nil,self.live.navigation == nil else { return }
                if let focus, (try? focus.checkWindow()) == nil { return }
                self.activity = trigger.rawValue + " · " + value.title
                self.dispatchBinding(value,slot:slot,preview:preview,name:name,navigating:false)
            }
            return
        }
        if act == .action(.center), remote.exclusive, live.codexActive, live.codexWaiting {
            live.navigationConsent.begin(slot)
        }
        if basic { activity = act.title }
        if act == .action(.mic), (key != .mic || !nativeMic) {
            systemVoice(slot,down:true)
            return
        }
        if basic && testOnly {
            if let key { press(key) }
            else { status = act == .disabled ? "识别到额外按键，可在按键设置中分配" : "已收到" + name + "，试按不执行操作" }
            return
        }
        dispatchBinding(act,slot:slot,preview:preview,name:name,navigating:navigating)
    }
    private func dispatchBinding(_ act:KeyAssignment,slot:String,preview:ButtonCode?,name:String,navigating:Bool) {
        defer { lastButton = preview }
        switch act {
        case .sequence(let steps):
            guard liveMode,remote.exclusive,!locked,!navigating,!live.codexActive else { return }
            runKeySteps(steps)
        case .repeatArrow(let code):
            guard liveMode,remote.exclusive,!locked,!navigating,!live.codexActive,code == .up || code == .down else { return }
            startRepeat(code,slot:slot)
        case .sound(let action):
            guard !testOnly,remote.exclusive,!locked,!navigating,!live.codexActive else { return }
            do { try action.perform(); status = action.rawValue } catch { status = error.localizedDescription }
        case .disabled: status = name + "未分配操作"
        case .action(let code): press(code)
        case .shortcut(let shortcut):
            guard !locked,remote.exclusive,!testOnly,!navigating else { return }
            live.stop(); resetStage()
            do { try shortcut.perform(); status = "快捷键 " + shortcut.title }
            catch { status = error.localizedDescription }
        }
    }
    let terminals = Shells()
    private let mic = ComputerMic()
    private let reader = AVSpeechSynthesizer()
    @Published var destinations: [Destination]
    @Published var selected = 0
    @Published var drafts = [UUID:String]()
    @Published var status = "左右切换助手，按住遥控器语音键说话"
    @Published var systemReady = false
    @Published var preparing = false
    @Published var busy = false
    @Published var recording = ""
    @Published var peak:Double = 0
    @Published var lastButton:ButtonCode?
    @Published var received = 0
    @Published var counts:[ButtonCode:Int] = [:]
    @Published var basic = true
    @Published var following = false
    @Published var liveResult = ""
    @Published var originalSpeech = ""
    @Published var speechTiming = ""
    @Published var proofreading = true
    private var transcript:RemoteTranscript?
    @Published var frontName = ""
    @Published var frontPath = ""
    let live = LiveSession()
    var liveMode:Bool { basic && !testOnly && following }
    var basicMode:Int { comparisonActive ? 3 : testOnly ? 0 : (liveMode ? 1 : 2) }
    func changeMode(_ mode:Int) {
        guard !locked, basic, (0...3).contains(mode), mode != basicMode else { return }
        if testOnly && (mode == 1 || mode == 2) && remote.listening && !remote.exclusive {
            status = "请先连接并接管遥控器按键"; return
        }
        resetGestures(); live.stop(); resetStage()
        disarmCloud()
        resetComparison()
        if mode == 2, !basicTargets.contains(selected), let first = basicTargets.first { selected = first }
        following = mode == 1
        comparing = mode == 3
        testOnly = mode == 0 || comparing
        if comparing { status = "点「仅测一次」准备对比。不会写入或发送。"; return }
        if liveMode {
            updateForeground()
            status = AXIsProcessTrusted() ? "切到任意应用，按住遥控器话筒键说话" : "请在系统设置中允许辅助功能"
        } else { status = testOnly ? "按键测试不会操作其他应用" : "左右切窗口，按两次确认才提交" }
    }
    @Published var heard = ""
    @Published var lastSource = ""
    private var preferredIndex:Int?
    var basicTargets:[Int] { destinations.indices.filter { destinations[$0].kind == .application } }
    func simpleStart() {
        basic = true
        if let first = preferredIndex.flatMap({ basicTargets.contains($0) ? $0 : nil }) ?? basicTargets.first { select(first) }
        preferredIndex = nil
        status = "按下任意实体键，右侧会同步亮起"
    }
    func expand() {
        guard !locked else { return }
        live.dismissPicker()
        if liveMode { live.stop(); following = false; testOnly = true }
        resetStage()
        preferredIndex = selected
        disarmCloud()
        resetComparison()
        comparing = false
        basic = false
    }
    func addDesktop() {
        guard !locked else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath:"/Applications")
        panel.prompt = "添加应用"
        busy = true
        let accepted = panel.runModal() == .OK
        busy = false
        if accepted, let file = panel.url {
            if let found = basicTargets.first(where:{destinations[$0].path == file.path}) { select(found) }
            else { add(.init(name:file.deletingPathExtension().lastPathComponent,kind:.application,path:file.path)) }
        }
    }
    func resetTest() {
        testedSlots.removeAll(); latestSlot = ""
        counts.removeAll(); received = 0; lastButton = nil; latestCode = nil
        lastSource = ""; heard = ""; recentSpeech = ""; speechTiming = ""; remote.resetStats()
        feedback = "等待按键"; activity = "按一下，查看对应键位"
        status = "按下任意实体键，右侧会同步亮起"
    }
    func mark(_ code:ButtonCode) {
        counts[code,default:0] += 1
        received += 1
    }
    @Published var feedback = "等待按键"
    @Published var activity = "按一下，查看对应键位"
    @Published var latestCode:ButtonCode?
    private var heldKey:ButtonCode?
    private var releaseTask:Task<Void,Never>?
    func highlight(_ code:ButtonCode, source:String, down:Bool = true) {
        if down {
            releaseTask?.cancel()
            latestCode = code; lastButton = code; heldKey = code; lastSource = source
            feedback = source + "  " + code.label
            activity = liveMode || (basic && code.windowStep != nil) ? code.liveEffect : code.effect
        } else if heldKey == code {
            heldKey = nil
            releaseTask = Task { [weak self] in
                do { try await Task.sleep(for:.milliseconds(850)) } catch { return }
                self?.lastButton = nil
            }
        }
    }
    func onScreen(_ code:ButtonCode) {
        highlight(code,source:"屏幕")
        if basic { activity = assignment(code).title }
        if code == .mic {
            if basic && (testOnly || liveMode) { status = "请按住实体语音键说话，屏幕点击只预览键位" }
            else if recording == "遥控器" { remote.tryVoice(false) }
            else if remote.ready { remote.tryVoice(true) }
            else { status = "遥控器语音未连接。使用电脑收音请点左边的 Mac 麦克风" }
        } else if liveMode { status = "请切到目标应用，用实体遥控器操作" }
        else { press(code) }
        highlight(code,source:"屏幕",down:false)
    }
    func localPreview(_ code:ButtonCode, down:Bool) {
        guard !configuring, !remote.exclusive, testOnly else { return }
        highlight(code,source:"前台键盘",down:down)
        if code == .mic {
            if remote.ready { remote.tryVoice(down) } else { status = "只收到按键，遥控器语音还未连接" }
        } else if down { press(code) }
    }
    @Published var screen = ""
    @Published var launched = Set<UUID>()
    @Published var sheet = false
    @Published var pending = false
    @Published var testOnly = true
    @Published var recentSpeech = ""
    @Published var modeHelp = false
    var bringForward: () -> Void = {}
    private var audio = [Int16]()
    private var generation = UUID()
    private var activeTask:Task<Void,Never>?
    private var timeout:Task<Void,Never>?
    private var lastOK = Date.distantPast
    private var filled:Desktop.Field?
    private var staged: (id:UUID, text:String, pane:String?, date:Date)?
    static let storageKey = "targets.v1"
    private let scratch = Destination(name:"本机草稿",kind:.application,path:"")
    var hasTarget:Bool {
        destinations.indices.contains(selected) && (!basic || destinations[selected].kind == .application)
    }
    var target:Destination { hasTarget ? destinations[selected] : scratch }
    @Published var editingID:UUID?
    func changeTarget(editing:Bool) {
        guard !locked else { return }
        if editing && (!hasTarget || launched.contains(target.id)) { return }
        resetStage()
        editingID = editing ? target.id : nil
        sheet = true
    }
    func removeSelected() {
        guard !locked, hasTarget, !launched.contains(target.id) else { return }
        resetStage()
        drafts[target.id] = nil
        destinations.remove(at:selected)
        selected = min(selected,max(0,destinations.count-1))
        preferredIndex = nil
        screen = ""
        save()
        status = destinations.isEmpty ? "可添加桌面应用或命令行程序" : "已移除目标"
    }
    var draft:String {
        get { drafts[target.id] ?? "" }
        set {
            if newValue != drafts[target.id] { resetStage() }
            drafts[target.id] = newValue
        }
    }
    var locked: Bool { busy || !recording.isEmpty || sheet || configuring }
    var action:String {
        if testOnly { return "模拟确认" }
        return pending ? "确认回车" : "填入指令"
    }
    init(saved:Bool = true,budget:SpeechBudget? = nil) {
        persistent = saved
        speechBudget = budget ?? (saved ? SpeechBudget() : SpeechBudget(preview:.init(
            remainingSeconds:SpeechBudget.total,stopBefore:Int64.max,localOnly:false)))
        destinations = saved ? Catalog.savedTargets(UserDefaults.standard.data(forKey:Self.storageKey)) : []
        if saved {
            setup = .load()
            firstConnection = UserDefaults.standard.data(forKey:RemoteSetup.storage) == nil && !UserDefaults.standard.bool(forKey:"reconnect")
            if cloudSelected { Task { [weak self] in await self?.loadSpeechKey() } }
        }
        remote.target = setup.selected
        remote.acceptsNativeVoice = { [weak self] in
            guard let self else { return false }
            return !self.configuring && !self.sheet && self.nativeMic
        }
        remote.onLoss = { [weak self] in
            guard let self else { return }
            self.resetGestures()
            self.live.discardPreparation()
            self.live.search = nil
            self.live.navigationConsent = NavigationConsent()
            if self.live.codexActive { self.cancelRecognition() }
            if self.systemVoiceSlot != nil { self.finish(false) }
            self.live.pointer.stop()
        }
        remote.button = { [weak self] code, pressed in
            self?.physical(code,slot:code.slot,name:code.label,down:pressed)
        }
        remote.extraButton = { [weak self] key,pressed in
            self?.physical(nil,slot:key.slot,name:key.label,down:pressed)
        }
        remote.rawVoice = { [weak self] in
            self?.highlight(.mic,source:"蓝牙")
            self?.highlight(.mic,source:"蓝牙",down:false)
        }
        remote.allowsToggle = { [weak self] in self?.liveMode == true }
        remote.onLatch = { [weak self] in
            guard let self,self.liveMode,self.recording == "遥控器" else {return}
            self.status = "连续收音 · 再按语音键停止，返回键取消"
            self.showStreaming()
        }
        remote.voiceStart = { [weak self] in self?.begin("遥控器") ?? false }
        remote.samples = { [weak self] part in
            guard let self, self.recording == "遥控器" else { return }
            self.audio += part
            if self.liveMode,self.live.computerRecording,self.cloudStream != nil {
                self.live.preview.walk.pace.observe(part)
            }
            self.sendCloudSamples(part)
            if self.liveMode, self.dictationEngine == .apple {
                if self.transcript == nil { self.transcript = RemoteTranscript() }
                self.transcript?.append(part)
            }
            if self.audio.count % 1920 < part.count {
                let peak = part.lazy.map { abs(Double($0)) }.max() ?? 0
                self.peak = min(1, peak / 8600)
                self.activity = String(format:"收到 %.1f 秒音频",Double(self.audio.count) / 16000)
            }
        }
        remote.voiceEnd = { [weak self] keep in
            guard let self, self.recording == "遥控器" else { return }
            if self.audio.isEmpty { self.activity = "按键已到，未收到音频" }
            self.finish(keep)
        }
    }
    func save() {
        guard persistent else { return }
        UserDefaults.standard.set(try? JSONEncoder().encode(destinations),forKey:Self.storageKey)
    }
    func resetStage() {
        pending = false; staged = nil; filled = nil
    }
    func toggleMode() {
        guard !locked else { return }
        if testOnly && remote.listening && !remote.exclusive {
            status = "请先完成按键接管，防止原始回车误发。也可以在更多菜单断开后仅用鼠标。"; return
        }
        resetStage(); testOnly.toggle()
        status = testOnly ? "试按模式，不向任何应用发送" : "实控模式，按两次确认才提交"
    }
    func select(_ index:Int) {
        guard !locked, destinations.indices.contains(index) else { return }
        resetStage(); selected = index; screen = ""
        status = "已选 " + target.name + "，" + target.detail
    }
    func step(_ amount:Int) {
        guard !locked else { return }
        guard !destinations.isEmpty, !basic || !basicTargets.isEmpty else { status = "请先添加目标"; return }
        if basic {
            let list = basicTargets
            let pos = list.firstIndex(of:selected) ?? 0
            select(list[(pos+amount+list.count)%list.count])
            if !testOnly { showTarget() }
        } else { select((selected + amount + destinations.count) % destinations.count) }
    }
    func add(_ entry:Destination) {
        guard !entry.name.normalized.isEmpty else { return }
        var d = entry
        var suffix = 2
        while destinations.contains(where: { $0.id != d.id && $0.name.normalized == d.name.normalized }) {
            d.name = entry.name+" "+String(suffix); suffix += 1
        }
        let index = destinations.firstIndex(where: { $0.id == d.id }) ?? destinations.count
        guard !launched.contains(d.id) else { return }
        if index < destinations.count { destinations[index] = d } else { destinations.append(d) }
        save()
        editingID = nil
        sheet = false; select(index)
    }
    func chooseDirectory() {
        guard !locked, hasTarget, target.kind == .cli, !launched.contains(target.id) else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false
        panel.canCreateDirectories = false; panel.prompt = "使用此项目"
        busy = true
        defer { busy = false }
        if panel.runModal() == .OK, let value = panel.url?.path {
            resetStage(); destinations[selected].directory = value; save()
            status = "已绑定 " + value
        }
    }
    func clear() {
        guard !busy else { return }
        if !recording.isEmpty {
            if recording == "遥控器" { remote.closeMic(false) } else { finish(false) }
            return
        }
        if pending {
            resetStage(); status = "已取消确认。写入其他窗口的文字请在原处检查"
        } else {
            draft = ""; status = "已清空本地草稿"
        }
    }
    func speak() {
        let phrase = draft.trimmed.isEmpty ? target.detail : draft
        reader.stopSpeaking(at:.immediate)
        let line = AVSpeechUtterance(string:target.name + "，" + phrase)
        line.voice = AVSpeechSynthesisVoice(language:"zh-CN")
        reader.speak(line)
    }
    func interpret(_ words:String,released:TimeInterval? = nil) {
        recentSpeech = words
        if basic && testOnly {
            heard = words; status = "收音成功，试按模式不会发送"
            return
        }
        if liveMode {
            if live.computerRecording { operateWindow(words,released:released); return }
            receiveLive(words, action:DictationRoute.classify(words,editing:live.capture?.editing == true,polish:shouldProofread,targets:basicTargets.map { destinations[$0].name }))
            return
        }
        let choices = basic ? basicTargets.map { destinations[$0] } : destinations
        switch Intent.parse(words,choices:choices) {
        case .select(let id):
            if let index = destinations.firstIndex(where: { $0.id == id }) { select(index); if basic && !testOnly { showTarget() } }
        case .step(let count): step(count)
        case .show: showTarget()
        case .clear: clear()
        case .read: speak()
        case .draft(let phrase):
            draft = draft.trimmed.isEmpty ? phrase : draft + " " + phrase
            status = "已记录到 " + target.name + "，尚未发送"
        }
    }
    func prepare() {
        guard !preparing else { return }
        preparing = true
        Task {
            defer { preparing = false }
            do { try await Voice.prepare(); systemReady = true; status = "中文语音已就绪" }
            catch { status = error.localizedDescription }
        }
    }
    func begin(_ source:String) -> Bool {
        guard !locked, NSApp?.modalWindow == nil else { return false }
        live.dismissPicker()
        guard systemReady || comparisonActive || (basic && (testOnly || liveMode) && chosen != .apple) else { status = "请先准备中文语音模型"; return false }
        reader.stopSpeaking(at:.immediate)
        resetStage()
        if testOnly && basic { heard = "" }
        meter = SpeechMeter()
        stoppedForBudget = false
        if comparisonActive {
            if let reason = speechBudget.stopReason() { disarmCloud(); status = reason; return false }
            guard source == "遥控器",nativeMic else { status = "豆包对比只使用遥控器话筒"; return false }
            guard cloudArmed,let key = nextKey else { status = "请先填写语音 API Key 并点「仅测一次」"; return false }
            disarmCloud()
            cloudStream = DoubaoStream(channel:DoubaoSocket(key:key))
            resetComparison()
        }
        recording = source; status = source + "收音中，松开语音键结束"
        speechTiming = ""
        audio = []; peak = 0
        if liveMode { beginLive(); startLiveStreamIfNeeded() }
        if source == "Mac" {
            do { try mic.start() }
            catch { status = error.localizedDescription; recording = ""; if liveMode { endLive(status,error:true) }; return false }
            status = "Mac 收音中，再点一次结束"
            timeout = Task { [weak self] in
                do { try await Task.sleep(for:.seconds(VoiceSession.maxSeconds)) } catch { return }
                self?.finish(true,limit:true)
            }
        }
        return true
    }
    func computerVoice() {
        if recording == "Mac" { finish(true); return }
        guard !locked else { return }
        busy = true
        Task {
            let granted = await AVCaptureDevice.requestAccess(for:.audio)
            busy = false
            if granted { _ = begin("Mac") } else { status = "请在隐私与安全性中允许麦克风访问" }
        }
    }
    func finish(_ keep:Bool,limit:Bool = false) {
        guard !recording.isEmpty else { return }
        updateStreamingFocus()
        let lastPreview = live.preview.text
        let session = live.sessionFocus
        let tools = keep && liveMode && live.computerRecording ? live.preview.releaseTools() : nil
        let walk = keep && liveMode && live.computerRecording ? live.preview.handoff() : nil
        live.preview.reset()
        timeout?.cancel()
        let local = recording == "Mac"
        systemVoiceSlot = nil
        let endedAt = ProcessInfo.processInfo.systemUptime
        // A short utterance can finish between polls. Resolve the original
        // window once more before selecting the recognizer, never after release.
        if let retry = live.focusRetry {
            retry.cancel(); live.focusRetry = nil
            if keep, local || (!audio.isEmpty && remote.lastEnd != .disconnected) { refreshDictationFocus() }
        }
        let cloud = cloudStream
        cloudStream = nil
        let array = local ? mic.end() : audio
        let rate = local ? mic.rate : 16000
        let reason:VoiceSession.End? = local ? (limit ? .limit : nil) : remote.lastEnd
        let sessionLength = local ? Double(array.count)/rate : remote.lastDuration
        // A final, already debited second may still be in use when the available
        // allowance reaches zero. Only that session may drain, never a new one.
        let engine:SpeechEngine = cloud != nil && liveMode && !stoppedForBudget
            ? .doubao : dictationEngine
        let failedLatch = !local && remote.lastLatchFailed && array.count < Int(rate*0.4)
        if keep && !failedLatch && !stoppedForBudget && !array.isEmpty && (comparisonActive || engine == .doubao) { cloud?.finish() }
        else { cloud?.cancel() }
        if engine != .apple || comparisonActive { transcript?.cancel(); transcript = nil }
        let stream = transcript
        transcript = nil
        if keep && array.count > Int(rate * 0.15) { stream?.finish() } else { stream?.cancel() }
        recording = ""; peak = 0; audio = []
        if failedLatch {
            tools?.cancel()
            status = "遥控器松手后停麦，已切回按住说话"
            if liveMode {endLive(status,error:true)}
            return
        }
        guard keep else {
            status = "录音已取消"
            if liveMode { endLive(status) }
            return
        }
        if reason?.incomplete == true || array.isEmpty {tools?.cancel()}
        if !local {
            if !array.isEmpty && counts[.mic] == nil && lastSource == "蓝牙" { mark(.mic) }
            activity = array.isEmpty ? "没有收到音频" : String(format:"收到 %.2f 秒音频",Double(array.count)/16000)
            guard !array.isEmpty else {
                status = remote.emptyVoice.isEmpty ? "遥控器没有传回音频" : remote.emptyVoice
                if liveMode { endLive(status) }
                return
            }
        }
        busy = true
        let id = target.id, stamp = UUID()
        generation = stamp
        if comparisonActive {
            compareRecording(array,rate:rate,local:local,reason:reason,stamp:stamp,cloud:cloud,
                             released:local ? endedAt : (remote.releaseAt ?? endedAt))
            return
        }
        status = engine.rawValue + " 识别中"
        let released = local ? endedAt : (remote.releaseAt ?? endedAt)
        if liveMode {
            if reason == .disconnected { live.stop() }
            if let reason, reason.incomplete {
                live.hud.show(reason.rawValue + "，正在保留已收到的语音",icon:"exclamationmark.circle",seconds:5)
            } else if engine == .doubao, !lastPreview.isEmpty, !live.switched {
                live.hud.showStream(cloud?.mode == .smart ? "正在整理" : "正在识别",
                                    text:lastPreview,latched:false,seconds:12)
            } else { live.hud.show("正在识别",icon:"waveform",seconds:10) }
        }
        activeTask = Task {
            defer {tools?.cancel();session?.cancel()}
            do {
                let words:String
                var recognizer = "Apple"
                var edited:String?
                if engine == .doubao {
                    let result = try await DoubaoStream.dictate(cloud,samples:array)
                    words = result.text
                    edited = result.edited
                    if result.engine != .doubao { recognizer = "豆包不可用，回退 SenseVoice" }
                    else if cloud?.mode == .smart {
                        recognizer = edited == nil ? "豆包 2.5 · 整理不完整，保留原稿" : "豆包 2.5 · 智能整理"
                    } else { recognizer = "豆包 2.5" }
                } else if engine == .sense || engine == .custom || (!systemReady && senseInstalled) {
                    let external = engine == .custom ? setup.localModel : nil
                    words = try await SenseVoice.transcribe(array,frequency:rate,model:external)
                    recognizer = external?.title ?? "SenseVoice"
                } else if let stream, array.count > Int(rate * 0.15) {
                    do { words = try await stream.result() }
                    catch {
                        try Task.checkCancellation()
                        guard stamp == generation else { return }
                        words = try await Voice.transcribe(array,frequency:rate)
                    }
                } else {
                    words = try await Voice.transcribe(array,frequency:rate)
                }
                guard stamp == generation else { return }
                if liveMode || testOnly {
                    speechTiming = String(format:"%@ %.1f 秒 · %@ %d 字 / %.2f 秒",local ? "系统麦克风" : "遥控器",Double(array.count)/rate,recognizer,words.count,
                                          ProcessInfo.processInfo.systemUptime - released)
                    if stoppedForBudget { speechTiming += " · 已切回本机" }
                    if let reason {
                        speechTiming += "  ·  " + reason.rawValue
                        if sessionLength - Double(array.count)/rate > 1.0 {
                            speechTiming += String(format:"（历时 %.1f 秒）",sessionLength)
                        }
                    }
                }
                if liveMode, !live.computerRecording,
                   let request = DraftRevision.parse(words,selected:live.capture?.marked != nil) {
                    recentSpeech = words; liveResult = words; originalSpeech = ""
                    guard reason?.incomplete != true else {throw Notice("录音不完整，未改动草稿")}
                    guard !live.switched,let focus = live.capture,live.origin == focus.app.processIdentifier
                    else {throw LiveFocus.changed}
                    live.forgetEdit()
                    let (after,old) = try await focus.revise(request)
                    guard stamp == generation else {return}
                    busy = false
                    let message = "已把「" + old + "」改成「" + request.replacement + "」"
                    liveResult = request.replacement
                    live.hud.showRevision(original:old,final:request.replacement)
                    endLive(message)
                    _ = prepareCenterSend(after,source:message)
                    return
                }
                if let session, liveMode, !live.computerRecording {
                    recentSpeech = words; liveResult = words; originalSpeech = ""
                    let focus = try await session.value
                    guard stamp == generation else {return}
                    guard !live.switched,live.capture?.sameWindow(focus) == true,
                          let field = focus.caret?.field,focus.sessionField(field) else {throw LiveFocus.changed}
                    _ = try focus.checkCaret()
                    live.sessionFocus = nil
                    live.capture = focus
                    busy = false
                    let cut = reason?.incomplete == true
                    let action = Self.sessionAction(words,edited:cut ? nil : edited,polish:shouldProofread)
                    if case .type(let text) = action,text != words {
                        live.hud.showRevision(original:words,final:text)
                    }
                    receiveLive(words,action:cut ? .type(words) : action,interruption:cut ? reason : nil)
                    if case .type(let text) = action,text != words,!cut {originalSpeech = words}
                    return
                }
                if liveMode,live.computerRecording,reason?.incomplete != true,tools != nil || setup.modelPolicy == .tools {
                    recentSpeech = words; originalSpeech = ""; liveResult = words
                    guard let tools else {throw Notice("模型直接操作需要遥控器和已配置的模型服务")}
                    live.codexActive = true
                    defer { if generation == stamp {live.resetCodex()} }
                    let result = try await tools.finish(words,controller:self)
                    guard generation == stamp else {return}
                    let elapsed = ProcessInfo.processInfo.systemUptime - released
                    speechTiming += String(format:" · 模型 %d 次 · 松开后 %.2f 秒",tools.calls,elapsed)
                    CodexComputer.log.notice("computer tools finished calls=\(tools.calls,privacy:.public) steps=\(tools.completed.count,privacy:.public) release_ms=\(Int(elapsed * 1000),privacy:.public)")
                    busy = false
                    endLive(result)
                    return
                }
                if let walk, liveMode, live.computerRecording, reason?.incomplete != true {
                    try await finishWalk(walk,words:words)
                    if generation == stamp {busy = false}
                    return
                }
                if liveMode, reason?.incomplete != true, !live.computerRecording {
                    // Only raw speech may request a Mac action. Edited output is
                    // literal dictation, never fed back into the command parser.
                    if let edited, live.capture?.caret != nil,
                       let action = DictationRoute.smart(original:words,edited:edited) {
                        busy = false
                        if case .type(let text) = action, text != words {
                            speechTiming += " · 整理后 \(text.count) 字"
                            if !live.switched { live.hud.showRevision(original:words,final:text) }
                        }
                        receiveLive(words,action:action)
                        if case .type(let text) = action, text != words { originalSpeech = words }
                        return
                    }
                    if shouldProofread, let base = proofreadingInput(words) {
                        busy = false
                        if base != words { speechTiming += " · 快速纠错后 \(base.count) 字" }
                        receiveLive(words,action:.type(base))
                        if base != words { originalSpeech = words }
                        return
                    }
                }
                busy = false
                if let reason, reason.incomplete {
                    // A truncated command may be missing a negation or other important words.
                    recentSpeech = words
                    if liveMode {
                        originalSpeech = ""; liveResult = words
                        if !live.computerRecording, reason != .disconnected, live.capture?.caret != nil {
                            receiveLive(words,action:.type(words),interruption:reason)
                        } else { endLive(reason.rawValue + "，已保留收到的文字，未执行",error:true) }
                    } else {
                        heard = words
                        status = reason.rawValue + "，已保留识别结果，未执行"
                    }
                    return
                }
                if liveMode || id == target.id { interpret(words,released:released) }
            } catch {
                guard stamp == generation else { return }
                busy = false; status = error.localizedDescription
                if liveMode { endLive(status) }
            }
        }
    }
    private func proofreadingInput(_ words:String) -> String? {
        let chat = live.capture?.app.bundleIdentifier.map { id in basicTargets.contains { destinations[$0].appID == id } } ?? false
        let context = Proofreader.Context(assistant:chat,previous:live.precedingDictation(),lexicon:PersonalWords(setup.dictionary))
        return Proofreader.candidate(words,editing:live.capture?.caret != nil,context:context)
    }
    func startComputerTask(origin:LiveFocus?,target:String,command:ScreenCommand? = nil,released:TimeInterval? = nil) {
        guard !locked, setup.computerMode != .local || command?.appearance != nil ||
            (setup.useMacWork && command != nil), liveMode, remote.exclusive else { return }
        let stamp = UUID()
        generation = stamp
        // A named local task may intentionally bring another app forward.
        live.origin = setup.computerMode == .local && command != nil ? nil : origin?.app.processIdentifier
        live.codexActive = true
        busy = true
        let mode = setup.computerMode
        activeTask = Task {
            var failure:String?
            do {
                let result = try await runComputer(origin:origin,target:target,mode:mode,command:command)
                guard generation == stamp else { return }
                status = result
                live.hud.show(result,icon:"desktopcomputer",seconds:5)
            } catch {
                guard generation == stamp else { return }
                failure = error.localizedDescription
                endLive(error.localizedDescription,error:true)
            }
            if let released {
                let elapsed = ProcessInfo.processInfo.systemUptime - released
                speechTiming += String(format:" · 松开后 %.2f 秒",elapsed)
                CodexComputer.log.notice("finished release_ms=\(Int(elapsed * 1000)) failed=\(failure != nil)")
            }
            if let failure { speechTiming += " · 未完成 · " + String(failure.prefix(46)) }
            live.resetCodex()
            live.origin = nil
            busy = false
            activeTask = nil
            syncComputerPreparation()
        }
    }
    func cancelRecognition() {
        guard liveMode && busy && (live.origin != nil || live.codexActive) else { return }
        generation = UUID(); activeTask?.cancel(); busy = false
        let wasCodex = live.codexActive
        if wasCodex { live.navigationConsent = NavigationConsent() }
        live.resetCodex()
        endLive(wasCodex ? "已停止 Computer Use，请核对当前窗口" : "已取消识别")
    }
    func press(_ code: ButtonCode) {
        guard !sheet, NSApp?.modalWindow == nil else { return }
        lastButton = code
        if liveMode, !locked, live.computerArmed { liveKey(code); return }
        if basic, !testOnly, !locked, handlePicker(code) { return }
        if liveMode { liveKey(code); return }
        if comparisonActive {
            if code == .back { stopComparison() }
            else if code == .home { bringForward() }
            else if code == .mic && nativeMic && !remote.ready { status = "等待遥控器语音连接" }
            return
        }
        if basic && testOnly {
            if code == .back && !recording.isEmpty { clear() }
            else if code == .mic && nativeMic && !remote.ready { status = "只收到语音键，语音通道未连接" }
            else if !locked && code != .mic { status = "已收到" + code.label + "，试按不执行操作" }
            return
        }
        if code == .back { clear(); return }
        guard !locked else { return }
        switch code {
        case .mic, .alternateMic: if !remote.ready { status = "请先连接遥控器语音" }
        case .left,.right:
            if basic { switchWindow(code) } else { step(code == .left ? -1 : 1) }
        case .minus: step(-1)
        case .plus: step(1)
        case .center: confirm()
        case .up: shortcut("请汇总当前进展、阻塞点和下一步。")
        case .down: shortcut("请继续当前任务，完成后告诉我验证结果。")
        case .home: bringForward()
        case .menu: speak()
        case .tv: showTarget()
        case .power: status = "电源键未分配"
        case .back: break
        }
    }
    func shortcut(_ line:String) {
        guard draft.trimmed.isEmpty else { status = "已保留草稿，清空后再用快捷指令"; return }
        draft = line; status = "已填入常用指令，尚未发送"
    }
    func run(_ job:@escaping @MainActor () async throws -> Void) {
        guard !locked else { return }
        busy = true
        Task {
            defer { busy = false }
            do { try await job() }
            catch { status = error.localizedDescription; resetStage() }
        }
    }
    func showTarget() {
        guard !locked else { return }
        guard hasTarget else { status = "请先添加目标"; return }
        if testOnly { status = "试按模式，目标为 " + target.name; return }
        resetStage()
        if target.kind == .cli && target.directory.isEmpty { chooseDirectory(); return }
        let dest = target
        run {
            if dest.kind == .cli {
                try await self.terminals.start(dest)
                self.launched.insert(dest.id)
                self.status = "先核对终端是否在等待指令"
            } else {
                _ = try await Desktop.open(dest)
                self.status = "已打开 " + dest.name + "，请确认会话"
            }
        }
    }
    func poll() async {
        let id = target.id
        while !Task.isCancelled && launched.contains(id) && target.id == id {
            do {
                let view = try await terminals.screen(id)
                if !Task.isCancelled && target.id == id && launched.contains(id) { screen = view }
            } catch {
                if !Task.isCancelled && target.id == id && launched.contains(id) {
                    launched.remove(id); resetStage(); screen = ""; status = "CLI 已退出，可重新打开"
                }
                return
            }
            try? await Task.sleep(for:.milliseconds(950))
        }
    }
    func writeClipboard(_ text:String) {
        guard !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text,forType:.string)
        status = "已复制"
    }
    func confirm() {
        guard !locked, Date().timeIntervalSince(lastOK) > 0.45 else { return }
        guard hasTarget else { status = "未选择目标，草稿仅保留在本机"; return }
        lastOK = Date()
        let text = draft.trimmed, dest = target
        guard !text.isEmpty else { status = "草稿为空，未发送"; return }
        guard !testOnly else { status = "模拟确认成功，未向 " + dest.name + " 发送"; return }
        if let stage = staged {
            guard stage.id == dest.id, stage.text == text, Date().timeIntervalSince(stage.date) < 45 else {
                resetStage(); status = "确认超时或目标变化，未发送"; return
            }
            let field = filled
            resetStage()
            run {
                switch dest.kind {
                case .application:
                    guard let field else { throw Notice("请重新核对输入框") }
                    let result = try await Desktop.confirm(field,sendKey:dest.sendKey ?? .automatic)
                    self.status = result
                case .cli:
                    guard let pane = stage.pane else { throw Notice("请重新核对终端") }
                    try await self.terminals.confirm(dest.id,pane:pane,text:text)
                    self.status = "已向专用终端按回车，请核对结果"
                }
                self.draft = ""
            }
            return
        }
        run {
            var pane:String?
            switch dest.kind {
            case .application:
                self.filled = try await Desktop.insert(dest,text:text)
                self.status = "请核对目标对话，再按确认发送"
            case .cli:
                guard self.launched.contains(dest.id) else { throw Notice("请先打开 CLI 并确认终端处于对话输入状态") }
                pane = try await self.terminals.fill(dest.id,text:text)
                self.status = "请在终端预览中核对，再按确认回车"
            }
            self.staged = (dest.id,text,pane,Date())
            self.pending = true
        }
    }
    func shutdown() async {
        mcp.stop()
        disarmCloud()
        cloudStream?.cancel(); cloudStream = nil
        if comparisonActive && !recording.isEmpty { finish(false) }
        let computer = live.codexActive ? activeTask : nil
        let preparation = live.discardPreparation()
        live.stop()
        transcript?.cancel(); transcript = nil
        generation = UUID(); activeTask?.cancel(); timeout?.cancel()
        modelTask?.cancel()
        remote.disable(); mic.end(); reader.stopSpeaking(at:.immediate)
        await computer?.value
        await preparation?.value
        await terminals.shutdown()
    }
}
