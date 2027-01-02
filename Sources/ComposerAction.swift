import AppKit

/// A running task can replace the submit button with a stop button in the same spot.
enum ComposerAction:Equatable {
    case interrupt, send, followUp, other
    static func classify(_ raw:String) -> Self {
        let s = String(raw.prefix { $0 != "(" && $0 != "（" }).normalized
        if ["暂停","暫停","停止","结束任务","結束任務","中断","中斷","终止","終止","打断","打斷","取消生成","取消任务","取消任務",
            "stop","pause","interrupt","abort","cancelgeneration","canceltask"].contains(where:s.hasPrefix) { return .interrupt }
        if let open = raw.firstIndex(where: { $0 == "(" || $0 == "（" }) {
            let hint = raw[open...].lowercased().filter { !$0.isWhitespace && !"+-()（）".contains($0) }
            let returns = ["enter","return","回车","回車","↵","⏎"]
            guard ["","ctrl","control","cmd","command","⌘","⌃"].contains(where:{ prefix in
                returns.contains(where:{ hint == prefix + $0 })
            }) else { return .other }
        }
        if ["steer","steerturn","steerconversation","插话","插話","立即插话","立即插話","steernow","引导","引導","调整方向","調整方向"].contains(s) { return .followUp }
        if ["send","sendmessage","sendprompt","sendbutton","sendmessagebutton","chatsendbutton","sendpromptbutton","composersubmitbutton","composersendbutton","submitchatmessage","sendchatmessage",
            "发送","送出","傳送","传送","發送","发送消息","发送信息","发送讯息","發送訊息","發送消息","傳送訊息","傳送消息","送出訊息","发送提问","发送提示词"].contains(s) { return .send }
        return .other
    }
    static func choose(_ actions:[Self]) -> Int? {
        let follow = actions.indices.filter { actions[$0] == .followUp }
        if !follow.isEmpty { return follow.count == 1 ? follow[0] : nil }
        guard !actions.contains(.interrupt) else { return nil }
        let send = actions.indices.filter { actions[$0] == .send }
        return send.count == 1 ? send[0] : nil
    }
}

extension Desktop {
    static func buttonKind(_ item:AXUIElement) -> ComposerAction {
        var names = [kAXTitleAttribute,kAXDescriptionAttribute,kAXHelpAttribute]
            .compactMap { get(item,$0) as? String }.filter { !$0.trimmed.isEmpty }
        for child in (get(item,kAXChildrenAttribute) as? [AXUIElement] ?? []).prefix(4) {
            let role = get(child,kAXRoleAttribute) as? String
            if role == kAXStaticTextRole, let title = get(child,kAXValueAttribute) as? String { names.append(title) }
            if role == kAXImageRole, let title = get(child,kAXDescriptionAttribute) as? String { names.append(title) }
        }
        let ids = [kAXIdentifierAttribute,"AXDOMIdentifier"].compactMap { get(item,$0) as? String }
        let labels = (names + ids).map(ComposerAction.classify)
        if labels.contains(.interrupt) { return .interrupt }
        if names.contains(where:{ name in
            let label = name.normalized
            return ["send","发送","傳送","發送","送出"].contains(where:label.hasPrefix) && ComposerAction.classify(name) == .other
        }) { return .other }
        if labels.contains(.followUp) { return .followUp }
        return labels.contains(.send) ? .send : .other
    }
    static func composerBounds(_ item:AXUIElement) -> CGRect? {
        guard let p = get(item,kAXPositionAttribute),let s = get(item,kAXSizeAttribute),
              CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(p as! AXValue,.cgPoint,&point),AXValueGetValue(s as! AXValue,.cgSize,&size),
              size.width > 0,size.height > 0 else { return nil }
        return CGRect(origin:point,size:size)
    }
    /// Only inspect the composer's surrounding controls. Never scan conversation text.
    static func composerControls(_ field:AXUIElement) -> [(AXUIElement,ComposerAction)] {
        var parent = field, seen:Set<AXUIElement> = [field]
        var found:[(AXUIElement,ComposerAction)] = []
        let nearby = composerBounds(field)?.insetBy(dx:-140,dy:-108)
        let deadline = ProcessInfo.processInfo.systemUptime + 0.45
        outer: for _ in 0..<9 {
            guard let container = element(parent,kAXParentAttribute),
                  let role = get(container,kAXRoleAttribute) as? String,
                  role != "AXApplication" else { break }
            let boundary = role == "AXWindow" || role == "AXWebArea"
            if boundary && nearby == nil { break }
            parent = container
            var stack = [container]
            while let node = stack.popLast() {
                guard seen.insert(node).inserted else { continue }
                if seen.count > 96 || ProcessInfo.processInfo.systemUptime > deadline { break outer }
                guard let role = get(node,kAXRoleAttribute) as? String else { continue }
                if role == "AXButton" || role == "AXMenuButton" {
                    let kind = buttonKind(node)
                    guard kind != .other && get(node,"AXHidden") as? Bool != true else { continue }
                    if let nearby, let frame = composerBounds(node) {
                        guard nearby.intersects(frame) else { continue }
                    } else if boundary { continue }
                    found.append((node,kind))
                } else if node == container || ["AXGroup","AXToolbar","AXGenericElement","AXSection","AXSplitGroup","AXForm","AXScrollArea"].contains(role) {
                    let children = get(node,kAXChildrenAttribute) as? [AXUIElement] ?? []
                    stack.append(contentsOf:children.suffix(48))
                }
            }
            if boundary || !found.isEmpty { break }
        }
        return found
    }
    static func submitText(field:AXUIElement,app:NSRunningApplication,sendKey:SendKey,validate:() throws -> Void) async throws -> String {
        let chat = try ComposerSubmission.capture(field:field,app:app)
        let action = try triggerSubmit(field:field,app:app,sendKey:sendKey,chat:chat,validate:validate)
        let result = try await chat.checkOutcome()
        return action + " · " + result
    }

    private static func triggerSubmit(field:AXUIElement,app:NSRunningApplication,sendKey:SendKey,
                                      chat:ComposerSubmission,validate:() throws -> Void) throws -> String {
        let found = composerControls(field)
        let kinds = found.map(\.1)
        if app.bundleIdentifier == LiveFocus.teliorAgent {
            var hints = Set<SendKey>()
            for item in [field] + found.filter({$0.1 == .send}).map(\.0) {
                for attribute in [kAXPlaceholderValueAttribute,kAXDescriptionAttribute,kAXTitleAttribute,kAXHelpAttribute] {
                    if let label = get(item,attribute) as? String {hints.formUnion(SendKey.hints(label))}
                }
            }
            guard hints.count <= 1 else {throw Notice("发送键提示冲突，已保留草稿")}
            if let key = hints.first ?? (sendKey == .automatic ? nil : sendKey) {
                return try chat.pressKey(key,controls:kinds,validate:validate)
            }
        }
        if let key = ComposerSubmission.preferredKey(appID:app.bundleIdentifier,configured:sendKey) {
            return try chat.pressKey(key,controls:kinds,validate:validate)
        }
        if let i = ComposerAction.choose(kinds) {
            let (button,kind) = found[i]
            try validate()
            var pid:pid_t = 0
            guard foreground(app), AXUIElementGetPid(button,&pid) == .success, pid == app.processIdentifier,
                  get(button,kAXEnabledAttribute) as? Bool == true,
                  get(button,"AXHidden") as? Bool != true, buttonKind(button) == kind
            else { throw Notice("发送按钮已变化，保留草稿") }
            try chat.press(button,kind:kind,validate:validate)
            return kind == .followUp ? "插话" : "发送按钮"
        }
        if !found.isEmpty {
            throw Notice(kinds.contains(.interrupt) ? "会话正在进行，已保留草稿" : "未找到明确的发送按钮，已保留草稿")
        }
        let hints = detectedKeys(field:field,app:app)
        guard hints.count <= 1 else { throw Notice("检测到多个发送快捷键，保留草稿") }
        let key = hints.first ?? sendKey
        guard key != .automatic else { throw Notice("未识别到发送方式，请在高级设置中选择备用键") }
        guard composerControls(field).isEmpty else { throw Notice("对话状态已变化，请重新核对") }
        try validate()
        try Desktop.sendKey(36,flags:key.flags,app:app)
        return (hints.isEmpty ? "已按备用键 " : "已按识别到的 ") + key.rawValue
    }
}

extension SendKey {
    /// Only platform-supplied shortcut hints. Never inspect typed text or message history.
    static func hints(_ raw:String) -> Set<Self> {
        let label = String(raw.prefix(360)).lowercased()
            .replacingOccurrences(of:"command",with:"⌘").replacingOccurrences(of:"cmd",with:"⌘")
            .replacingOccurrences(of:"control",with:"⌃").replacingOccurrences(of:"ctrl",with:"⌃")
            .replacingOccurrences(of:"return",with:"enter").replacingOccurrences(of:"回车",with:"enter")
            .replacingOccurrences(of:"回車",with:"enter").replacingOccurrences(of:"↵",with:"enter")
            .replacingOccurrences(of:"⏎",with:"enter").replacingOccurrences(of:"發送",with:"发送")
            .replacingOccurrences(of:"傳送",with:"发送").replacingOccurrences(of:"送出",with:"发送")
        var result = Set<Self>()
        for clause in label.components(separatedBy:CharacterSet(charactersIn:",，。；;\n、/／|｜")) {
            guard !["shift","alt","option","⇧","⌥","换行","換行","newline","new line","不要","取消"].contains(where:clause.contains) else { continue }
            let hint = clause.filter { !$0.isWhitespace && !"+-()（）:：".contains($0) }
                .replacingOccurrences(of:"enter键",with:"enter").replacingOccurrences(of:"enter鍵",with:"enter")
            let words = ["发送","发送消息","send","sendmessage"]
            for (chord,kind) in [("⌘enter",Self.commandReturn),("⌃enter",.controlReturn),("enter",.enter)] {
                if kind == .enter && (hint.contains("⌃") || hint.contains("⌘")) { continue }
                if words.contains(where: { hint.contains(chord+$0) || hint.contains(chord+"to"+$0) || hint.contains($0+chord) || hint.contains($0+"with"+chord) || hint.contains($0+"by"+chord) }) {
                    result.insert(kind)
                }
            }
        }
        return result
    }
    static func menu(virtualKey:Int,modifiers:Int) -> Self? {
        // AXMenuItemModifiers uses bit 3 to indicate absence of the Command modifier.
        guard virtualKey == 36 || virtualKey == 76 else { return nil }
        switch modifiers {
        case 0: return .commandReturn
        case 8: return .enter
        case 12: return .controlReturn
        default: return nil
        }
    }
    var flags:CGEventFlags {
        switch self {
        case .commandReturn: .maskCommand
        case .controlReturn: .maskControl
        default: []
        }
    }
}
extension Desktop {
    static func detectedKeys(field:AXUIElement,app:NSRunningApplication) -> Set<SendKey> {
        var matches = Set<SendKey>()
        for attribute in [kAXHelpAttribute,kAXPlaceholderValueAttribute,kAXDescriptionAttribute] {
            if let text = get(field,attribute) as? String { matches.formUnion(SendKey.hints(text)) }
        }
        let application = AXUIElementCreateApplication(app.processIdentifier)
        guard let bar = element(application,kAXMenuBarAttribute) else { return matches }
        let deadline = ProcessInfo.processInfo.systemUptime + 0.15
        var pending = [bar]
        var seen = Set<AXUIElement>()
        while let node = pending.popLast(),seen.count < 160,ProcessInfo.processInfo.systemUptime < deadline {
            guard seen.insert(node).inserted else { continue }
            let role = get(node,kAXRoleAttribute) as? String
            if role == "AXMenuItem" {
                guard let title = get(node,kAXTitleAttribute) as? String, ComposerAction.classify(title) == .send,
                      get(node,kAXEnabledAttribute) as? Bool != false else { continue }
                matches.formUnion(SendKey.hints(title))
                if let key = get(node,"AXMenuItemCmdVirtualKey") as? Int,
                   let modifiers = get(node,"AXMenuItemCmdModifiers") as? Int,
                   let chord = SendKey.menu(virtualKey:key,modifiers:modifiers) { matches.insert(chord) }
            } else if role == "AXMenuBar" || role == "AXMenuBarItem" || role == "AXMenu" {
                pending.append(contentsOf:((get(node,kAXChildrenAttribute) as? [AXUIElement]) ?? []).prefix(60))
            }
        }
        return matches
    }
}
