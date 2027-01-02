import AppKit
import ApplicationServices

extension LiveFocus {
    static let teliorAgent = "app.telior.agent"
    static func sessionHost(_ id:String?) -> Bool {
        id == ComposerSubmission.codex || id == teliorAgent
    }

    static func sessionEditor(appID:String?,role:String,details:String,classes:[String]) -> Bool {
        guard sessionHost(appID),role == "AXTextArea" || role == "AXTextField" else {return false}
        if appID == teliorAgent {
            return classes.contains("bbs-chat-tray__field") || details.contains("描述任务") ||
                details.contains(" 排队，") || details.contains(" 插入，") || details.trimmed == "跟进"
        }
        return classes.contains("ProseMirror") || details.lowercased().contains("codex") ||
            details.lowercased().contains("follow-up") || details.contains("后续问题") || details.contains("後續問題")
    }
    func sessionField(_ field:AXUIElement) -> Bool {
        let role = Desktop.get(field,kAXRoleAttribute) as? String ?? ""
        guard rank(field,role:role) != nil else {return false}
        let details = [kAXPlaceholderValueAttribute,kAXDescriptionAttribute,kAXHelpAttribute]
            .compactMap { Desktop.get(field,$0) as? String }.joined(separator:" ")
        return Self.sessionEditor(appID:app.bundleIdentifier,role:role,details:details,
                                  classes:Desktop.get(field,"AXDOMClassList") as? [String] ?? [])
    }
    // Choose from text controls in the front window, without reading chat or document contents.
    static func inputRank(role:String,subrole:String,details:String,appID:String) -> Int? {
        guard allowed(role,subrole:subrole,details:details,appID:appID), role != "AXComboBox",
              subrole != "AXSearchField" else { return nil }
        let label = details.lowercased()
        guard !["search","find in","搜索","搜尋","查找","查詢","搜寻","address bar","omnibox","location bar",
                "地址栏","網址","网址","urlbar","账号","帳號","用户名","username","邮箱地址","email address",
                "passcode","verification code","验证码","otp code"].contains(where:label.contains) else { return nil }
        let chat = ["发消息","發送訊息","发送消息","輸入訊息","输入消息","發訊息","说点什么","提问","提問","对话","對話","聊天",
                    "与 codex","與 codex","協作","协作","给助手","回复","回覆","message","ask ","chat","composer",
                    "描述任务","描述任務","输入信息","輸入信息","prompt","message-input","chat_input_field","写消息","撰写消息","傳送訊息","输入你的问题","輸入問題","reply","tell ","follow-up","follow up","what would you like"].contains(where:label.contains)
        return (chat ? 10 : 0) + (role == "AXTextArea" ? 2 : 1)
    }

    static func bestInput(_ scores:[Int]) -> Int? {
        guard let best = scores.max(), let index = scores.firstIndex(of:best),
              index == scores.lastIndex(of:best) else { return nil }
        return index
    }

    private func rank(_ e:AXUIElement,role:String) -> Int? {
        var pid:pid_t = 0
        guard ["AXTextField","AXTextArea"].contains(role),
              AXUIElementGetPid(e,&pid) == .success, pid == app.processIdentifier,
              Desktop.get(e,"AXProtectedContent") as? Bool != true,
              Desktop.get(e,kAXEnabledAttribute) as? Bool != false,
              Desktop.get(e,"AXEditable") as? Bool != false,
              Desktop.get(e,"AXHidden") as? Bool != true else { return nil }
        let details = [kAXTitleAttribute,kAXDescriptionAttribute,kAXIdentifierAttribute,"AXDOMIdentifier",kAXPlaceholderValueAttribute,kAXHelpAttribute]
            .compactMap { Desktop.get(e,$0) as? String }.joined(separator:" ")
        return Self.inputRank(role:role,subrole:Desktop.get(e,kAXSubroleAttribute) as? String ?? "",
                              details:details,appID:app.bundleIdentifier ?? "")
    }

    private func findInput(sessionOnly:Bool) async throws -> AXUIElement? {
        var stack = [window]
        var seen = Set<AXUIElement>()
        var fields:[(field:AXUIElement,score:Int)] = []
        let stop = ProcessInfo.processInfo.systemUptime + 2.0
        while let node = stack.popLast() {
            guard seen.insert(node).inserted else { continue }
            if seen.count > 1200 || ProcessInfo.processInfo.systemUptime > stop {
                if fields.contains(where:{$0.score >= 10}) { break }
                throw Notice("窗口控件较多，请点一下要输入的位置")
            }
            if seen.count % 16 == 0 { await Task.yield(); try checkWindow() }
            let role = Desktop.get(node,kAXRoleAttribute) as? String ?? ""
            if role == "AXTextField" || role == "AXTextArea" {
                if sessionOnly && !sessionField(node) {continue}
                if let score = rank(node,role:role) { fields.append((node,score)) }
                continue
            }
            if ["AXStaticText","AXButton","AXImage","AXLink","AXScrollBar","AXMenu","AXMenuBar","AXCheckBox",
                "AXRadioButton","AXComboBox","AXToolbar","AXTabGroupButton","AXSlider"].contains(role) { continue }
            let visible = Desktop.get(node,kAXVisibleChildrenAttribute) as? [AXUIElement] ?? []
            let children = visible.isEmpty ? (Desktop.get(node,kAXChildrenAttribute) as? [AXUIElement] ?? []) : visible
            // Process the bottom of a conversation first, before scrolling history.
            stack.append(contentsOf:children.suffix(1200))
        }
        guard !fields.isEmpty else { return nil }
        guard let best = Self.bestInput(fields.map(\.score)) else { throw Notice("有多个输入框，请点一下要用的那个") }
        if fields[best].score == 1, Desktop.composerControls(fields[best].field).isEmpty,
           Desktop.detectedKeys(field:fields[best].field,app:app).isEmpty {
            throw Notice("没有明确的聊天输入框，请手动定位")
        }
        return fields[best].field
    }

    var isComposer:Bool {
        guard let e = caret?.field, let role = Desktop.get(e,kAXRoleAttribute) as? String else { return false }
        return rank(e,role:role) != nil
    }

    // A blank Codex composer can have no send button or shortcut hint yet.
    var isCodexComposer:Bool {
        guard app.bundleIdentifier == ComposerSubmission.codex, let field = caret?.field,
              let role = Desktop.get(field,kAXRoleAttribute) as? String, let score = rank(field,role:role) else { return false }
        let classes = Desktop.get(field,"AXDOMClassList") as? [String] ?? []
        return score >= 10 || (role == "AXTextArea" && classes.contains("ProseMirror"))
    }

    func focusInput(sessionOnly:Bool = false) async throws -> LiveFocus {
        try checkWindow()
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root,0.16)
        // On cold start Electron may publish the window before the web
        // controls. Retry discovery only, never the focus action.
        var before = Desktop.element(root,kAXFocusedUIElementAttribute)
        var target:AXUIElement?
        var delays = LiveSession.focusDelays.makeIterator()
        let web = Desktop.get(root,"AXManualAccessibility") != nil
        repeat {
            try Task.checkCancellation()
            if sessionOnly,let field = Self.focusedField(root),!sessionField(field) {throw Self.changed}
            if let field = Self.focusedField(root),
               rank(field,role:Desktop.get(field,kAXRoleAttribute) as? String ?? "") != nil,
               let current = Self.capture(), sameWindow(current), current.caret?.field == field { return current }
            target = try await findInput(sessionOnly:sessionOnly)
            guard target == nil, web, before == nil, let delay = delays.next() else { break }
            try await Task.sleep(for:.milliseconds(delay))
            try checkWindow()
            before = Desktop.element(root,kAXFocusedUIElementAttribute)
        } while true
        guard let target else { throw Notice("没有找到对话框，请点一下要输入的位置") }
        try Task.checkCancellation()
        if sessionOnly && !sessionField(target) {throw Self.changed}
        try checkWindow()
        guard before == Desktop.element(root,kAXFocusedUIElementAttribute),
              rank(target,role:Desktop.get(target,kAXRoleAttribute) as? String ?? "") != nil else { throw Self.changed }
        // Do not press Return or replace an existing draft. Verify focus after the AX call.
        AXUIElementSetAttributeValue(target,kAXFocusedAttribute as CFString,kCFBooleanTrue)
        for delay in [45,80,145,240] {
            try await Task.sleep(for:.milliseconds(delay))
            try checkWindow()
            if let current = Self.capture(), sameWindow(current), current.caret?.field == target { return current }
            if let field = Self.focusedField(root), field != target && field != before { throw Self.changed }
        }
        if Self.focusedField(root) == target { throw Notice("请取消文字选区，或点一下要输入的位置") }
        throw Notice("该对话框没有接受焦点，请点一下要输入的位置")
    }
}

extension Controller {
    func focusConversation() {
        guard remote.exclusive, lastSource == "实体" else { return }
        guard let focus = LiveFocus.capture(readText:false) else {
            endLive(LiveFocus.windowHint(),error:true); return
        }
        status = "正在定位对话框"
        performLive {
            let focused = try await focus.focusInput()
            guard self.prepareCenterSend(focused,source:"输入框已聚焦") else { return "输入框已聚焦，按住话筒说话" }
            return ""
        }
    }
}

enum CenterSubmission:Equatable {
    case empty, review, send

    // An empty field may have been filled manually since the first center press.
    // Once a draft was visible, changes require a fresh press after review.
    static func decide(initial:String,current:String) -> Self {
        if current.trimmed.isEmpty { return .empty }
        if !initial.trimmed.isEmpty && current != initial { return .review }
        return .send
    }
}
