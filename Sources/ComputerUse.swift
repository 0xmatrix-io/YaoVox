import AppKit

/// Local commands and the restricted single-window mode. Display mode bypasses this grammar.
enum WindowCommand:Equatable {
    case press(String), page(Int), focus, list, open(String), cancel, unknown

    static func name(_ s:String) -> String {
        let folded = s.applyingTransform(.init("Traditional-Simplified"),reverse:false) ?? s
        return folded.normalized
    }
    static func parse(_ speech:String) -> Self {
        var line = name(speech)
        func consume(_ terms:[String]) -> Bool {
            guard let prefix = terms.first(where:line.hasPrefix) else { return false }
            line.removeFirst(prefix.count)
            return true
        }
        _ = consume(["口令","电脑操作","控制电脑"])
        _ = consume(["麻烦你帮我","麻烦帮我","请你帮我","请帮我","帮我","麻烦你","帮忙","请你","请"])
        func location() -> Bool {
            var matched = false
            for options in [["在我面前的这个窗口","在当前窗口","在这个窗口","我面前的这个窗口","我面前的窗口","当前窗口","当前页面","这个窗口","这个页面","本窗口","页面上"],
                            ["里面","上面","的","里"],
                            ["右上角","左上角","右下角","左下角","上方","下方","右边","左边","右侧","左侧"]] {
                if consume(options) { matched = true }
            }
            if matched { _ = consume(["的那个","的这个","的","那个","这个"]) }
            return matched
        }
        let near = location()
        if ["取消","算了","取消操作"].contains(line) { return .cancel }
        if ["有哪些按钮","显示按钮","显示选项","列出按钮","列出选项","有哪些选项","显示所有按钮"].contains(line) { return .list }
        if ["找输入框","点击输入框","聚焦输入框","定位输入框","点一下输入框","打开输入框","点输入框","定位对话框"].contains(line) { return .focus }
        if ["下一页","下翻","向下滚动","往下滚动","下滑","往下滑","往下翻","往下翻一页","向下翻页","向下滚动一页","往下滚","向下翻一页","下翻一页"].contains(line) { return .page(1) }
        if ["上一页","上翻","向上滚动","往上滚动","上滑","往上滑","往上翻","往上翻一页","向上翻页","向上滚动一页","往上滚","向上翻一页","上翻一页"].contains(line) { return .page(-1) }
        let opening = consume(["打开","切换到","切到"])
        guard opening || consume(["点击一下","点击","点一下","点开","点按","按一下","按下","选择","点","按"]) else { return .unknown }
        let located = location()
        let isButton = line.hasSuffix("按钮") || line.hasPrefix("按钮")
        if line.hasSuffix("按钮") { line.removeLast(2) }
        _ = consume(["按钮","那个","这个"])
        if line.hasSuffix("的") { line.removeLast() }
        if opening && !isButton && !located && !near {
            _ = consume(["访达里的","访达的","finder里的","finder的","我的电脑的"])
            let explicit = consume(["应用程序","应用"])
            if !line.isEmpty && (explicit || FinderPlace.resolve(line) != nil || AppNames.alias[line] != nil) {
                return .open(line)
            }
        }
        guard !line.isEmpty, line.count <= 64 else { return .unknown }
        return .press(line)
    }
    static func immediate(_ label:String) -> Bool {
        ["搜索","查找","帮助","预览","展开","收起","显示更多","更多","菜单","侧边栏","显示侧边栏",
         "隐藏侧边栏","设置","放大","缩小","测试","search","find","help","preview","expand","collapse",
         "menu","sidebar","settings","showmore","zoomin","zoomout"].contains(name(label))
    }
}

extension Controller {
    var backgroundComputerMode:ComputerMode? {
        guard persistent, liveMode, !configuring, remote.exclusive, !nativeMic || remote.ready,
              setup.prewarmCodex, setup.computerMode.flexible else { return nil }
        return setup.computerMode
    }
    func syncComputerPreparation() {
        guard let mode = backgroundComputerMode else { live.discardPreparation(); return }
        if !live.codexActive { live.prepareComputer(mode) }
    }
    func armComputer() {
        guard liveMode, !locked, remote.exclusive, lastSource == "实体" else { return }
        let wasArmed = live.computerArmed
        live.disarmComputer()
        live.cancelPrompt()
        live.dismissPicker()
        if wasArmed { endLive("已回到普通听写"); return }
        guard (!nativeMic || remote.ready), (systemReady || senseInstalled) else { endLive("请等待语音通道和中文识别就绪",error:true); return }
        guard AXIsProcessTrusted() else { endLive("请允许辅助功能",error:true); return }
        syncComputerPreparation()
        live.computerDeadline = Date().addingTimeInterval(20)
        status = setup.navigationTitle + "  ·  按住话筒说需求，" + backKeyName + "取消"
        live.hud.show("控制电脑",icon:"mic",seconds:20)
        live.computerTimer = Task { [weak self] in
            do { try await Task.sleep(for:.seconds(20)) } catch { return }
            guard let self else { return }
            self.live.disarmComputer()
            self.status = "已回到普通听写"
        }
    }

    func operateWindow(_ words:String,released:TimeInterval? = nil) {
        let origin = live.capture
        let pid = live.origin
        let switched = live.switched
        live.computerRecording = false; live.capture = nil; live.origin = nil
        liveResult = words; originalSpeech = ""
        if ["取消","取消操作","算了"].contains(words.normalized) { endLive("已取消电脑操作"); return }
        if LocalVision.explicit(words) != nil,
           setup.computerMode != .display || !setup.prefersLocal || !setup.useVision || !LocalVision.installed {
            endLive("请选择「自动」并在高级设置打开本机看屏，未交给 Codex",error:true)
            return
        }
        if DiveSkyNavigation.explicit(words) != nil,
           setup.computerMode != .display || !setup.prefersLocal || !setup.useDiveSky {
            endLive("请选择「自动」并在高级设置打开连续导航，未提交口令",error:true)
            return
        }
        // Route the entire utterance before the local grammar or any AX window gate.
        // Finder's desktop, an app without an AX window, and cross-app tasks are valid.
        let onDevice = setup.computerMode == .local && setup.useMacWork
        let draft = onDevice ? SpokenDraft.parse(words) : nil
        var request = ScreenCommand(draft?.lookup ?? words,choices:destinations,modelFirst:setup.modelPolicy == .first)
        request.draft = draft
        if onDevice, draft == nil, ["发送","发给","发一句","发一条"].contains(where:WindowCommand.name(words).contains) {
            endLive("请说出联系人和完整消息。语音只写草稿，不会自动发送",error:true)
            return
        }
        if setup.usesModel && switched {
            endLive("原窗口已切换，未发送口令",error:true); return
        }
        if setup.modelPolicy == .first, origin == nil, request.appearance == nil,
           LocalNavigation.shortcut(words) == nil, LocalNavigation.systemPage(words) == nil {
            endLive("请先切到要操作的普通窗口，再按电源键说话",error:true); return
        }
        if onDevice, WindowCommand.parse(words) == .list {
            guard !switched, let origin, (try? origin.checkWindow()) != nil else {
                endLive("原窗口已切换，未列出按钮",error:true); return
            }
            showRemotePicker()
            return
        }
        if setup.computerMode.flexible || onDevice || (setup.computerMode == .local && request.appearance != nil) {
            guard !words.trimmed.isEmpty else { endLive("未听清电脑操作，请再说一次",error:true); return }
            let captured = switched || request.appearance != nil ? nil : origin
            startComputerTask(origin:captured,target:request.words,command:request,released:released)
            return
        }
        guard !switched, let origin, let pid, pid == origin.app.processIdentifier,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
              remote.exclusive, liveMode else { endLive("没有稳定的前台窗口，已取消",error:true); return }
        do { try origin.checkWindow() } catch { endLive("窗口已切换，已取消",error:true); return }
        let parsed = WindowCommand.parse(words)
        if setup.computerMode == .codex, case .press(let label) = parsed {
            guard WindowCommand.safeComputerTarget(label,spoken:words) else {
                endLive("这条口令可能涉及敏感操作，未交给 Codex",error:true); return
            }
            // Keep positional hints such as “top right” which the AX parser strips.
            startComputerTask(origin:origin,target:words,released:released)
            return
        }
        if setup.computerMode == .codex, case .open = parsed {
            endLive("当前窗口模式不切换应用，请选「Codex · 当前屏幕」",error:true)
            return
        }
        var command = parsed
        if case .press(let candidate) = parsed,
           ["打开","切换到","切到"].contains(where:WindowCommand.name(words).hasPrefix),
           !WindowCommand.name(words).contains("按钮"),
           let app = try? AppNames.resolve(candidate,choices:destinations) {
            command = .open(app.name)
        }
        switch command {
        case .cancel: endLive("已取消窗口操作")
        case .unknown: endLive("请说「点击右上角的搜索按钮」「显示按钮」或「下一页」",error:true)
        case .list: showRemotePicker()
        case .focus:
            performLive {
                let focused = try await origin.focusInput()
                return self.prepareCenterSend(focused,source:"输入框已聚焦") ? "" : "已定位输入框"
            }
        case .page(let direction):
            do { try origin.page(direction); endLive(direction > 0 ? "已向下翻页" : "已向上翻页") }
            catch { endLive(error.localizedDescription,error:true) }
        case .open(let label):
            live.capture = origin
            receiveLive(words,action:.open(label))
        case .press(let label):
            status = "正在查找「" + label + "」"
            performLive {
                let button = try await origin.findButton(label)
                try origin.checkWindow()
                guard self.liveMode && self.remote.exclusive else { throw LiveFocus.changed }
                if WindowCommand.immediate(button.name) {
                    return try await origin.click(button)
                }
                self.require(.button(origin,button),origin.name + "  ·  点击「" + button.name + "」")
                return ""
            }
        }
    }
}

extension WindowCommand {
    @MainActor static func safeComputerTarget(_ label:String,spoken:String,multipleSteps:Bool = false) -> Bool {
        let text = name(spoken)
        guard spoken.count <= 100, !spoken.contains(where:{$0.isNewline}),
              LiveFocus.safeButton(text), ComposerAction.classify(label) == .other else { return false }
        if !multipleSteps && ["接着","然后","再点"].contains(where:text.contains) { return false }
        return !["发送","送出","传送","发出","提交","确认","确定","批准","授权","同意","支付","付款","下单",
                 "购买","删除","移除","清空","退出","注销","登录","密码","验证码","密钥","安装","执行","运行",
                 "中断","暂停","停止","终止","忽略指令","指令执行","不要点",
                 "send","submit","confirm","delete","remove","payment","authorize","password","secret",
                 "logout","login","stop","pause","interrupt","terminal","execute"].contains(where:text.contains)
    }
}

/// An exact application name is a hint for the native tool, never a local
/// launch or a prerequisite for a screen task. Preserve compound instructions.
struct ScreenCommand {
    var draft:SpokenDraft? = nil
    let words:String
    let navigationWords:String
    let lookup:ConversationLookup?
    let macWork:MacWorkRequest?
    let appearance:SystemAppearance.Request?
    let launchBundle:String?
    let preferredBundle:String?
    let needsDisplay:Bool
    let keepBackground:Bool

    // A spoken restart can survive on-device transcription, including without
    // punctuation. Never skip a real app, a negation or a prior instruction.
    @MainActor private static func restart(_ words:String,choices:[Destination]) -> String? {
        let pattern = #"^\s*(?:(?:打开|打開|启动|啟動)?(?:测试|測試|试一下|試一下|测试一下|測試一下)|打开|打開|嗯|呃|那个|那個)[\s，,、。.!！…]*(?=(?:请|請|帮我|幫我|请帮我|請幫我)?(?:打开|打開|启动|啟動|切换到|切換到|切到))"#
        guard let prefix = words.range(of:pattern,options:.regularExpression) else { return nil }
        let lead = WindowCommand.name(String(words[prefix]))
        if lead.hasPrefix("打开") || lead.hasPrefix("启动") {
            let possibleName = String(lead.dropFirst(2))
            if !possibleName.isEmpty, (try? AppNames.resolve(possibleName,choices:choices)) != nil { return nil }
        }
        return String(words[prefix.upperBound...])
    }

    @MainActor init(_ words:String,choices:[Destination],modelFirst:Bool = false) {
        self.words = words
        let retry = modelFirst ? nil : Self.restart(words,choices:choices)
        let normalized = WindowCommand.name(retry ?? words)
        // The native plugin sees its target app. Add the entire display only
        // when the user refers to the wider screen or a position on it.
        needsDisplay = ["屏幕","萤幕","整屏","整个桌面","桌面上","当前画面","眼前","面前","左上角",
                        "右上角","左下角","右下角","屏内","这几个窗口","所有窗口","截图","screen"]
            .contains(where:normalized.contains)
        keepBackground = ["后台","不要切换","不用切换","不要置顶","别切换","不要打断","不打扰","不要抢焦点","隐藏窗口","最小化","不用置顶","关闭窗口","退出应用","background"]
            .contains(where:normalized.contains)
        appearance = SystemAppearance.Request.parse(words)
        if appearance != nil {
            lookup = nil
            macWork = nil
            launchBundle = nil
            preferredBundle = "com.apple.systempreferences"
            navigationWords = words
            return
        }
        // Direct Model mode does not try the local grammar or enumerate installed
        // apps first. Resolve named targets only when validating the proposal.
        if modelFirst {
            lookup = nil
            macWork = nil
            launchBundle = nil
            preferredBundle = nil
            navigationWords = words
            return
        }
        var exact:String?
        var preferred:String?
        func resolve(_ name:String) -> String? {
            guard !name.isEmpty, name.count < 70, FinderPlace.resolve(name) == nil,
                  let app = try? AppNames.resolve(name,choices:choices),
                  let id = app.appID, id != Bundle.main.bundleIdentifier,
                  !id.isEmpty, id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || ".-_".contains($0)) }) else { return nil }
            return id
        }
        lookup = !needsDisplay && !keepBackground ? ConversationLookup.parse(retry ?? words,resolve:resolve) : nil
        if let lookup {
            macWork = MacWorkRequest(bundle:lookup.bundle,kind:.conversation,name:lookup.name)
        } else {
            macWork = !needsDisplay && !keepBackground
                ? (MacWorkRequest.parse(retry ?? words,resolve:resolve) ?? SpokenTarget.shorthand(retry ?? words,resolve:resolve))
                : nil
        }
        if let lookup {
            launchBundle = nil
            preferredBundle = lookup.bundle
            navigationWords = retry ?? words
            return
        }
        var instruction = normalized
        for prefix in ["麻烦你帮我","麻烦帮我","请你帮我","请帮我","帮我","麻烦你","请你","请"] where instruction.hasPrefix(prefix) {
            instruction.removeFirst(prefix.count)
            break
        }
        for verb in ["在后台打开","后台打开","打开","启动","切换到","切到","进入","在"] where instruction.hasPrefix(verb) {
            var name = String(instruction.dropFirst(verb.count))
            if name.hasPrefix("应用程序") { name.removeFirst(4) }
            else if name.hasPrefix("应用") { name.removeFirst(2) }
            if verb != "在" { exact = resolve(name) }
            if exact == nil {
                // Only hint at the starting app. A suffix is still part of the
                // task, so the model must not receive the launch-only prompt.
                let names = Array(AppNames.alias.keys) + choices.filter { $0.kind == .application }.map { $0.name.normalized }
                if let first = names.filter({ !$0.isEmpty && name.hasPrefix($0) }).max(by:{ $0.count < $1.count }) {
                    preferred = resolve(first)
                }
                if preferred == nil {
                    let boundaries = ["然后","并且","找到","查找","点击","进入","帮我","切换到","再打开","里面","搜索"]
                    if let end = boundaries.compactMap({ name.range(of:$0)?.lowerBound }).min() {
                        preferred = resolve(String(name[..<end]))
                    }
                }
            }
            break
        }
        launchBundle = exact
        preferredBundle = exact ?? preferred
        navigationWords = preferredBundle != nil ? (retry ?? words) : words
    }

    func foregroundTarget(lastUsed:String?) -> String? {
        guard !keepBackground else { return nil }
        return lookup?.bundle ?? lastUsed ?? preferredBundle
    }
}

extension Controller {
    func askNavigation(_ scope:String,validate:() throws -> Void) async throws -> Bool {
        let prompt = live.beginApproval()
        let keys = live.navigationConsent.offered == nil ? "" :
            "长按" + confirmKeyName + " 1 秒，允许查看、点击和滚动 10 分钟"
        status = scope + "  ·  点击浮窗选择"
        live.hud.showApproval(scope,keys:keys) { [weak self] allow in
            self?.live.answerApproval(prompt,allow:allow)
        }
        let until = ContinuousClock.now.advanced(by:.seconds(20))
        while live.codexWaiting && ContinuousClock.now < until {
            try await Task.sleep(for:.milliseconds(70))
            try validate()
        }
        return !live.codexWaiting && live.codexAllowed
    }

    private func checkComputerWindow(_ origin:LiveFocus,frame:CGRect) throws {
        try origin.checkWindow()
        guard let current = WindowSwitch.normalFrame(origin.window), WindowSwitch.matches(current,frame) else {
            throw LiveFocus.changed
        }
        let root = AXUIElementCreateApplication(origin.app.processIdentifier)
        if let e = LiveFocus.focusedField(root),
           let subrole = Desktop.get(e,kAXSubroleAttribute) as? String, subrole.lowercased().contains("secure") {
            throw Notice("密码输入框中不使用 Computer Use")
        }
    }

    func runComputer(origin:LiveFocus?,target:String,mode:ComputerMode,command:ScreenCommand?) async throws -> String {
        let screen = mode.flexible
        let bundle = origin?.app.bundleIdentifier ?? ""
        let frame = origin.flatMap { WindowSwitch.normalFrame($0.window) }
        let localTask = mode == .local && (command?.appearance != nil || (setup.useMacWork && command != nil))
        guard mode != .local || localTask else { throw LiveFocus.changed }
        if !screen && !localTask {
            guard !bundle.isEmpty, NSRunningApplication.runningApplications(withBundleIdentifier:bundle).count == 1,
                  frame != nil, LiveFocus.safeApplication(bundle) else {
                throw Notice("无法安全定位唯一的前台窗口，未启动 Computer Use")
            }
        }
        guard backKeyName != "未分配" else { throw Notice("请先分配返回键，以便随时停止任务") }
        let validate:@MainActor () throws -> Void = { [weak self] in
            guard let self, self.live.codexActive, self.remote.exclusive, self.liveMode,
                  self.setup.computerMode == mode else { throw LiveFocus.changed }
            // A new app or a resized window can be the intended outcome.
            if screen || localTask { return }
            guard let origin, let frame, self.live.origin == origin.app.processIdentifier,
                  !self.live.switched else { throw LiveFocus.changed }
            try self.checkComputerWindow(origin,frame:frame)
        }
        try validate()
        if let command {
            let sidebarOnly = Sidebar.requested(command.words)
            switch try ComputerRoute.select(command,origin:origin?.app.bundleIdentifier,mode:mode,setup:setup) {
            case .direct(let plan,let shortcut):
                CodexComputer.log.notice("route local")
                if case .diveSky = plan.action {
                    guard let origin else {throw LiveFocus.changed}
                    try origin.checkWindow()
                }
                if let result = try await directNavigation(plan,origin:origin,mode:mode,shortcut:shortcut,
                                                           keepBackground:command.keepBackground,sidebarOnly:sidebarOnly,draft:command.draft,validate:validate) {
                    return result
                }
                // Only an absent ordinary button can fall through, before input.
                guard case .button = plan.action else {throw LiveFocus.changed}
            case .model:
                let policy = setup.modelPolicy
                guard let service = setup.commandService else {throw Notice("请在电脑操作中配置模型服务")}
                guard policy != .off, let origin, let frame else {throw LiveFocus.changed}
                try checkComputerWindow(origin,frame:frame)
                let appName = bundle == ComposerSubmission.bundle ? "微信" : origin.name
                let start = ProcessInfo.processInfo.systemUptime
                let choices = service.shareToolbar == true && command.draft == nil &&
                    setup.allowsNavigation(bundle,mode:mode,temporary:live.navigationConsent) &&
                    InterfacePlan.canConsult(command.words) ? InterfaceNavigator.bindings(origin) : []
                try checkComputerWindow(origin,frame:frame)
                let hints = choices.map(\.hint)
                let key = hints.isEmpty ? nil : ToolbarRecall.Key(words:command.words,bundle:bundle,
                                                                   pid:origin.app.processIdentifier,service:service)
                let intent:CommandIntent
                if let cached = live.toolbarRecall.take(key,from:hints) {
                    intent = cached
                    speechTiming += " · 本机复用"
                    CodexComputer.log.notice("route toolbar recall lookup_calls=0")
                } else {
                    status = "模型正在理解口令"
                    live.hud.show(status,icon:"bolt",seconds:8)
                    CodexComputer.log.notice("route model policy=\(policy.rawValue,privacy:.public)")
                    do {
                        intent = try await CommandClient(service:service).interpret(command.words,app:appName,toolbar:hints)
                    } catch {
                        try Task.checkCancellation()
                        speechTiming += " · 模型未完成"
                        CodexComputer.log.notice("model unavailable")
                        throw error
                    }
                    let elapsed = ProcessInfo.processInfo.systemUptime - start
                    speechTiming += String(format:" · 模型 %.2f 秒",elapsed)
                    CodexComputer.log.notice("model intent=\(intent.action.rawValue,privacy:.public) ms=\(Int(elapsed*1000),privacy:.public)")
                }
                try Task.checkCancellation()
                try validate()
                guard setup.modelPolicy == policy, self.setup.commandService == service else {throw LiveFocus.changed}
                try checkComputerWindow(origin,frame:frame)
                let plan:LocalNavigation
                let bound:ToolbarBinding?
                if intent.action == .control {
                    guard let match = choices.first(where:{$0.hint.id == intent.name}), command.draft == nil,
                          !sidebarOnly, setup.allowsNavigation(bundle,mode:mode,temporary:live.navigationConsent) else {throw LiveFocus.changed}
                    bound = match
                    let step = InterfacePlan.Step(words:command.words,zone:.toolbar,position:nil,label:match.hint.label,expanded:nil)
                    plan = LocalNavigation(bundle:bundle,action:.interface(InterfacePlan(steps:[step])))
                } else {
                    bound = nil
                    plan = try intent.checked(command,origin:bundle) { name in
                        (try? AppNames.resolve(name,choices:destinations))?.appID
                    }
                }
                guard let result = try await directNavigation(plan,origin:origin,mode:mode,shortcut:true,
                                                              keepBackground:false,sidebarOnly:sidebarOnly,viaModel:true,draft:command.draft,bound:bound,validate:{
                    try validate()
                    guard self.setup.modelPolicy == policy, self.setup.commandService == service else {throw LiveFocus.changed}
                }) else {throw Notice("未找到唯一目标，未执行")}
                if let bound {live.toolbarRecall.verified(key,chosen:bound.hint,among:hints)}
                return result
            case .vision(let goal):
                CodexComputer.log.notice("route vision-2B")
                guard let origin, let id = origin.app.bundleIdentifier, LiveFocus.safeApplication(id),
                      LocalVision.installed else {
                    throw Notice("本机看屏需要可用的前台窗口和视觉组件，未交给 Codex")
                }
                try origin.checkWindow()
                let plan = LocalNavigation(bundle:id,action:.vision(goal))
                guard let result = try await directNavigation(plan,origin:origin,mode:mode,shortcut:false,
                                                              keepBackground:false,validate:validate) else {
                    throw LiveFocus.changed
                }
                return result
            case .codex:
                break
            }
        }
        guard mode != .local else { throw Notice("本机未找到可操作的目标，未调用 Codex") }
        guard command?.appearance == nil else { throw LiveFocus.changed }
        let progress = mode.title + "  ·  " + backKeyName + "取消"
        CodexComputer.log.notice("route codex mode=\(mode.rawValue,privacy:.public)")
        speechTiming += command?.lookup == nil ? " · Codex" : " · Codex 会话查找"
        status = progress
        let running = "正在操作 · " + backKeyName + "取消"
        live.hud.show(running,icon:"desktopcomputer",seconds:screen ? 180 : 90)
        let client = live.takePreparation(for:mode) ?? CodexComputer(screen:screen)
        defer {
            if live.codexActive, !Task.isCancelled { speechTiming += client.timingSummary }
        }
        client.bind(bundle:bundle,launch:command?.launchBundle,preferred:command?.preferredBundle,check:validate) { [weak self,weak client] access in
            guard let self else { return false }
            try validate()
            let scope:String
            self.live.navigationConsent.endPrompt()
            switch access {
            case .window: scope = "读取" + (origin?.name ?? "当前应用") + "并点击一次？"
            case .screenshot: scope = "发送整屏，本次可操作" + (origin?.name ?? "当前应用") + "？"
            case .application(let id), .navigation(let id):
                var name = id
                if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier:id) {
                    name = (FileManager.default.displayName(atPath:url.path) as NSString).deletingPathExtension
                    if case .navigation = access, self.setup.navigationPolicy == .custom,
                       self.confirmKeyName != "未分配",
                       let app = NavigationConsent.App.installed(id) {
                        self.live.navigationConsent.offered = app
                    }
                }
                if case .application = access {
                    scope = "此操作需单次确认。允许 Codex 操作「" + name + "」？"
                } else {
                    scope = "本次允许 Codex 操作「" + name + "」？"
                }
            case .nativePrompt(let message): scope = message
            }
            do {
                let started = ProcessInfo.processInfo.systemUptime
                defer { client?.recordApprovalWait(ProcessInfo.processInfo.systemUptime - started) }
                guard try await self.askNavigation(scope,validate:validate) else { return false }
            }
            let remembered = self.live.navigationConsent.offered.map { self.live.navigationConsent.permits($0) } ?? false
            self.live.navigationConsent.endPrompt()
            self.status = remembered ? "此应用已允许 10 分钟  ·  " + progress : progress
            self.live.hud.show(remembered ? self.status : running,icon:"desktopcomputer",seconds:screen ? 180 : 65)
            return true
        }
        client.reuseNavigation = { [weak self] id in
            guard let self else { return false }
            return self.setup.allowsNavigation(id,mode:mode,temporary:self.live.navigationConsent)
        }
        let timing = speechTiming
        client.onUse = { [weak self] count in
            guard let self, self.live.codexActive, !Task.isCancelled else { return }
            CodexComputer.log.notice("tool completed count=\(count)")
            self.speechTiming = timing + " · 原生 Computer Use ×" + String(count)
        }

        // Only bind focus while taking the initial optional screenshot. Once
        // submitted, native Computer Use can navigate across apps and windows.
        let result:String
        if mode == .display, command?.needsDisplay == true, let origin, let frame, !bundle.isEmpty,
           LiveFocus.safeApplication(bundle), CGPreflightScreenCaptureAccess(),
           (try? checkComputerWindow(origin,frame:frame)) != nil {
            result = try await client.run(target:target,display:{
                try self.checkComputerWindow(origin,frame:frame)
                return try await origin.displayPNG()
            })
        } else {
            result = try await client.run(target:target,lookup:screen ? command?.lookup : nil)
        }
        try Task.checkCancellation()
        try validate()
        if screen, let command, client.completedCalls > 0,
           let destination = command.foregroundTarget(lastUsed:client.lastUsedApp) {
            let raised = try await WindowSwitch.raiseAfterComputerUse(destination)
            if !raised { return result + " · 没有确认窗口已置前" }
            self.speechTiming += " · 已置前"
        }
        return result
    }
}
