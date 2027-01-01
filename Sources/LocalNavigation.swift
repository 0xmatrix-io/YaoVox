// SPDX-License-Identifier: GPL-3.0-only
import AppKit

/// A local plan must account for the complete utterance. In particular,
/// preferredBundle is only a hint for a compound task, not a launch request.
struct LocalNavigation:Equatable {
    enum Action:Equatable {
        case application
        case folder(FileManager.SearchPathDirectory)
        case settings(SkySettingsPane)
        case button(String)
    }
    let bundle:String
    let action:Action

    static func buttonKey(_ label:String) -> String {
        let key = WindowCommand.name(label)
        switch key {
        case "搜索","搜寻","search": return "搜索"
        case "查找","find": return "查找"
        case "帮助","help": return "帮助"
        case "设置","设定","settings": return "设置"
        default: return key
        }
    }

    @MainActor static func plan(_ request:ScreenCommand,origin:String?) -> Self? {
        let text = request.skyWords
        guard text.count <= 100, !text.contains(where:{$0.isNewline}) else { return nil }
        let settingsID = "com.apple.systempreferences"
        if request.preferredBundle == settingsID,
           let pane = SkySettingsPane.request(text,bundle:settingsID) {
            return Self(bundle:settingsID,action:.settings(pane))
        }
        guard WindowCommand.safeComputerTarget(text,spoken:text) else { return nil }
        if let id = request.launchBundle, LiveFocus.safeApplication(id) {
            return Self(bundle:id,action:.application)
        }
        let line = WindowCommand.name(text)
        // "打开蓝牙" could mean turning the radio on. Require a page noun.
        if let page = line.range(of:#"^(请帮我|帮我|请)?(打开|进入|切到|切换到)"#,options:.regularExpression),
           ["设置","页面","面板","页"].contains(where:line.hasSuffix),
           let pane = SkySettingsPane.request("系统设置" + line[page.upperBound...],bundle:settingsID) {
            return Self(bundle:settingsID,action:.settings(pane))
        }
        if case .open(let name) = WindowCommand.parse(text), let place = FinderPlace.resolve(name), !request.keepBackground {
            return Self(bundle:"com.apple.finder",action:.folder(place))
        }
        guard let origin, LiveFocus.safeApplication(origin), request.preferredBundle == nil,
              !request.needsDisplay, case .press(let label) = WindowCommand.parse(text) else { return nil }
        let key = buttonKey(label)
        // Do not discard qualifiers like "右侧", "第二个", or a second step.
        guard WindowCommand.immediate(key),
              line.range(of:#"^(请帮我|请你帮我|请|帮我|麻烦你)?(在当前窗口|在这个窗口|当前窗口|这个窗口)?(点击一下|点击|点一下|点按|点开|点|按一下|按下|选择)(当前窗口的|这个窗口的|这个|那个)?"# + label + "(按钮)?$",options:.regularExpression) != nil else { return nil }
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
    func directNavigation(_ plan:LocalNavigation,origin:LiveFocus?,mode:ComputerMode,
                          keepBackground:Bool,validate:() throws -> Void) async throws -> String? {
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
            guard setup.prefersLocal, !saved || setup.allowsNavigation(id,mode:mode,temporary:live.navigationConsent) else {
                throw Notice("授权已变化，操作已停止")
            }
        }
        try check()
        guard NavigationConsent.App.installed(id) == app else { throw SkyTarget.lost }
        status = "本机执行 · " + app.name
        live.hud.show(status,icon:"desktopcomputer",seconds:8)
        let timing = speechTiming
        speechTiming = timing + " · 本机直达"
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
        case .application:
            result = "已打开" + app.name
        case .settings(let pane):
            sidebar = try await pinned.selectPane(pane,validateTask:check)
            result = "已核实「" + pane.name + "」页面"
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
            live.stopBackgroundSwitch()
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
