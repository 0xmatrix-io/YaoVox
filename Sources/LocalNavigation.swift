// SPDX-License-Identifier: GPL-3.0-only
import AppKit

/// A local plan must account for the complete utterance. In particular,
/// preferredBundle is only a hint for a compound task, not a launch request.
struct LocalNavigation:Equatable {
    enum Action:Equatable {
        case application
        case folder(FileManager.SearchPathDirectory)
        case settings(SkySettingsPane)
        case appearance(SystemAppearance.Request)
        case macWork(MacWorkRequest)
        case interface(InterfacePlan)
        case button(String)
        case page(Int)
        case focus
        case diveSky(DiveSkyNavigation)
        case vision(String)
    }
    let bundle:String
    let action:Action

    static func systemPage(_ words:String) -> Self? {
        let settings = "com.apple.systempreferences"
        guard words.count <= 80, !words.contains(where:\.isNewline),
              let pane = SkySettingsPane.request(words,bundle:settings) else { return nil }
        return Self(bundle:settings,action:.settings(pane))
    }

    // Explicit page shortcuts never drop another step or change a toggle.
    static func shortcut(_ words:String) -> Self? {
        guard words.count <= 32, !words.contains(where:\.isNewline) else { return nil }
        let line = WindowCommand.name(words)
        guard line.hasPrefix("直达") else { return nil }
        var name = String(line.dropFirst(2))
        if ["页面","界面","介面","设置"].contains(String(name.suffix(2))) { name.removeLast(2) }
        guard let pane = [SkySettingsPane.bluetooth,.wifi,.general].first(where:{ $0.matches(name) }) else { return nil }
        return Self(bundle:"com.apple.systempreferences",action:.settings(pane))
    }

    static func buttonKey(_ label:String) -> String {
        let key = WindowCommand.name(label)
        switch key {
        case "预览","preview": return "预览"
        case "搜索","搜寻","search": return "搜索"
        case "查找","find": return "查找"
        case "帮助","help": return "帮助"
        case "设置","设定","settings": return "设置"
        case "偏好设置","偏好设定","preferences": return "偏好设置"
        case "首页","主页","home": return "首页"
        case "历史记录","历史纪录","history": return "历史记录"
        case "书签","bookmarks": return "书签"
        case "侧边栏","侧边列","sidebar": return "侧边栏"
        case "显示侧边栏","显示侧边列","showsidebar": return "显示侧边栏"
        case "隐藏侧边栏","隐藏侧边列","hidesidebar": return "隐藏侧边栏"
        default: return key
        }
    }

    /// These are foreground actions only. Accept complete phrases, never
    /// discard a location, a second step, or a negation to produce a match.
    static func foregroundAction(_ words:String) -> Action? {
        guard words.count <= 60, !words.contains(where:\.isNewline) else { return nil }
        let phrase = WindowCommand.name(words).replacingOccurrences(
            of:#"^(?:麻烦你帮我|麻烦帮我|请你帮我|请帮我|帮我|麻烦你|请你|请)?(?:把这个窗口|把当前窗口|在这个窗口里?|在当前窗口里?|这个窗口|当前窗口)?"#,
            with:"",options:.regularExpression)
        switch phrase {
        case "上一页","向上翻","往上翻","往上翻一页","向上翻一页","往上滚动","向上滚动","向上滚动一页","上翻","上翻一页","上滑","往上滑","往上滚","向上翻页","pageup":
            return .page(-1)
        case "下一页","向下翻","往下翻","往下翻一页","向下翻一页","往下滚动","向下滚动","向下滚动一页","下翻","下翻一页","下滑","往下滑","往下滚","向下翻页","pagedown":
            return .page(1)
        case "定位输入框","聚焦输入框","点击输入框","找输入框","点一下输入框","点输入框","找到输入框","定位对话框","聚焦对话框","找到对话框","光标放到输入框","把光标放到输入框",
             "输入框","聊天输入框","回到输入框","回到聊天框","我要打字","我想打字","我想打字了","光标回到输入框","光标回到聊天框":
            return .focus
        default: return nil
        }
    }

    @MainActor static func plan(_ request:ScreenCommand,origin:String?,mode:ComputerMode = .display) -> Self? {
        let text = request.navigationWords
        guard text.count <= 100, !text.contains(where:{$0.isNewline}) else { return nil }
        let settingsID = "com.apple.systempreferences"
        if request.preferredBundle == settingsID || request.preferredBundle == nil,
           let pane = SkySettingsPane.request(text,bundle:settingsID) {
            return Self(bundle:settingsID,action:.settings(pane))
        }
        guard WindowCommand.safeComputerTarget(text,spoken:text) else { return nil }
        if let id = request.launchBundle, LiveFocus.safeApplication(id) {
            return Self(bundle:id,action:.application)
        }
        let line = WindowCommand.name(text)
        // "打开蓝牙" could mean turning the radio on. Require a page noun.
        if request.preferredBundle == nil,
           let page = line.range(of:#"^(请你帮我|请帮我|帮我|请)?(打开|进入|切到|切换到|切换至|调到|跳到|转到|跳转到)"#,options:.regularExpression),
           ["设置","页面","界面","介面","面板","页"].contains(where:line.hasSuffix),
           let pane = SkySettingsPane.request("系统设置" + line[page.upperBound...],bundle:settingsID) {
            return Self(bundle:settingsID,action:.settings(pane))
        }
        if case .open(let name) = WindowCommand.parse(text), let place = FinderPlace.resolve(name), !request.keepBackground {
            return Self(bundle:"com.apple.finder",action:.folder(place))
        }
        guard let origin, LiveFocus.safeApplication(origin), request.preferredBundle == nil,
              !request.needsDisplay, !request.keepBackground else { return nil }
        if mode == .display, let action = foregroundAction(text) {
            return Self(bundle:origin,action:action)
        }
        guard case .press(let label) = WindowCommand.parse(text) else { return nil }
        let key = buttonKey(label)
        // Do not discard qualifiers like "右侧", "第二个", or a second step.
        guard WindowCommand.immediate(key) || ["首页","历史记录","书签","偏好设置"].contains(key),
              line.range(of:#"^(请帮我|请你帮我|请|帮我|麻烦你)?(在当前窗口|在这个窗口|当前窗口|这个窗口)?(点击一下|点击|点一下|点按|点开|点|按一下|按下|选择)(当前窗口的|这个窗口的|这个|那个)?"# + NSRegularExpression.escapedPattern(for:label) + "(按钮)?$",options:.regularExpression) != nil else { return nil }
        return Self(bundle:origin,action:.button(key))
    }
}

extension SkyTarget {
    /// Only inspect controls of the pinned window. Never send a key or pointer
    /// event to whichever app happens to have taken focus during this task.
    func pressNavigation(_ button:AXUIElement) throws {
        var pid:pid_t = 0
        try Task.checkCancellation()
        try validate()
        guard AXUIElementGetPid(button,&pid) == .success, pid == app.processIdentifier,
              let owner = Desktop.element(button,kAXWindowAttribute), CFEqual(window,owner),
              ["AXButton","AXMenuButton","AXLink"].contains(Desktop.get(button,kAXRoleAttribute) as? String ?? ""),
              Desktop.get(button,kAXEnabledAttribute) as? Bool == true,
              Desktop.get(button,"AXHidden") as? Bool != true else {
            throw Notice("按钮已不可用，未点击")
        }
        guard AXUIElementPerformAction(button,kAXPressAction as CFString) == .success else {
            throw Notice("无法核实点击结果，已停止，不重复执行")
        }
    }

    func selectPane(_ pane:SkySettingsPane,validateTask:() throws -> Void) async throws -> SkySettingsPane.Item {
        // A newly launched Settings window can appear before its sidebar.
        var item = pane.item(in:window)
        for _ in 0..<24 where item == nil {
            try await Task.sleep(for:.milliseconds(80))
            try validateTask()
            try validate()
            item = pane.item(in:window)
        }
        guard let item else { throw Notice("系统设置的侧边栏中没有找到「" + pane.name + "」") }
        if pane.selected(in:window,matching:item) { return item }
        try validateTask()
        try pressNavigation(item.button)
        for _ in 0..<30 {
            try await Task.sleep(for:.milliseconds(60))
            try validateTask()
            try validate()
            if pane.selected(in:window,matching:item) { return item }
        }
        throw Notice("未核实「" + pane.name + "」页面，已停止，不重复点击")
    }
}

extension Controller {
    /// nil means no local action was attempted. After any press, including a
    /// timeout, never retry the same operation through an agent.
    func directNavigation(_ plan:LocalNavigation,origin:LiveFocus?,mode:ComputerMode,shortcut:Bool,
                          keepBackground:Bool,sidebarOnly:Bool = false,viaModel:Bool = false,draft:SpokenDraft? = nil,
                          bound:ToolbarBinding? = nil,voiceStep:Int? = nil,validate:@escaping @MainActor () throws -> Void) async throws -> String? {
        if let draft, !draft.accepts(plan) || sidebarOnly {throw Notice("联系人与口述不符，未打开或写入")}
        let id = plan.bundle
        guard let app = NavigationConsent.App.installed(id) else { throw Notice("无法核实目标应用，已停止") }
        let saved = setup.allowsNavigation(id,mode:mode,temporary:live.navigationConsent)
        if !saved {
            live.navigationConsent.endPrompt()
            guard try await askNavigation("允许本机操作「" + app.name + "」？本次操作不使用 Codex。",validate:validate)
            else { throw Notice("已取消本机操作") }
        }
        func check() throws {
            try Task.checkCancellation()
            try validate()
            guard shortcut || self.setup.prefersLocal, !saved || self.setup.allowsNavigation(id,mode:mode,temporary:self.live.navigationConsent) else {
                throw Notice("授权已变化，操作已停止")
            }
        }
        try check()
        guard NavigationConsent.App.installed(id) == app else { throw SkyTarget.lost }
        status = "本机执行 · " + app.name
        live.hud.show(status,icon:"desktopcomputer",seconds:8)
        let timing = speechTiming
        speechTiming = timing + (viaModel ? " · 本机执行" : " · 本机直达 · Codex 0 次")
        if case .folder(let place) = plan.action {
            guard let url = FileManager.default.urls(for:place,in:.userDomainMask).first,
                  NSWorkspace.shared.open(url) else { throw Notice("无法打开文件夹") }
            return "本机 · 已请求访达打开" + FileManager.default.displayName(atPath:url.path)
        }
        let pinned = try await SkyTarget.select(id,origin:origin,named:origin?.app.bundleIdentifier != id)
        try check()
        var sidebar:SkySettingsPane.Item?
        let result:String
        switch plan.action {
        case .folder: throw SkyTarget.lost
        case .interface(let plan):
            guard mode == .local, !keepBackground, setup.useMacWork else { throw LiveFocus.changed }
            if plan.named && !Desktop.foreground(pinned.app) {
                guard try await WindowSwitch.raiseAfterComputerUse(id,pinned:pinned) else {throw LiveFocus.changed}
            }
            guard let focus = plan.named ? LiveFocus.capture(readText:false) : origin,
                  pinned.window == focus.window else {throw LiveFocus.changed}
            live.search = nil
            let policy = setup.modelPolicy
            let service = setup.usesModel && policy != .tools ? setup.commandService : nil
            speechTiming = timing + " · 界面导航"
            return try await InterfaceNavigator.run(plan,in:pinned,bound:bound,service:service,recall:live.toolbarRecall,
                point:{self.live.nativeCursor.point($0,step:voiceStep ?? $1,total:voiceStep == nil ? plan.steps.count : nil)},progress:{ index,count in
                let label = plan.steps[index-1].zone == .sidebar ? plan.steps[index-1].label : ""
                let step = voiceStep.map{"第 \($0) 步"} ?? "\(index)/\(count)"
                self.status = (label.isEmpty ? "正在操作 " + app.name : "定位 " + label) + " · " + step
                self.live.hud.show(self.status,icon:"viewfinder",seconds:12)
            },validate:{
                try check()
                guard self.setup.modelPolicy == policy, service == (self.setup.usesModel && policy != .tools ? self.setup.commandService : nil)
                else {throw LiveFocus.changed}
                try focus.checkWindow()
            })
        case .vision(let goal):
            guard mode == .display, setup.useVision, let origin,
                  CFEqual(origin.window,pinned.window), !keepBackground else { throw LiveFocus.changed }
            status = "DiveSky · 正在查看当前窗口"
            live.hud.show(status,icon:"viewfinder",seconds:35)
            speechTiming = timing + " · DiveSky 视觉 · Codex 0 次"
            return try await runVision(goal,origin:origin) {
                try check()
                guard self.setup.useVision else {throw LiveFocus.changed}
                try pinned.validate()
            }
        case .diveSky(let route):
            guard mode == .display, setup.useDiveSky, let origin,
                  CFEqual(origin.window,pinned.window), !keepBackground else { throw LiveFocus.changed }
            speechTiming = timing + " · DiveSky · Codex 0 次"
            try await route.execute(in:origin) {
                try check()
                guard self.setup.useDiveSky else { throw LiveFocus.changed }
                try pinned.validate()
            }
            return "DiveSky · 已执行 " + String(route.steps.count) + " 步"
        case .page, .focus:
            guard mode != .codex, let origin, CFEqual(origin.window,pinned.window) else { throw LiveFocus.changed }
            try origin.checkWindow()
            if case .page(let delta) = plan.action {
                try origin.page(delta)
                return delta > 0 ? "已按向下翻页" : "已按向上翻页"
            }
            _ = try await origin.focusInput()
            return "已定位输入框"
        case .application:
            result = "已打开" + app.name
        case .settings(let pane):
            sidebar = try await pinned.selectPane(pane,validateTask:check)
            result = "已核实「" + pane.name + "」页面"
        case .appearance(let request):
            // Stay in the user's current app. Never replay a preference change.
            return try await pinned.setAppearance(request,validateTask:check)
        case .macWork(var lookup):
            lookup.sidebarOnly = sidebarOnly
            speechTiming = timing + (viaModel ? " · 本机导航" : " · 本机导航 · Codex 0 次")
            guard mode != .codex, !keepBackground, setup.useMacWork else { throw LiveFocus.changed }
            if lookup.bundle == nil {
                guard let origin, origin.window == pinned.window else {throw LiveFocus.changed}
                try origin.checkWindow()
            }
            CodexComputer.log.notice("local-navigation sidebar=\(sidebarOnly,privacy:.public)")
            self.live.search = nil
            let outcome = try await MacWorkNavigation.run(lookup,in:pinned,onSearch:{ context in
                self.live.search = (context,Date().addingTimeInterval(30))
                self.live.searchDraft = draft
                self.live.cancelPrompt()
                self.live.forgetEdit()
            }) {
                try check()
                guard self.setup.useMacWork else { throw LiveFocus.changed }
            }
            guard let draft else {return outcome}
            if live.search != nil { return outcome + "，核对后填草稿" }
            return try await stageDraft(draft,window:pinned.window,validate:check)
        case .button(let key):
            guard let origin, CFEqual(pinned.window,origin.window) else { throw SkyTarget.lost }
            let controls = try await LiveFocus.buttons(in:pinned.window) {
                try Task.checkCancellation()
                try validate()
                try pinned.validate()
            }
            let matches = controls.filter { LocalNavigation.buttonKey($0.name) == key }
            guard matches.count <= 1 else { throw Notice("有多个同名按钮，请指定位置，未点击") }
            guard let match = matches.first else {
                try check()
                if mode == .display { try origin.checkWindow() }
                speechTiming = timing
                return nil
            }
            try check()
            guard let now = LiveFocus.buttonTitle(match.element), LocalNavigation.buttonKey(now) == key,
                  WindowCommand.safeComputerTarget(now,spoken:now) else { throw LiveFocus.changed }
            try pinned.pressNavigation(match.element)
            result = "已点击「" + match.name + "」"
        }
        try check()
        try pinned.validate()
        if !keepBackground {
            guard try await WindowSwitch.raiseAfterComputerUse(id,pinned:pinned) else {
                return "本机 · " + result + " · 未确认窗口置前"
            }
        }
        if case .settings(let pane) = plan.action, !pane.selected(in:pinned.window,matching:sidebar) {
            throw Notice("目标页面已变化，已停止，不重复点击")
        }
        if !keepBackground {
            guard Desktop.foreground(pinned.app) else { return "本机 · " + result + " · 窗口已切换" }
            speechTiming += " · 已置前"
        }
        return "本机 · " + result
    }
}
