// SPDX-License-Identifier: GPL-3.0-only
import AppKit
#if canImport(MacWorkAX)
import MacWorkAX
#endif

/// Only a physical key with a live, verified search focus may confirm a result.
/// Never synthesize Return as part of a voice command.
@MainActor struct SearchNavigation {
    let app:NSRunningApplication
    let window:AXUIElement
    let field:AXUIElement
    let query:String

    nonisolated static func isSearch(role:String,subrole:String,id:String,hints:[String]) -> Bool {
        guard ["AXTextArea","AXTextField","AXComboBox"].contains(role), !subrole.lowercased().contains("secure"),
              !["chat_input_field","addressbar","omnibox"].contains(id.lowercased()) else { return false }
        if subrole == "AXSearchField" {return true}
        return hints.contains { ["搜索","搜尋","搜寻","搜尋框","搜索框","search","查找","searchfield"].contains($0.normalized) } ||
            ["search_field","search_input","searchfield","searchbox"].contains(id.lowercased())
    }
    static func capture() -> Self? {
        guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != getpid(),
              let id = app.bundleIdentifier, LiveFocus.safeApplication(id), AXIsProcessTrusted() else { return nil }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root,0.12)
        guard let field = Desktop.element(root,kAXFocusedUIElementAttribute),
              let role = Desktop.get(field,kAXRoleAttribute) as? String,
              ["AXTextArea","AXTextField","AXComboBox"].contains(role) else { return nil }
        func value(_ attribute:String) -> String { Desktop.get(field,attribute) as? String ?? "" }
        let subrole = value(kAXSubroleAttribute)
        let hints = [kAXTitleAttribute,kAXPlaceholderValueAttribute,kAXDescriptionAttribute].map(value)
        guard isSearch(role:role,subrole:subrole,id:value(kAXIdentifierAttribute),hints:hints),
              Desktop.get(field,"AXProtectedContent") as? Bool != true,
              Desktop.get(field,kAXEnabledAttribute) as? Bool != false,
              let window = Desktop.element(root,kAXFocusedWindowAttribute) else { return nil }
        var pid:pid_t = 0
        guard AXUIElementGetPid(field,&pid) == .success, pid == app.processIdentifier else { return nil }
        if let owner = Desktop.element(field,kAXWindowAttribute), owner != window { return nil }
        // WeChat exposes no AXWindow on its search area. A normal editor or
        // a web address bar must never be mistaken for a results chooser.
        guard id == ComposerSubmission.bundle || subrole == "AXSearchField" || role == "AXComboBox" else { return nil }
        return Self(app:app,window:window,field:field,query:value(kAXValueAttribute))
    }
    func same(_ current:Self) -> Bool {
        app.processIdentifier == current.app.processIdentifier && field == current.field &&
        window == current.window && query == current.query
    }
    static func code(_ key:ButtonCode,query:String) -> CGKeyCode? {
        switch key {
        case .center: return query.trimmed.isEmpty || query.contains(where:\.isNewline) ? nil : 36
        case .back: return 53
        case .up: return 126
        case .down: return 125
        default: return nil
        }
    }
    func send(_ key:ButtonCode) throws {
        guard let code = Self.code(key,query:query) else {throw Notice("搜索框为空，未按回车")}
        guard let current = Self.capture(), same(current) else {throw Notice("搜索焦点已变化，未按键")}
        try Desktop.sendKey(code,app:app)
    }
    func verify() async throws -> String {
        #if canImport(MacWorkAX)
        if app.bundleIdentifier == ComposerSubmission.bundle {
            for _ in 0..<5 {
                try await Task.sleep(for:.milliseconds(90))
                guard Desktop.foreground(app),
                      Desktop.element(AXUIElementCreateApplication(app.processIdentifier),kAXFocusedWindowAttribute) == window
                else {break}
                if let nodes = try? MacWork.snapshot(window:window).map(MacWorkContact.Node.init),
                   MacWorkContact.current(nodes) == query.trimmed, Self.capture() == nil {
                    return "已进入「" + query.trimmed + "」"
                }
            }
        }
        #endif
        return "已确认当前搜索项，请核对窗口"
    }
}

extension Controller {
    func handleSearchKey(_ key:ButtonCode) -> Bool {
        guard remote.exclusive, lastSource == "实体", [.center,.up,.down,.back].contains(key) else { return false }
        let pending = live.search
        if let pending, pending.until < Date() { live.search = nil }
        let expected = live.search?.context
        let current = SearchNavigation.capture()
        guard expected != nil || current != nil else { return false }
        live.cancelPrompt()
        live.arrowWindow = nil
        live.forgetEdit()
        guard let current, expected?.same(current) != false else {
            live.search = nil
            endLive("搜索焦点已变化，未操作聊天框",error:true)
            return true
        }
        do {
            try current.send(key)
            switch key {
            case .center:
                let draft = live.searchDraft
                live.search = nil
                performLive {
                    let result = try await current.verify()
                    guard let draft, draft.recipient == current.query else {return result}
                    return try await self.stageDraft(draft,window:current.window) {
                        try Task.checkCancellation()
                        guard self.liveMode,self.remote.exclusive,self.setup.useMacWork else {throw LiveFocus.changed}
                    }
                }
            case .back:
                live.search = nil
                endLive("已按退出搜索")
            default:
                live.search = (current,Date().addingTimeInterval(30))
                status = "搜索结果 · 上下选择，中键打开"
            }
        } catch {
            live.search = nil
            endLive(error.localizedDescription,error:true)
        }
        return true
    }
}
