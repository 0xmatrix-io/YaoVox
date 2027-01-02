// SPDX-License-Identifier: GPL-3.0-only
import AppKit

enum SystemAppearance:String,CaseIterable {
    case light = "浅色", dark = "深色", automatic = "自动"

    enum Request:Equatable {
        case select(SystemAppearance), toggle

        /// Parse the whole instruction. A mention in a question, an app theme
        /// or the first clause of a larger task isn't a system preference.
        static func parse(_ words:String) -> Self? {
            guard words.count <= 72, !words.contains(where:\.isNewline),
                  !words.contains("?"), !words.contains("？") else { return nil }
            let line = WindowCommand.name(words)
            guard line.contains("色") || line.contains("模式") || line.contains("外观") || line.contains("主题") else { return nil }
            let start = #/
                ^(?:麻烦你帮我|麻烦帮我|请你帮我|请帮我|帮我|给我|麻烦你|请你|请)?
                (?:打开系统设[置定](?:然后|再)?(?:把|将)?|(?:把|将|在)?(?:我的)?(?:macos|mac|电脑|苹果电脑)?(?:系统设[置定](?!成|为)|系统|设[置定](?!成|为))?)
                (?:里面|里|中)?(?:的)?(?:(?:那个|这个)(?=深浅色|外观|主题))?(?:帮我)?
                /#
            guard let prefix = line.prefixMatch(of:start) else { return nil }
            var command = String(line[prefix.range.upperBound...])
            // A short press can finish before the live walker visits the pane.
            // Accept an explicit appearance destination, never an app theme.
            if let pane = command.prefixMatch(of:#/^打开外观(?:界面|页面)?(?:然后|再)?(?:帮我)?(?=切换到|切换成|调成|调为|改成|改为|换成|设置成|设为)/#) {
                command.removeSubrange(pane.range)
            }
            if command.wholeMatch(of:/(?:切换|切换一下|切换下)(?:系统)?(?:深浅色|浅深色|明暗)(?:模式|外观|主题)?/) != nil {
                return .toggle
            }
            let subject = #/^(?:外观(?:设置|模式)?|主题|深浅色(?:模式)?|颜色|(?:深色|浅色|暗色)(?:模式|外观)?)(?=改|调|换|切|设|变)/#
            if let match = command.prefixMatch(of:subject) { command.removeSubrange(match.range) }
            if command.wholeMatch(of:/(?:关闭|关掉|退出)(?:深色|暗色|黑暗)模式/) != nil { return .select(.light) }
            let change = #/^(?:切换到|切换成|切换为|切换至|切换回|切到|切成|切回|切换|改成|改为|改回|换成|换为|换到|换回|调成|调为|调到|调回|设置为|设置成|设为|设成|变成|变回|打开|启用|开启|使用)(?:系统)?/#
            let verb = command.prefixMatch(of:change)
            if let verb { command.removeSubrange(verb.range) }
            if ["自动外观","外观自动","自动模式","自动切换深浅色"].contains(command) ||
                (command == "自动" && (line.contains("外观") || line.contains("深浅色"))) {
                return .select(.automatic)
            }
            let explicit = command.hasSuffix("模式") || command.hasSuffix("外观") || command.hasSuffix("主题")
            guard explicit || verb != nil else { return nil }
            if explicit { command.removeLast(2) }
            switch command {
            case "深色","暗色","深色系","黑暗": return .select(.dark)
            case "浅色","亮色","浅色系","明亮": return .select(.light)
            default: return nil
            }
        }

        func target(selected:SystemAppearance,isDark:Bool) -> SystemAppearance {
            switch self {
            case .select(let style): return style
            case .toggle: return (selected == .dark || (selected == .automatic && isDark)) ? .light : .dark
            }
        }
    }

    /// The localized descriptions of the three appearance buttons are
    /// different from the unlabeled icon-style choices on the same pane.
    static func button(_ label:String) -> Self? {
        let key = WindowCommand.name(label)
        if key == "浅色" || key == "light" || key.contains("浅色外观") || key.contains("lightappearance") { return .light }
        if key == "深色" || key == "dark" || key.contains("深色外观") || key.contains("darkappearance") { return .dark }
        if key == "自动" || key == "auto" || (key.contains("自动") && key.contains("外观")) ||
            (key.contains("automatic") && key.contains("appearance")) { return .automatic }
        return nil
    }
}

extension SkyTarget {
    private struct AppearanceChoices {
        let buttons:[SystemAppearance:AXUIElement]
        let selected:SystemAppearance
    }

    // Match the group, never a fixed position. Stay out of the sidebar
    // and nested preview content on the Appearance page.
    private func appearanceChoices() -> AppearanceChoices? {
        var queue = [window], index = 0
        while index < min(queue.count,48) {
            let group = queue[index]
            index += 1
            let children = Desktop.get(group,kAXChildrenAttribute) as? [AXUIElement] ?? []
            var choices = [SystemAppearance:AXUIElement]()
            for child in children {
                switch Desktop.get(child,kAXRoleAttribute) as? String {
                case "AXSplitGroup","AXGroup","AXScrollArea": queue.append(child)
                case "AXButton":
                    guard let label = LiveFocus.buttonTitle(child), let key = SystemAppearance.button(label) else { continue }
                    guard choices.updateValue(child,forKey:key) == nil else { return nil }
                default: break
                }
            }
            guard choices.count == SystemAppearance.allCases.count else { continue }
            let selected = choices.filter { Desktop.get($0.value,kAXSelectedAttribute) as? Bool == true }
            guard selected.count == 1, let current = selected.keys.first else { return nil }
            return AppearanceChoices(buttons:choices,selected:current)
        }
        return nil
    }

    private func pressAppearance(_ style:SystemAppearance,choices:AppearanceChoices) throws {
        guard let button = choices.buttons[style] else { throw Self.lost }
        var pid:pid_t = 0
        // On macOS 27 these buttons can omit AXWindow. Revalidate containment
        // through the pinned window's children and reject a conflicting owner.
        try Task.checkCancellation()
        try validate()
        if let owner = Desktop.element(button,kAXWindowAttribute), !CFEqual(owner,window) { throw Self.lost }
        var actions:CFArray?
        guard AXUIElementGetPid(button,&pid) == .success, pid == app.processIdentifier,
              let fresh = appearanceChoices(), fresh.selected == choices.selected,
              let found = fresh.buttons[style], CFEqual(found,button),
              Desktop.get(button,kAXEnabledAttribute) as? Bool == true,
              Desktop.get(button,"AXHidden") as? Bool != true,
              AXUIElementCopyActionNames(button,&actions) == .success,
              (actions as? [String])?.contains(kAXPressAction) == true else {
            throw Notice("外观选项已变化或不可用，未更改")
        }
        guard AXUIElementPerformAction(button,kAXPressAction as CFString) == .success else {
            throw Notice("未能确认系统外观，已停止，不重复点击")
        }
    }

    func setAppearance(_ request:SystemAppearance.Request,validateTask:() throws -> Void) async throws -> String {
        guard app.bundleIdentifier == "com.apple.systempreferences" else { throw Self.lost }
        let pane = SkySettingsPane.appearance
        let item = try await selectPane(pane,validateTask:validateTask)
        func checkPage() throws {
            try validateTask()
            try validate()
            guard pane.selected(in:window,matching:item) else { throw Self.lost }
        }
        var choices = appearanceChoices()
        for _ in 0..<15 where choices == nil {
            try await Task.sleep(for:.milliseconds(60))
            try checkPage()
            choices = appearanceChoices()
        }
        guard let choices else { throw Notice("未能核实外观选项，未更改，也未交给 Codex") }
        let style = request.target(selected:choices.selected,isDark:NSApp.effectiveAppearance.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua)
        try checkPage()
        if style == choices.selected { return "本机 · 系统外观已是" + style.rawValue }
        guard let button = choices.buttons[style], let label = LiveFocus.buttonTitle(button),
              SystemAppearance.button(label) == style, let current = choices.buttons[choices.selected],
              Desktop.get(current,kAXSelectedAttribute) as? Bool == true else { throw Self.lost }
        try pressAppearance(style,choices:choices)
        for _ in 0..<24 {
            try await Task.sleep(for:.milliseconds(50))
            try checkPage()
            if appearanceChoices()?.selected == style { return "本机 · 系统外观已切换为" + style.rawValue }
        }
        throw Notice("未能核实系统外观，已停止，不重复点击")
    }
}
