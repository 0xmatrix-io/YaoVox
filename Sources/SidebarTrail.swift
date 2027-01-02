// SPDX-License-Identifier: GPL-3.0-only
import AppKit

/// Spoken destinations in a single sidebar. The path is parsed in full before
/// launching anything. Only the window's current rows can supply an action.
@MainActor enum SidebarTrail {
    nonisolated static let settings = "com.apple.systempreferences"

    static func parse(_ words:String,origin:String?,partial:Bool = false,continuing:Bool = false,resolve:(String)->String?) -> LocalNavigation? {
        guard words.count <= 5000, !words.contains(where:\.isNewline), !SpokenTarget.cancelled(words),
              !words.contains("://") else {return nil}
        var text = WindowCommand.name(words)
        let explicitSettings = text.prefixMatch(of:#/^(?:请帮我|麻烦你|帮我|请)?(?:打开|切到|进入|切换到|在)?系统设[置定](?:里面|里|中)?/#)
        var id = origin
        var named = false
        if let prefix = explicitSettings {
            id = settings
            named = true
            text.removeSubrange(prefix.range)
        } else if let prefix = text.prefixMatch(of:#/^(?:请帮我|帮我|请)?(?:打开|切到|切换到|在)(.{1,26}?)(?:里面|里|中)?(?:的)?(?=侧栏|侧边栏|导航栏)/#) {
            guard let app = resolve(String(prefix.1)) else {return nil}
            id = app
            named = true
            text.removeSubrange(prefix.range)
        }
        guard let id,!id.isEmpty,id != Bundle.main.bundleIdentifier,LiveFocus.safeApplication(id),
              id == settings || continuing || Sidebar.requested(text) else {return nil}
        if continuing {
            text = text.replacingOccurrences(of:#"^(?:请帮我|帮我|请)?(?:去到|去|到|换到|回到)"#,with:"选",options:.regularExpression)
        }
        // Keep discourse markers separate from labels, even when ASR omits punctuation.
        text = text.replacingOccurrences(of:#"(?:打开|进入)(?:这个|该)?(?:界面|页面)(?:之后|以后|后)"#,with:"然后",options:.regularExpression)
        text = text.replacingOccurrences(of:#"(?:你现在|现在|接下来)(?:再|在)?(?=选择|选中|切到|切换到|按到|调到|进入)"#,with:"然后",options:.regularExpression)
        text = text.replacingOccurrences(of:#"(?:接着|随后|接下来|之后|然后|再(?=选|调|按|切|跳|进入|打开|点|找))+"#,with:"\n",options:.regularExpression)
        let parts = text.split(separator:"\n",omittingEmptySubsequences:false)
        guard !parts.isEmpty,parts.count > 1 || id == settings || partial else {return nil}
        var steps:[InterfacePlan.Step] = []
        for (index,part) in parts.enumerated() {
            let expression = #/^(?:先|请|帮我)?(?:侧边栏|侧栏|导航栏)?(?:选择到|选中|选择|选到|选|打开|找到|按到|调到|跳到|转到|切到|切换到|进入|点击)(?:侧边栏|侧栏|导航栏)?(?:的)?([\p{L}\p{N}]{1,32}?)(?:界面|介面|页面|面板|那一项|这一项)?$/#
            guard let m = part.wholeMatch(of:expression) else {
                if partial && index == parts.count-1 && !steps.isEmpty {break}
                return nil
            }
            let label = String(m.1)
            guard InterfacePlan.position(in:label) == nil,InterfacePlan.safe(label),!SpokenTarget.unresolved(label),
                  !["第","然后","打开","切到","选择","再按","一下","开关","关掉","关机","开启","设备","找到","点击","后台","拨打","注销","先别"].contains(where:label.contains)
            else {return nil}
            if parts.count == 1, !named && !continuing && !Sidebar.requested(words),
               !(partial && id == settings && label == "外观") {return nil}
            if parts.count == 1, explicitSettings != nil, !["蓝牙","bluetooth","wifi","一般","通用","外观","电源","电池","辅助设置","辅助功能","辅助使用"].contains(label),
               !["页面","界面","面板"].contains(where:part.hasSuffix) {return nil}
            steps.append(.init(words:String(part),zone:.sidebar,position:nil,label:label,expanded:nil))
        }
        guard !steps.isEmpty,!zip(steps,steps.dropFirst()).contains(where:{$0.label == $1.label}) else {return nil}
        return LocalNavigation(bundle:id,action:.interface(.init(steps:steps,named:named)))
    }

    static func label(_ raw:String,app:String) -> String {
        let name = WindowCommand.name(raw)
        guard app == settings else {return name}
        switch name {
        case "电源","电池","battery","energysaver","节能": return "电池"
        case "辅助设置","辅助使用","辅助功能","accessibility": return "辅助功能"
        case "general","一般","通用": return "一般"
        case "bluetooth","蓝牙": return "蓝牙"
        default: return name
        }
    }

    struct Missing:LocalizedError {
        let page:String
        var errorDescription:String? {"在设置侧栏中找不到「" + page + "」，未操作"}
    }

    // System Settings exposes real AXButtons under AXRow/AXCell, with the
    // selection on the row. Never match a toggle or a device in the detail pane.
    static func selectPage(_ page:String,in target:SkyTarget,point:(CGRect)->Void = {_ in},validate:() throws -> Void) async throws {
        let expected = label(page,app:settings)
        func children(_ item:AXUIElement) -> [AXUIElement] { Desktop.get(item,kAXChildrenAttribute) as? [AXUIElement] ?? [] }
        func role(_ item:AXUIElement) -> String {Desktop.get(item,kAXRoleAttribute) as? String ?? ""}
        func matches(_ button:AXUIElement) -> Bool {
            guard role(button) == kAXButtonRole, Desktop.element(button,kAXWindowAttribute) == target.window,
                  let id = Desktop.get(button,kAXIdentifierAttribute) as? String,id.hasPrefix("com.apple.settings."),
                  let title = (Desktop.get(button,kAXDescriptionAttribute) as? String) ?? (Desktop.get(button,kAXTitleAttribute) as? String)
            else {return false}
            return label(title,app:settings) == expected
        }
        func lookup() throws -> (AXUIElement,AXUIElement,AXUIElement)? {
            var queue = [target.window]
            for _ in 0..<160 {
                guard !queue.isEmpty else {return nil}
                let node = queue.removeFirst()
                guard role(node) == kAXOutlineRole,
                      Desktop.get(node,kAXIdentifierAttribute) as? String == "com.apple.settings.sidebar.collectionView"
                else { queue += children(node);continue }
                var hit:(AXUIElement,AXUIElement,AXUIElement)?
                for row in children(node) where role(row) == kAXRowRole {
                    for cell in children(row) {
                        for button in children(cell) where matches(button) {
                            guard hit == nil else {throw InterfaceState.ambiguous}
                            hit = (node,row,button)
                        }
                    }
                }
                return hit
            }
            return nil
        }
        try validate()
        var choice = try lookup()
        for _ in 0..<4 where choice == nil {
            try await Task.sleep(for:.milliseconds(90))
            try validate()
            choice = try lookup()
        }
        guard let (outline,row,button) = choice else {throw Missing(page:page)}
        func selected() -> Bool {
            guard Desktop.get(row,kAXSelectedAttribute) as? Bool == true,matches(button) else {return false}
            if let selected = Desktop.get(outline,kAXSelectedRowsAttribute) as? [AXUIElement] {
                return selected.count == 1 && selected[0] == row
            }
            guard let title = Desktop.get(target.window,kAXTitleAttribute) as? String else {return false}
            return label(title,app:settings) == expected
        }
        try validate()
        if let frame = Desktop.composerBounds(button) {point(frame)}
        if selected() {return}
        guard matches(button),Desktop.get(row,kAXSelectedAttribute) as? Bool != true else {throw LiveFocus.changed}
        try target.pressNavigation(button)
        for _ in 0..<20 {
            try await Task.sleep(for:.milliseconds(65))
            try validate()
            if selected() {return}
        }
        throw Notice("未核实「" + page + "」页面，已停止，不重复点击")
    }
}
