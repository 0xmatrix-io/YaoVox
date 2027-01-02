import AppKit
import ApplicationServices

/// A push-to-talk transaction is scoped to one foreground process and its window.
@MainActor struct LiveFocus {
    let app:NSRunningApplication
    let window:AXUIElement
    let caret:Caret?
    let field:AXUIElement?
    var marked:Caret? = nil
    var editing:Bool { field != nil }
    var name:String { app.localizedName ?? "当前应用" }
    static let changed = Notice("窗口、光标或文字已变，已停止操作")
    static let unavailable = Notice("请点中可编辑的输入框，识别文字已留在遥控器里")
    static func windowHint() -> String {
        guard AXIsProcessTrusted() else { return "请在系统设置的辅助功能中允许遥声" }
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != getpid(), app.activationPolicy == .regular else {
            return "请先切到需要输入的窗口"
        }
        let name = app.localizedName ?? "当前应用"
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root,0.18)
        var value:CFTypeRef?
        switch AXUIElementCopyAttributeValue(root,kAXFocusedWindowAttribute as CFString,&value) {
        case .apiDisabled: return "无法访问\(name)的辅助功能，请尝试重新打开\(name)"
        case .cannotComplete: return "\(name)暂未响应，请稍后重试"
        default: return "未读到\(name)的当前窗口，请切回要输入的窗口"
        }
    }
    struct Caret {
        let field:AXUIElement
        let text:String
        let offset:Int
        var length:Int = 0
        func same(_ other:Caret) -> Bool {
            CFEqual(field,other.field) && text == other.text && offset == other.offset && length == other.length
        }
    }
    struct Edit {
        let before:LiveFocus
        let after:LiveFocus
        let time:Date
    }
    static func capture(readText:Bool = true,includingSelection:Bool = false) -> LiveFocus? {
        guard AXIsProcessTrusted(), let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              !app.isTerminated, app.activationPolicy == .regular else { return nil }
        let root = Desktop.accessibleRoot(for:app,timeout:0.18)
        guard let window = Desktop.element(root,kAXFocusedWindowAttribute) else { return nil }
        let field = readText ? focusedField(root) : nil
        let state = field.flatMap { readCaret($0,app,includingSelection:includingSelection) }
        // Keep the existing no-selection invariant on every ordinary input path.
        return LiveFocus(app:app,window:window,caret:state?.length == 0 ? state : nil,
                         field:field,marked:state?.length == 0 ? nil : state)
    }
    static func safeApplication(_ bundle:String) -> Bool {
        let appID = bundle.lowercased()
        return !["terminal","iterm","warp-terminal","ghostty","alacritty","wezterm","1password","bitwarden","keychainaccess","com.apple.passwords"].contains(where:appID.contains)
    }
    static func allowed(_ role:String, subrole:String, details:String, appID:String) -> Bool {
        return ["AXTextField","AXTextArea","AXComboBox"].contains(role)
            && !subrole.lowercased().contains("secure")
            && !["password","passcode","密码","密碼","验证码","驗證碼","one-time code","terminal","终端","終端"].contains(where:details.lowercased().contains)
            && safeApplication(appID)
    }
    static func focusedField(_ root:AXUIElement) -> AXUIElement? {
        guard let e = Desktop.element(root,kAXFocusedUIElementAttribute) else { return nil }
        let roles = ["AXTextField","AXTextArea","AXComboBox"]
        if let role = Desktop.get(e,kAXRoleAttribute) as? String, roles.contains(role) { return e }
        // Some web editors focus a child of the actual editable control.
        guard let parent = Desktop.element(e,"AXEditableAncestor"),
              let role = Desktop.get(parent,kAXRoleAttribute) as? String, roles.contains(role) else { return nil }
        return parent
    }
    static func readCaret(_ e:AXUIElement,_ app:NSRunningApplication,includingSelection:Bool = false) -> Caret? {
        guard let role = Desktop.get(e,kAXRoleAttribute) as? String,
              (Desktop.get(e,"AXProtectedContent") as? Bool) != true,
              (Desktop.get(e,kAXEnabledAttribute) as? Bool) != false else { return nil }
        let details = [kAXDescriptionAttribute,kAXTitleAttribute,kAXPlaceholderValueAttribute,kAXIdentifierAttribute]
            .compactMap { Desktop.get(e,$0) as? String }.joined(separator:" ")
        var pid:pid_t = 0
        guard allowed(role,subrole:Desktop.get(e,kAXSubroleAttribute) as? String ?? "",details:details,appID:app.bundleIdentifier ?? ""),
              AXUIElementGetPid(e,&pid) == .success, pid == app.processIdentifier else { return nil }
        let count = Desktop.get(e,kAXNumberOfCharactersAttribute) as? Int
        if let count, count > 100_000 { return nil }
        let value = Desktop.get(e,kAXValueAttribute) as? String
        guard let text = value ?? (count == 0 ? "" : nil), text.utf16.count <= 100_000,
              count != 0 || text.isEmpty, !text.isEmpty || (count ?? 0) == 0 else { return nil }
        var range = CFRange()
        if let r = Desktop.get(e,kAXSelectedTextRangeAttribute) {
            guard CFGetTypeID(r) == AXValueGetTypeID(), AXValueGetValue(r as! AXValue,.cfRange,&range),
                  includingSelection || range.length == 0 else { return nil }
            if range.location == kCFNotFound && text.isEmpty && count == 0 { range.location = 0 }
        } else {
            guard text.isEmpty, (Desktop.get(e,kAXFocusedAttribute) as? Bool) == true else { return nil }
        }
        guard (0...text.utf16.count).contains(range.location),
              (0...(text.utf16.count-range.location)).contains(range.length) else { return nil }
        return Caret(field:e,text:text,offset:range.location,length:range.length)
    }
    func checkWindow() throws {
        guard Desktop.foreground(app), AXIsProcessTrusted(),
              let current = Desktop.element(AXUIElementCreateApplication(app.processIdentifier),kAXFocusedWindowAttribute),
              CFEqual(window,current) else { throw Self.changed }
    }
    func checkCaret() throws -> Caret {
        guard let caret else { throw Self.unavailable }
        try checkWindow()
        guard let field = Self.focusedField(AXUIElementCreateApplication(app.processIdentifier)),
              let current = Self.readCaret(field,app),
              current.same(caret), Desktop.foreground(app) else { throw Self.changed }
        return current
    }
    static func inserted(_ text:String, at offset:Int, in original:String) throws -> String {
        guard (0...original.utf16.count).contains(offset),
              let insertion = String.Index(original.utf16.index(original.utf16.startIndex,offsetBy:offset),within:original),
              insertion == original.endIndex || original.indices.contains(insertion), !text.isEmpty,
              text.utf16.count <= 4096, !text.utf8.contains(0) else { throw Notice("无法在此处插入，请复制识别文字") }
        return original.replacingCharacters(in:insertion..<insertion,with:text)
    }
    func selectRange(_ field:AXUIElement,_ location:Int,_ length:Int) -> Bool {
        var range = CFRange(location:location,length:length)
        guard let selection = AXValueCreate(.cfRange,&range) else { return false }
        return AXUIElementSetAttributeValue(field,kAXSelectedTextRangeAttribute as CFString,selection) == .success
    }
    func isWebEditor(_ field:AXUIElement) -> Bool {
        var node = field
        for _ in 0..<12 {
            guard let parent = Desktop.element(node,kAXParentAttribute) else { break }
            let role = Desktop.get(parent,kAXRoleAttribute) as? String
            if role == "AXWebArea" { return true }
            if role == "AXWindow" { break }
            node = parent
        }
        return false
    }
    static let unsafeKeys = CharacterSet.controlCharacters.union(.newlines).subtracting(CharacterSet(charactersIn:"\u{200d}\u{2028}"))
    static let unicodeLimit = 16
    // Web editors can rebuild their text node between consecutive keyboard events.
    // A single clipboard transaction is preferred whenever one literal event is insufficient.
    static func preferPaste(_ words:String) -> Bool {
        words.utf16.count > unicodeLimit || words.contains(where:\.isNewline)
    }
    static func inputChunks(_ words:String) -> [String]? {
        guard !words.isEmpty, words.rangeOfCharacter(from:unsafeKeys) == nil else { return nil }
        var result:[String] = []
        var next = ""
        for ch in words {
            let size = ch.utf16.count
            guard size <= unicodeLimit else { return nil }
            if next.utf16.count + size > unicodeLimit { result.append(next); next = "" }
            next.append(ch)
        }
        result.append(next)
        return result
    }
    /// Accept a web editor's representation of spaces and line breaks only inside
    /// the new text. Both sides of the old caret must be byte-for-byte UTF-16 matches.
    static func matchesInsertion(before:String, offset:Int, words:String, after:String, caret:Int) -> Bool {
        missingSuffix(original:before,offset:offset,words:words,current:after,caret:caret) == ""
    }

    private func readBack(_ words:String, nativeReplacement:Bool = false) async throws -> LiveFocus {
        guard let c = caret else { throw Self.changed }
        let expected = try Self.inserted(words,at:c.offset,in:c.text)
        var previous:Caret?
        // AX text and selection are often published in separate updates. Only observe
        // during reconciliation. Never retry a keystroke or paste on ambiguous delivery.
        for ms in [25,65,75,110,160,220,280,200] {
            try await Task.sleep(for:.milliseconds(ms))
            try checkWindow()
            guard let view = Self.capture() else { previous = nil; continue }
            guard sameWindow(view) else { throw Self.changed }
            if let field = view.field, !CFEqual(c.field,field) { throw Self.changed }
            guard let after = view.caret else { previous = nil; continue }
            if let last = previous, last.same(after) {
                if remaining(words,at:view) == "" {
                    return view
                }
                // Some native replacements leave the selection at the old insertion
                // point. Move it only after the full text has settled, never on a prefix.
                if nativeReplacement, ms >= 110, after.offset == c.offset, after.text == expected {
                    _ = try view.checkCaret()
                    guard selectRange(after.field,c.offset + words.utf16.count,0) else {
                        throw Notice("文字已写入，请检查光标位置")
                    }
                    return try await readBack(words)
                }
            }
            previous = after
        }
        throw UnconfirmedInput()
    }

    private func pasteOnce(_ words:String) async throws -> Edit? {
        guard Self.preferPaste(words), CGPreflightPostEventAccess(),
              CGEventSource.flagsState(.combinedSessionState).intersection([.maskControl,.maskAlternate,.maskShift,.maskCommand]).isEmpty,
              let paste = try TemporaryPaste.prepare(words,on:.general,validate:{ _ = try checkCaret() })
        else { return nil }
        let updated:LiveFocus
        do {
            try Task.checkCancellation()
            _ = try checkCaret()
            guard paste.ownsContents else { throw Notice("剪贴板已变化，未粘贴") }
            try Desktop.sendKey(9,flags:.maskCommand,app:app)
            // Let the editor fetch the data before restoring the previous clipboard.
            try await Task.sleep(for:.milliseconds(150))
            updated = try await readBack(words)
        } catch {
            try paste.restore()
            throw error
        }
        try paste.restore()
        return Edit(before:self,after:updated,time:Date())
    }

    func insert(_ words:String,assistant:Bool = false,direct:Bool = false) async throws -> Edit {
        let c = try checkCaret()
        _ = try Self.inserted(words,at:c.offset,in:c.text)
        // The Codex composer can be exposed as a native text area with no
        // AXWebArea ancestor. Its input route must not depend on the agent list.
        if app.bundleIdentifier == ComposerSubmission.codex || assistant || isWebEditor(c.field) {
            if !direct, let result = try await pasteOnce(words) { return result }
            // The clipboard might contain sensitive data. Use literal Unicode without
            // any Return key, even when the formatter produced paragraph breaks.
            let literal = direct || Self.preferPaste(words) ? words.replacingOccurrences(of:"\n",with:"\u{2028}") : words
            if let parts = Self.inputChunks(literal) { return try await typeChunks(parts) }
        }
        _ = try checkCaret()
        let selected = AXUIElementSetAttributeValue(c.field,kAXSelectedTextAttribute as CFString,words as CFString)
        if selected != .success {
            // Never replace a nonempty document wholesale. Only edit the verified caret.
            try await Task.sleep(for:.milliseconds(60))
            _ = try checkCaret()
            var writable:DarwinBoolean = false
            if c.text.isEmpty,
               AXUIElementIsAttributeSettable(c.field,kAXValueAttribute as CFString,&writable) == .success,
               writable.boolValue {
                guard AXUIElementSetAttributeValue(c.field,kAXValueAttribute as CFString,words as CFString) == .success else { throw Self.unavailable }
            } else {
                guard let parts = Self.inputChunks(words) else { throw Self.unavailable }
                return try await typeChunks(parts)
            }
        }
        let updated = try await readBack(words,nativeReplacement:true)
        return Edit(before:self,after:updated,time:Date())
    }
    private func typeChunks(_ parts:[String]) async throws -> Edit {
        var current = self
        for part in parts {
            try Task.checkCancellation()
            // Use the last verified snapshot to plan. sendLiteral rechecks it before posting.
            guard let before = current.caret else { throw Self.changed }
            _ = try Self.inserted(part,at:before.offset,in:before.text)
            try current.sendLiteral(part)
            current = try await current.readBack(part)
        }
        guard remaining(parts.joined(),at:current) == "" else { throw UnconfirmedInput() }
        return Edit(before:self,after:current,time:Date())
    }
    func sendLiteral(_ words:String,validate:(() throws -> Void)? = nil) throws {
        guard words.rangeOfCharacter(from:Self.unsafeKeys) == nil,
              CGEventSource.flagsState(.combinedSessionState).intersection([.maskCommand,.maskControl,.maskAlternate]).isEmpty,
              let d = CGEvent(keyboardEventSource:nil,virtualKey:0,keyDown:true),
              let u = CGEvent(keyboardEventSource:nil,virtualKey:0,keyDown:false) else { throw Self.unavailable }
        let chars = Array(words.utf16)
        guard chars.count <= Self.unicodeLimit else { throw Self.unavailable }
        d.flags = []; u.flags = []
        chars.withUnsafeBufferPointer { p in
            d.keyboardSetUnicodeString(stringLength:p.count,unicodeString:p.baseAddress)
            u.keyboardSetUnicodeString(stringLength:p.count,unicodeString:p.baseAddress)
        }
        if let validate {try validate()} else {_ = try checkCaret()}
        d.postToPid(app.processIdentifier); u.postToPid(app.processIdentifier)
    }
    func sameWindow(_ other:LiveFocus) -> Bool {
        app.processIdentifier == other.app.processIdentifier && CFEqual(window,other.window)
    }
    static func undo(_ edit:Edit) async throws {
        guard Date().timeIntervalSince(edit.time) < 90, let old = edit.before.caret else { throw changed }
        let focus = edit.after
        let current = try focus.checkCaret()
        let length = current.offset - old.offset
        var writable:DarwinBoolean = false
        guard length > 0,
              AXUIElementIsAttributeSettable(current.field,kAXSelectedTextAttribute as CFString,&writable) == .success, writable.boolValue,
              focus.selectRange(current.field,old.offset,length) else { throw Notice("此输入框不支持撤销听写") }
        try focus.checkWindow()
        let original = current.text as NSString
        guard let chosen = Desktop.get(current.field,kAXSelectedTextAttribute) as? String,
              chosen == original.substring(with:NSRange(location:old.offset,length:length)),
              AXUIElementSetAttributeValue(current.field,kAXSelectedTextAttribute as CFString,"" as CFString) == .success
        else { _ = focus.selectRange(current.field,current.offset,0); throw changed }
        try await Task.sleep(for:.milliseconds(100))
        _ = try edit.before.checkCaret()
    }
    func page(_ delta:Int) throws {
        try checkWindow()
        try Desktop.sendKey(delta > 0 ? 121 : 116,app:app)
    }
}

extension LiveFocus {
    struct ButtonTarget {
        let element:AXUIElement
        let name:String
        let priority:Int
    }
    static func safeButton(_ raw:String) -> Bool {
        let s = raw.normalized
        return !s.isEmpty && ComposerAction.classify(raw) != .interrupt && !["允许","允許","授权","授權","同意","购买","購買","付款","支付","永久删除","永久刪除","抹掉","清空废纸篓","解锁","安裝","安装","allow","authorize","buy","purchase","erase","install","paynow"].contains(where:s.contains)
    }
    static func buttonTitle(_ e:AXUIElement) -> String? {
        for key in [kAXTitleAttribute,kAXDescriptionAttribute,kAXHelpAttribute] {
            if let text = Desktop.get(e,key) as? String, !text.trimmed.isEmpty { return text.trimmed }
        }
        return nil
    }
    func buttons() async throws -> [ButtonTarget] {
        try await Self.buttons(in:window,validate:{ try self.checkWindow() })
    }
    static func buttons(in window:AXUIElement,validate:() throws -> Void) async throws -> [ButtonTarget] {
        try validate()
        var queue = [window], index = 0, found = [ButtonTarget]()
        var seen = Set<AXUIElement>()
        let start = ProcessInfo.processInfo.systemUptime
        while index < queue.count {
            guard index < 2000, ProcessInfo.processInfo.systemUptime - start < 3 else {
                throw Notice("当前窗口控件过多，请用 TV 导航")
            }
            let e = queue[index]; index += 1
            guard seen.insert(e).inserted else { continue }
            if index % 18 == 0 { await Task.yield(); try validate() }
            let role = Desktop.get(e,kAXRoleAttribute) as? String ?? ""
            if ["AXButton","AXLink","AXRadioButton","AXPopUpButton","AXMenuButton","AXCheckBox","AXMenuItem"].contains(role) {
                guard let name = buttonTitle(e), Self.safeButton(name), name.count < 160,
                      (Desktop.get(e,"AXHidden") as? Bool) != true,
                      !["AXCloseButton","AXMinimizeButton","AXZoomButton","AXFullScreenButton"].contains(Desktop.get(e,kAXSubroleAttribute) as? String ?? ""),
                      (Desktop.get(e,kAXEnabledAttribute) as? Bool) != false else { continue }
                let option = ["AXRadioButton","AXCheckBox","AXMenuItem"].contains(role)
                let next = ["继续","繼續","下一步","确认","確認","提交","完成","确定","確定","ok","next","continue","submit"].contains(name.normalized)
                found.append(ButtonTarget(element:e,name:name,priority:option ? 0 : next ? 1 : role == "AXLink" ? 3 : 2))
                continue
            }
            if ["AXStaticText","AXImage","AXTextArea","AXTextField","AXScrollBar"].contains(role) { continue }
            let visible = Desktop.get(e,kAXVisibleChildrenAttribute) as? [AXUIElement] ?? []
            let children = visible.isEmpty ? (Desktop.get(e,kAXChildrenAttribute) as? [AXUIElement] ?? []) : visible
            queue.append(contentsOf:children.prefix(max(0,2001-queue.count)))
        }
        try validate()
        return found.sorted { $0.priority < $1.priority }
    }
    func findButton(_ label:String) async throws -> ButtonTarget {
        guard Self.safeButton(label) else { throw Notice("此操作需在原窗口手动完成") }
        let matches = try await buttons().filter { WindowCommand.name($0.name) == WindowCommand.name(label) }
        guard let found = matches.first else { throw Notice("没找到这个按钮，请说出完整按钮名") }
        guard matches.count == 1 else { throw Notice("有多个同名按钮，请手动选择") }
        return found
    }
    func click(_ saved:ButtonTarget) async throws -> String {
        let check = try await findButton(saved.name)
        var pid:pid_t = 0
        guard CFEqual(check.element,saved.element), AXUIElementGetPid(check.element,&pid) == .success,
              pid == app.processIdentifier, Desktop.foreground(app) else { throw Self.changed }
        if ComposerAction.classify(check.name) == .send {
            guard let focus = Self.capture(), focus.sameWindow(self), let field = focus.caret?.field else {
                throw Notice("请先聚焦聊天输入框，未发送")
            }
            if app.bundleIdentifier == ComposerSubmission.codex {
                guard focus.isComposer else { throw Self.unavailable }
                return try await Desktop.submitText(field:field,app:app,sendKey:.automatic) { _ = try focus.checkCaret() }
            }
            let chat = try ComposerSubmission.capture(field:field,app:app)
            let controls = Desktop.composerControls(field)
            guard let i = ComposerAction.choose(controls.map(\.1)), controls[i].1 == .send,
                  CFEqual(controls[i].0,check.element) else { throw Self.changed }
            try chat.press(check.element,kind:.send) { _ = try focus.checkCaret() }
            return try await chat.checkOutcome()
        }
        guard AXUIElementPerformAction(check.element,kAXPressAction as CFString) == .success else {
            throw Notice("按钮无法通过辅助功能点击")
        }
        return "已点击「" + check.name + "」"
    }
}
