import AppKit

/// The optional grant is bound to one installed app and this controller session.
/// It cannot be used to authorize screen uploads, text entry or other tools.
struct NavigationConsent {
    struct App:Hashable,Codable {
        let bundle:String
        let path:String
        @MainActor static func installed(_ id:String) -> Self? {
            guard id != Bundle.main.bundleIdentifier, id.contains("."), id.count <= 150,
                  id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || ".-_".contains($0)) }),
                  LiveFocus.safeApplication(id),
                  let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier:id),
                  url.pathExtension == "app", Bundle(url:url)?.bundleIdentifier == id else { return nil }
            let path = url.resolvingSymlinksInPath().path
            guard NSRunningApplication.runningApplications(withBundleIdentifier:id).allSatisfy({
                $0.isTerminated || $0.bundleURL?.resolvingSymlinksInPath().path == path
            }) else { return nil }
            return Self(bundle:id,path:path)
        }
        var name:String {
            switch bundle {
            case "com.apple.systempreferences": "系统设置"
            case "com.apple.finder": "访达"
            default: (FileManager.default.displayName(atPath:path) as NSString).deletingPathExtension
            }
        }
    }
    private var grant:(app:App,until:ContinuousClock.Instant)?
    private var pressed:(slot:String,start:ContinuousClock.Instant)?
    var offered:App?
    mutating func begin(_ slot:String,now:ContinuousClock.Instant = .now) {
        guard offered != nil, pressed == nil else { return }
        pressed = (slot,now)
    }
    mutating func release(_ slot:String,now:ContinuousClock.Instant = .now) -> Bool {
        guard let pressed, pressed.slot == slot, let offered else { return false }
        self.pressed = nil
        let held = pressed.start.duration(to:now)
        if held >= .seconds(1) && held < .seconds(6) {
            grant = (offered,now.advanced(by:.seconds(600)))
        }
        return true
    }
    func permits(_ app:App,now:ContinuousClock.Instant = .now) -> Bool {
        guard let grant else { return false }
        return grant.app == app && now < grant.until
    }
    mutating func endPrompt() { offered = nil; pressed = nil }
}

@MainActor final class LiveSession {
    enum Confirmation {
        case message(LiveFocus,SpokenDraft)
        case answer(AnswerOptions.Pending)
        case button(LiveFocus,LiveFocus.ButtonTarget)
        case send(LiveFocus)
        case resume(LiveFocus.Remainder)
    }
    let hud = VoiceHUD()
    let nativeCursor = NativeCursor()
    let preview = LivePreview()
    let toolbarRecall = ToolbarRecall()
    let pointer = RemotePointer()
    let windows = WindowSwitch()
    var picker:RemotePicker?
    var navigation:LiveFocus?
    var arrowWindow:LiveFocus?
    var arrowExpires = Date.distantPast
    var searchDraft:SpokenDraft?
    var search:(context:SearchNavigation,until:Date)? {
        didSet {if search == nil {searchDraft = nil}}
    }
    var pickerExpiry:Task<Void,Never>?
    func dismissPicker() {
        arrowWindow = nil
        pickerExpiry?.cancel()
        if picker != nil || navigation != nil || pointer.active {
            pointer.stop(); picker = nil; navigation = nil; hud.hide()
        }
    }
    var computerDeadline = Date.distantPast
    var computerTimer:Task<Void,Never>?
    var computerArmed:Bool { Date() < computerDeadline }
    var computerRecording = false
    var navigationConsent = NavigationConsent()
    var codexActive = false
    var codexWaiting = false
    var codexAllowed = false
    private var promptID:UUID?
    func beginApproval() -> UUID {
        let id = UUID()
        promptID = id; codexWaiting = true; codexAllowed = false
        return id
    }
    func answerApproval(_ id:UUID,allow:Bool) {
        guard codexActive, codexWaiting, promptID == id else { return }
        codexAllowed = allow; codexWaiting = false
        promptID = nil
    }
    func resetCodex() {
        navigationConsent.endPrompt()
        promptID = nil
        codexActive = false; codexWaiting = false; codexAllowed = false
    }
    // An unused connection belongs to the remote, never to a dictation or
    // an armed command. Only a matching Codex route may consume it, once.
    private(set) var prepared:CodexComputer?
    private var releasePreparation:Task<Void,Never>?
    private var cleanup:Task<Void,Never>?
    func prepareComputer(_ mode:ComputerMode, idle:Duration = .seconds(300),cli:URL? = CodexComputer.executable) {
        guard mode.flexible else { discardPreparation(); return }
        if prepared?.canServe(mode) != true {
            discardPreparation()
            let client = CodexComputer(screen:true,cli:cli)
            prepared = client
            client.prewarm()
        }
        releasePreparation?.cancel()
        let client = prepared
        releasePreparation = Task { [weak self,weak client] in
            do { try await Task.sleep(for:idle) } catch { return }
            guard let self, let client, self.prepared === client else { return }
            self.discardPreparation()
        }
    }
    private func detachPreparation() -> CodexComputer? {
        releasePreparation?.cancel(); releasePreparation = nil
        defer { prepared = nil }
        return prepared
    }
    func takePreparation(for mode:ComputerMode) -> CodexComputer? {
        guard prepared?.canServe(mode) == true else { discardPreparation(); return nil }
        return detachPreparation()
    }
    @discardableResult func discardPreparation() -> Task<Void,Never>? {
        guard let client = detachPreparation() else { return cleanup }
        let previous = cleanup
        cleanup = Task { await client.discard(); await previous?.value }
        return cleanup
    }
    func disarmComputer() {
        computerTimer?.cancel(); computerTimer = nil; computerDeadline = .distantPast
    }
    var capture:LiveFocus?
    var sessionFocus:Task<LiveFocus,Error>?
    var focusRetry:Task<Void,Never>?
    var origin:pid_t?
    var switched = false
    // Wait through Electron's delayed accessibility activation. Once an
    // editor is identified, never substitute another one for this recording.
    static let focusDelays = [60,100,170,270,350,450,450,320,360]
    func observeFocus(_ candidate:LiveFocus?) {
        guard !switched, !computerRecording, capture?.caret == nil, capture?.marked == nil, let candidate else { return }
        guard candidate.app.processIdentifier == origin,
              capture?.sameWindow(candidate) != false else { switched = true; return }
        if let field = capture?.field {
            guard let next = candidate.field else { return }
            guard CFEqual(field,next) else { switched = true; return }
        }
        capture = candidate
    }
    var lastEdit:LiveFocus.Edit?
    private var lastDictation = ""
    func precedingDictation() -> String {
        guard let edit = lastEdit, let capture, capture.sameWindow(edit.after),
              Date().timeIntervalSince(edit.time) < 90, let c = capture.caret,
              edit.after.caret?.same(c) == true else { return "" }
        return lastDictation
    }
    var confirm:Confirmation?
    var expires = Date.distantPast
    var cleared:(blank:LiveFocus,text:String,until:Date)?
    var clearTimer:Task<Void,Never>?
    var lastBack = -Double.infinity
    func forgetClear() {
        clearTimer?.cancel(); clearTimer = nil; cleared = nil
    }
    var lastCenter = -Double.infinity
    var expireTask:Task<Void,Never>?
    var forgetTask:Task<Void,Never>?
    func forgetEdit() {
        forgetTask?.cancel(); lastEdit = nil; lastDictation = ""
    }
    func remember(_ edit:LiveFocus.Edit,dictation:String = "") {
        forgetEdit(); lastEdit = edit; lastDictation = String(dictation.suffix(80))
        forgetTask = Task { [weak self] in
            do { try await Task.sleep(for:.seconds(90)) } catch { return }
            self?.lastEdit = nil; self?.lastDictation = ""
        }
    }
    func cancelPrompt() {
        expireTask?.cancel(); confirm = nil; expires = .distantPast
    }
    func stop() {
        nativeCursor.hide()
        sessionFocus?.cancel(); sessionFocus = nil
        preview.reset()
        search = nil
        focusRetry?.cancel(); focusRetry = nil
        discardPreparation()
        disarmComputer(); computerRecording = false; resetCodex()
        navigationConsent = NavigationConsent()
        windows.reset()
        dismissPicker()
        capture = nil; origin = nil; switched = false
        cancelPrompt(); forgetEdit(); forgetClear(); hud.hide()
    }
}

extension Controller {
    func updateForeground() {
        gestures.reset(); repeater?.cancel(); repeatSlot = nil
        if !live.pointer.active { live.dismissPicker() }
        guard liveMode else { return }
        let app = NSWorkspace.shared.frontmostApplication
        updateStreamingFocus()
        if live.cleared?.blank.app.processIdentifier != app?.processIdentifier { live.forgetClear() }
        if let pid = live.origin, pid != app?.processIdentifier,
           !(live.codexActive && setup.computerMode.flexible) {
            live.switched = true
            if live.codexActive { cancelRecognition() }
        }
        if live.confirm != nil { live.cancelPrompt(); live.hud.hide(); status = "已切换应用，取消待确认操作" }
        if live.lastEdit?.after.app.processIdentifier != app?.processIdentifier { live.forgetEdit() }
        guard let app, app.processIdentifier != ProcessInfo.processInfo.processIdentifier else {
            frontName = ""; frontPath = ""; return
        }
        frontPath = app.bundleURL?.path ?? ""
        let idx = basicTargets.first { destinations[$0].appID == app.bundleIdentifier && app.bundleIdentifier != nil }
        if let idx { selected = idx }
        frontName = idx.map { destinations[$0].name } ?? app.localizedName ?? "当前应用"
    }
    func beginLive() {
        live.sessionFocus?.cancel(); live.sessionFocus = nil
        live.preview.reset()
        live.search = nil
        live.focusRetry?.cancel(); live.focusRetry = nil
        live.cancelPrompt()
        updateForeground()
        live.forgetClear()
        live.computerRecording = live.computerArmed
        live.disarmComputer()
        live.origin = NSWorkspace.shared.frontmostApplication?.processIdentifier
        live.switched = false
        recentSpeech = ""
        if live.computerRecording {
            live.capture = LiveFocus.capture(readText:false)
            if setup.modelPolicy == .tools,let service = setup.commandService,recording == "遥控器" {
                let tools = ToolSession(service)
                live.preview.tools = tools
                if setup.allowsNavigation(ComposerSubmission.bundle,mode:.local) {
                    tools.chat = ToolSession.currentChat(live.capture)
                }
            }
            let target = setup.computerMode.flexible ? "控制电脑" : (live.capture?.name ?? "当前窗口")
            live.hud.show(target + " · 正在听",icon:"mic.fill",seconds:VoiceSession.maxSeconds+1)
            return
        }
        live.hud.show(frontName.isEmpty ? "正在听，请说话" : frontName + "  ·  正在听",icon:"mic.fill",seconds:VoiceSession.maxSeconds+1)
        live.capture = LiveFocus.capture(includingSelection:true)
        if live.capture?.marked != nil {return}
        if setup.focusAgentSession == true,recording == "遥控器",let origin = live.capture,
           LiveFocus.sessionHost(origin.app.bundleIdentifier),
           origin.field == nil || origin.field.map(origin.sessionField) == true {
            // Locate the current composer in parallel with speech. Never start
            // a new chat, switch windows or redirect text to an unrelated field.
            live.sessionFocus = Task {
                try Task.checkCancellation()
                if origin.caret != nil {return origin}
                let focus = try await origin.focusInput(sessionOnly:true)
                guard let field = focus.caret?.field,focus.sessionField(field),
                      origin.sameWindow(focus),origin.field == nil || origin.field == field else {throw LiveFocus.changed}
                return focus
            }
            return
        }
        if live.capture?.caret == nil, let pid = live.origin, pid != ProcessInfo.processInfo.processIdentifier {
            live.focusRetry = Task { [weak self] in
                for delay in LiveSession.focusDelays {
                    do { try await Task.sleep(for:.milliseconds(delay)) } catch { return }
                    guard !Task.isCancelled, let self, self.live.origin == pid else { return }
                    self.refreshDictationFocus()
                    if self.live.switched || self.live.capture?.caret != nil { break }
                }
                self?.live.focusRetry = nil
            }
        }
    }
    func refreshDictationFocus() {
        guard liveMode, !recording.isEmpty, !live.computerRecording, !live.switched,
              live.capture?.caret == nil, let pid = live.origin else { return }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else {
            live.switched = true; return
        }
        live.observeFocus(LiveFocus.capture())
        if live.capture?.caret != nil { startLiveStreamIfNeeded() }
    }
    func endLive(_ result:String, error:Bool = false) {
        live.sessionFocus?.cancel(); live.sessionFocus = nil
        live.focusRetry?.cancel(); live.focusRetry = nil
        live.computerRecording = false
        live.origin = nil; live.capture = nil
        status = result
        live.hud.show(result,icon:error ? "exclamationmark.circle" : "checkmark.circle.fill",seconds:error ? 4 : 2)
    }
    func require(_ action:LiveSession.Confirmation, _ message:String, sendHint:String? = nil) {
        live.cancelPrompt()
        live.confirm = action
        let seconds = sendHint == nil ? 12 : 90
        live.expires = Date().addingTimeInterval(Double(seconds))
        status = message + "  ·  " + (sendHint ?? "中键确认，返回取消").replacingOccurrences(of:"返回",with:backKeyName).replacingOccurrences(of:"中键",with:confirmKeyName)
        live.hud.show(status,icon:"hand.tap",seconds:sendHint == nil ? 12 : 4)
        live.expireTask = Task { [weak self] in
            do { try await Task.sleep(for:.seconds(seconds)) } catch { return }
            guard let self, self.live.confirm != nil else { return }
            self.live.cancelPrompt(); self.status = "操作已过期，未执行"
        }
    }
    func sendKey(for app:NSRunningApplication) -> SendKey {
        guard let id = app.bundleIdentifier else { return .automatic }
        let matches = basicTargets.filter { destinations[$0].appID == id }
        guard matches.count == 1 else { return .automatic }
        return destinations[matches[0]].sendKey ?? .automatic
    }
    func canSubmit(_ focus:LiveFocus) -> Bool {
        guard let id = focus.app.bundleIdentifier, focus.isComposer, let field = focus.caret?.field else { return false }
        if focus.isCodexComposer || (id == LiveFocus.teliorAgent && focus.sessionField(field)) ||
            basicTargets.contains(where:{ destinations[$0].appID == id }) { return true }
        let buttons = Desktop.composerControls(field).map(\.1)
        if !buttons.isEmpty { return ComposerAction.choose(buttons) != nil }
        return Desktop.detectedKeys(field:field,app:focus.app).count == 1
    }
    func prepareCenterSend(_ focus:LiveFocus,source:String) -> Bool {
        guard liveMode, remote.exclusive, Desktop.foreground(focus.app), canSubmit(focus),
              let caret = focus.caret else { return false }
        guard confirmKeyName != "未分配" else { return false }
        let hint = caret.text.trimmed.isEmpty ? "输入后按中键发送" : "中键发送整段，返回清空"
        require(.send(focus),source,sendHint:hint)
        return true
    }
    private func submitComposer(_ saved:LiveFocus) async throws -> String {
        guard liveMode, remote.exclusive, lastSource == "实体", let before = saved.caret,
              let current = LiveFocus.capture(), current.sameWindow(saved), let after = current.caret,
              CFEqual(before.field,after.field), canSubmit(current) else {
            throw Notice("对话框已变，未发送")
        }
        switch CenterSubmission.decide(initial:before.text,current:after.text) {
        case .empty:
            _ = prepareCenterSend(current,source:"输入框为空")
            return ""
        case .review:
            _ = prepareCenterSend(current,source:"内容已变，请核对")
            return ""
        case .send:
            let result = try await Desktop.submitText(field:after.field,app:current.app,sendKey:sendKey(for:current.app)) { _ = try current.checkCaret() }
            live.forgetEdit()
            return result
        }
    }
    func performLive(_ job:@escaping @MainActor () async throws -> String) {
        guard !locked else { return }
        busy = true
        Task {
            defer { busy = false }
            do { let result = try await job(); if !result.isEmpty { self.endLive(result) } }
            catch { self.endLive(error.localizedDescription,error:true) }
        }
    }
    func receiveLive(_ words:String,action:MacAction,interruption:VoiceSession.End? = nil) {
        live.focusRetry?.cancel(); live.focusRetry = nil
        liveResult = words
        originalSpeech = ""
        if case .type(let text) = action {
            liveResult = text
            if words != text, SpokenText.format(words) == text {
                originalSpeech = words
            }
        }
        let current = live.capture
        let changed = live.switched || (live.origin != nil && live.origin != NSWorkspace.shared.frontmostApplication?.processIdentifier)
        live.capture = nil; live.origin = nil
        guard !changed else { endLive("应用已切换，未执行。语音文字已保留",error:true); return }
        switch action {
        case .invalid(let reason): endLive(reason,error:true)
        case .cancel: live.cancelPrompt(); endLive("已取消")
        case .help, .panel: live.hud.hide(); bringForward(); status = "说「听写」可以强制输入口令原文"
        case .agent(let offset): switchAgent(offset)
        case .open(let label):
            if let place = FinderPlace.resolve(label) {
                guard let directory = FileManager.default.urls(for:place,in:.userDomainMask).first,
                      NSWorkspace.shared.open(directory) else { endLive("没有打开这个文件夹",error:true); return }
                endLive("已请求打开 " + label)
                return
            }
            let choices = destinations
            performLive {
                let dest = try AppNames.resolve(label,choices:choices)
                let app = try await Desktop.open(dest)
                guard Desktop.foreground(app) else { throw Notice("应用未切换到前台") }
                return "已切到 " + dest.name
            }
        case .handoff(let key,let body):
            let dest = key.isEmpty ? (basicTargets.contains(selected) ? target : nil) : AppNames.match(key,in:destinations)
            guard let dest, let idx = destinations.firstIndex(where:{$0.id == dest.id}) else {
                endLive("未找到对应助手，已保留识别文字",error:true); return
            }
            guard drafts[dest.id]?.trimmed.isEmpty != false else {
                endLive("助手已有草稿，已保留两段内容",error:true); return
            }
            let context = current?.name
            changeMode(2); select(idx)
            draft = (context.map { "当前应用是「" + $0 + "」。" } ?? "") + body
            status = "已生成 " + dest.name + " 的指令草稿，尚未发送"
            bringForward()
        case .undo:
            guard let edit = live.lastEdit, let current,
                  current.sameWindow(edit.after), let a = current.caret, let b = edit.after.caret, a.same(b) else {
                endLive("当前光标处没有可撤销的听写",error:true); return
            }
            live.forgetEdit()
            performLive { try await LiveFocus.undo(edit); return "已撤销刚才的听写" }
        case .type(let text):
            recentSpeech = text; liveResult = text
            guard let current else { endLive(LiveFocus.windowHint() + "，文字已保留",error:true); return }
            guard current.caret != nil else {
                let locate = confirmKeyName == "未分配" ? "请点一下输入框" : "按\(confirmKeyName)定位输入框"
                let hint = current.editing ? "请取消选区或换一个可编辑的输入框" : "\(current.name)未检测到光标，\(locate)"
                endLive(hint + "，文字已保留",error:true); return
            }
            live.forgetEdit()
            performLive {
                let start = ProcessInfo.processInfo.systemUptime
                self.status = "正在写入 " + current.name
                let agent = self.basicTargets.contains { self.destinations[$0].appID == current.app.bundleIdentifier && current.app.bundleIdentifier != nil }
                guard let edit = try await self.writeSpeech(text,into:current,assistant:agent,allowResume:interruption == nil) else { return "" }
                self.speechTiming += String(format:" · 写入 %d 字 / %.2f 秒",text.count,ProcessInfo.processInfo.systemUptime - start)
                self.live.remember(edit,dictation:interruption == nil ? text : "")
                if let interruption {
                    self.endLive(interruption.rawValue + "，已写入收到的部分。松开后再按住续说",error:true)
                    return ""
                }
                let message = self.originalSpeech.isEmpty ? "已写入原话" :
                    (self.shouldProofread ? "已纠错并写入" : "已写入豆包整理稿")
                if self.prepareCenterSend(edit.after,source:message) { return "" }
                return "已写入 " + current.name + "  ·  未发送"
            }
        case .page(let direction): turnPage(direction,current)
        case .press(let title):
            guard let current else { endLive("请先切到目标窗口",error:true); return }
            performLive {
                let button = try await current.findButton(title)
                try current.checkWindow()
                self.require(.button(current,button),current.name + "  ·  点击「" + button.name + "」")
                return ""
            }
        case .send:
            guard let current, let edit = live.lastEdit, current.sameWindow(edit.after),
                  let c = current.caret, let exact = edit.after.caret, c.same(exact),
                  !c.text.trimmed.isEmpty, canSubmit(current)
            else { endLive("请先在助手对话框中听写",error:true); return }
            require(.send(current),current.name + "  ·  确认发送")
        }
    }
    private func turnPage(_ amount:Int,_ focus:LiveFocus?) {
        do {
            guard let focus else { throw Notice("请先切到要滚动的窗口") }
            try focus.page(amount)
            endLive(amount > 0 ? "已按向下翻页" : "已按向上翻页")
        } catch { endLive(error.localizedDescription,error:true) }
    }
    private func switchAgent(_ offset:Int) {
        live.cancelPrompt()
        let entries = basicTargets
        guard !entries.isEmpty else { endLive("请先添加助手",error:true); return }
        let index = entries.firstIndex(of:selected) ?? 0
        let dest = destinations[entries[(index+entries.count+offset)%entries.count]]
        performLive {
            let app = try await Desktop.open(dest)
            guard Desktop.foreground(app) else { throw Notice("助手未切换到前台") }
            return "已切到 " + dest.name
        }
    }
    func switchWindow(_ key:ButtonCode) {
        guard basic, !testOnly, !locked, let step = key.windowStep else { return }
        guard remote.exclusive, lastSource == "实体" else {
            status = "请按实体遥控器的左右键切换窗口"
            return
        }
        live.cancelPrompt()
        live.forgetEdit()
        resetStage()
        performLive { try await self.live.windows.move(step) }
    }
    func liveKey(_ key:ButtonCode) {
        if live.codexActive {
            if key == .back || key == .power { cancelRecognition(); return }
            if key == .center, live.codexWaiting, live.navigationConsent.offered == nil, remote.exclusive, lastSource == "实体" {
                live.codexAllowed = true; live.codexWaiting = false
            }
            return
        }
        if key == .power { armComputer(); return }
        if live.computerArmed && key != .mic && key != .alternateMic {
            live.disarmComputer()
            endLive("已取消电脑操作")
            return
        }
        if key == .back {
            if !recording.isEmpty { clear(); return }
            if busy, live.origin != nil { cancelRecognition(); return }
            guard !locked else { return }
            let now = ProcessInfo.processInfo.systemUptime
            guard now - live.lastBack > 0.45 else { return }
            live.lastBack = now
            if handleSearchKey(key) {return}
            let cancelOnly:Bool
            if case .button = live.confirm { cancelOnly = true }
            else if case .answer = live.confirm { cancelOnly = true }
            else { cancelOnly = live.arrowWindow != nil && Date() < live.arrowExpires }
            live.arrowWindow = nil; live.cancelPrompt()
            if cancelOnly { endLive("已取消"); return }
            backInEditor()
            return
        }
        guard !locked else { return }
        if key != .center { live.cancelPrompt() }
        if key != .up && key != .down && key != .center { live.arrowWindow = nil }
        switch key {
        case .center:
            guard remote.exclusive, lastSource == "实体" else { return }
            let now = ProcessInfo.processInfo.systemUptime
            guard now - live.lastCenter > 0.4 else { return }
            live.lastCenter = now
            if handleSearchKey(key) {return}
            if live.confirm == nil, offerAnswers() { live.arrowWindow = nil; return }
            if live.confirm == nil, let focus = live.arrowWindow, Date() < live.arrowExpires {
                live.arrowWindow = nil
                if let active = LiveFocus.capture(), active.sameWindow(focus), active.isComposer { focusConversation(); return }
                do {
                    _ = try focus.confirmCurrentOption()
                    endLive("已操作当前选项，请核对窗口")
                } catch { endLive(error.localizedDescription,error:true) }
                return
            }
            guard let action = live.confirm else { focusConversation(); return }
            guard Date() < live.expires else { live.cancelPrompt(); endLive("操作已过期，未执行"); return }
            live.cancelPrompt()
            performLive {
                switch action {
                case .answer(let pending): return try pending.submit()
                case .button(let current,let button):
                    return try await current.click(button)
                case .resume(let pending):
                    let edit = try await pending.complete()
                    self.live.remember(edit,dictation:pending.fullText)
                    self.speechTiming += " · 已补齐 \(pending.fullText.count) 字"
                    if self.prepareCenterSend(edit.after,source:"已补齐全文") { return "" }
                    return "已补齐全文，未发送"
                case .message(let saved,let draft):
                    try draft.verify(saved)
                    guard try saved.checkCaret().text == draft.body else {throw LiveFocus.changed}
                    return try await self.submitComposer(saved)
                case .send(let current):
                    return try await self.submitComposer(current)
                }
            }
        case .left,.right: switchWindow(key)
        case .minus: switchAgent(-1)
        case .plus: switchAgent(1)
        case .up,.down: if !handleSearchKey(key) { moveAnswer(key) }
        case .home: live.hud.hide(); bringForward()
        case .menu: showRemotePicker()
        case .tv: break
        case .mic,.alternateMic:
            if !remote.ready { endLive("请先连接遥控器语音",error:true) }
        default: break
        }
    }
}
