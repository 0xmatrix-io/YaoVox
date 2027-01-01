import AppKit
import ApplicationServices

@MainActor enum Desktop {
    // Querying the application role lets Chromium expose basic web controls
    // immediately. Repeated AXManualAccessibility writes restart Electron's
    // two-second timer, so never issue one per caret poll.
    private static var manualRequests:[pid_t:TimeInterval] = [:]
    static func accessibleRoot(for app:NSRunningApplication,timeout:Float) -> AXUIElement {
        let pid = app.processIdentifier
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root,timeout)
        guard get(root,kAXRoleAttribute) as? String == kAXApplicationRole else { return root }
        let now = ProcessInfo.processInfo.systemUptime
        if let last = manualRequests[pid], now - last < 5 { return root }
        var writable:DarwinBoolean = false
        if AXUIElementIsAttributeSettable(root,"AXManualAccessibility" as CFString,&writable) == .success,
           writable.boolValue, get(root,"AXManualAccessibility") as? Bool != true,
           AXUIElementSetAttributeValue(root,"AXManualAccessibility" as CFString,kCFBooleanTrue) == .success {
            manualRequests = manualRequests.filter { now - $0.value < 5 }
            manualRequests[pid] = now
        }
        return root
    }
    struct Field {
        let element: AXUIElement
        let window: AXUIElement
        let app: NSRunningApplication
        let text: String
    }
    static func open(_ destination: Destination) async throws -> NSRunningApplication {
        let file = URL(fileURLWithPath:destination.path)
        guard let bundle = destination.appID else { throw Notice("找不到目标应用，请检查安装位置") }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        let app = try await NSWorkspace.shared.openApplication(at:file,configuration:config)
        guard app.bundleIdentifier == bundle else { throw Notice("打开的应用与目标不一致") }
        for _ in 0..<30 {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier { break }
            try await Task.sleep(for:.milliseconds(70))
        }
        return app
    }
    static func get(_ element:AXUIElement,_ key: String) -> CFTypeRef? {
        var result:CFTypeRef?
        guard AXUIElementCopyAttributeValue(element,key as CFString,&result) == .success else { return nil }
        return result
    }
    static func element(_ root:AXUIElement,_ attribute:String) -> AXUIElement? {
        guard let value = get(root,attribute), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }
    static func foreground(_ app:NSRunningApplication) -> Bool {
        !app.isTerminated && NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier
    }
    private static func inspect(_ app:NSRunningApplication) throws -> Field {
        guard foreground(app) else { throw Notice("目标已失去焦点，未发送") }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root,0.6)
        guard let field = element(root,kAXFocusedUIElementAttribute),
              let window = element(root,kAXFocusedWindowAttribute),
              let role = get(field,kAXRoleAttribute) as? String, ["AXTextArea","AXTextField","AXComboBox"].contains(role),
              (get(field,kAXSubroleAttribute) as? String) != "AXSecureTextField",
              (get(field,kAXSubroleAttribute) as? String) != "AXSearchField",
              (get(field,kAXEnabledAttribute) as? Bool) != false,
              let content = get(field,kAXValueAttribute) as? String else {
            throw Notice("请点中目标对话的空输入框后重试。读不到时可复制草稿")
        }
        let details = [kAXPlaceholderValueAttribute,kAXDescriptionAttribute,kAXTitleAttribute].compactMap {
            get(field,$0) as? String
        }.joined().lowercased()
        guard !["搜索","查找","密码","终端","search","password","terminal","address bar","find in"].contains(where:details.contains)
        else { throw Notice("当前焦点不是对话输入框，未写入") }
        var pid:pid_t = 0
        guard AXUIElementGetPid(field,&pid) == .success, pid == app.processIdentifier else { throw Notice("输入框所属进程不匹配") }
        return Field(element:field,window:window,app:app,text:content)
    }

    static func sendKey(_ key: CGKeyCode, flags:CGEventFlags = [], app:NSRunningApplication) throws {
        guard foreground(app), AXIsProcessTrusted(),
              let down = CGEvent(keyboardEventSource:nil,virtualKey:key,keyDown:true),
              let up = CGEvent(keyboardEventSource:nil,virtualKey:key,keyDown:false)
        else { throw Notice("请允许辅助功能，并让目标窗口保持在前台") }
        down.flags = flags; up.flags = flags
        down.postToPid(app.processIdentifier)
        up.postToPid(app.processIdentifier)
    }

    static func insert(_ dest:Destination, text:String) async throws -> Field {
        guard AXIsProcessTrusted() else {
            let key = "AXTrustedCheckOptionPrompt" as CFString
            _ = AXIsProcessTrustedWithOptions([key:true] as CFDictionary)
            throw Notice("请先允许辅助功能，再试一次")
        }
        let app = try await open(dest)
        try await Task.sleep(for:.milliseconds(300))
        let field = try inspect(app)
        guard field.text.trimmed.isEmpty, foreground(app) else { throw Notice("目标输入框已有内容，保留原文，未写入") }
        let first = AXUIElementSetAttributeValue(field.element,kAXSelectedTextAttribute as CFString,text as CFString)
        if first != .success {
            let check = try inspect(app)
            guard same(check, field), check.text.trimmed.isEmpty,
                  AXUIElementSetAttributeValue(field.element,kAXValueAttribute as CFString,text as CFString) == .success
            else { throw Notice("此输入框不支持自动写入，请复制草稿") }
        }
        try await Task.sleep(for:.milliseconds(190))
        let latest = try inspect(app)
        guard same(latest,field), latest.text.trimmed == text else { throw Notice("无法核对填写结果，请在目标窗口检查，未按回车") }
        return latest
    }
    private static func same(_ a:Field,_ b:Field) -> Bool {
        CFEqual(a.element,b.element) && CFEqual(a.window,b.window) && a.app.processIdentifier == b.app.processIdentifier
    }
    static func confirm(_ saved:Field,sendKey:SendKey) async throws -> String {
        guard !saved.app.isTerminated else { throw Notice("应用已关闭，未发送") }
        if !foreground(saved.app) {
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier else { throw Notice("焦点已切换，未发送") }
            _ = saved.app.activate(options:[])
            try await Task.sleep(for:.milliseconds(200))
        }
        let latest = try inspect(saved.app)
        guard same(latest,saved), latest.text == saved.text, !latest.text.trimmed.isEmpty else { throw Notice("对话或文字已变，未按回车") }
        return try await submitText(field:latest.element,app:saved.app,sendKey:sendKey) {
            let current = try inspect(saved.app)
            guard same(current,saved),current.text == saved.text else { throw LiveFocus.changed }
        }
    }
}
