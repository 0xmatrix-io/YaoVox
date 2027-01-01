// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import ApplicationServices

/// Some WeChat builds return AX success for an unsupported AXPress. Decide
/// how to act *before* sending, and never issue another action after a press.
@MainActor struct ComposerSubmission {
    static let bundle = "com.tencent.xinWeChat"
    static let codex = "com.openai.codex"
    let app:NSRunningApplication
    let window:AXUIElement
    let field:AXUIElement
    let parent:AXUIElement
    let original:String

    static func capture(field:AXUIElement,app:NSRunningApplication) throws -> Self {
        if app.bundleIdentifier == bundle {
            guard Desktop.get(field,kAXIdentifierAttribute) as? String == "chat_input_field",
                  Desktop.get(field,kAXRoleAttribute) as? String == kAXTextAreaRole else {
                throw Notice("请先聚焦微信聊天输入框，未发送")
            }
        }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        guard Desktop.foreground(app), let window = Desktop.element(root,kAXFocusedWindowAttribute),
              LiveFocus.focusedField(root) == field,
              let parent = Desktop.element(field,kAXParentAttribute),
              let text = Desktop.get(field,kAXValueAttribute) as? String, !text.trimmed.isEmpty else {
            throw Notice("请先聚焦输入框并核对草稿，未发送")
        }
        return Self(app:app,window:window,field:field,parent:parent,original:text)
    }

    private func sameComposer() -> Bool {
        let root = AXUIElementCreateApplication(app.processIdentifier)
        return Desktop.foreground(app) && Desktop.element(root,kAXFocusedWindowAttribute) == window &&
            Desktop.element(field,kAXParentAttribute) == parent &&
            (app.bundleIdentifier != Self.bundle || Desktop.get(field,kAXIdentifierAttribute) as? String == "chat_input_field")
    }

    // Codex may expose a menu button or a stop control in the Send position.
    // A confirmed draft uses one keyboard action and never falls back to a click.
    static func preferredKey(appID:String?,configured:SendKey) -> SendKey? {
        guard appID == codex else { return nil }
        return configured == .automatic ? .enter : configured
    }

    func pressKey(_ key:SendKey,controls:[ComposerAction],validate:() throws -> Void) throws -> String {
        guard key != .automatic else { throw Notice("未指定发送键，保留草稿") }
        if controls.contains(.interrupt), !controls.contains(.followUp) {
            throw Notice("会话正在进行，已保留草稿")
        }
        try Task.checkCancellation()
        try validate()
        guard sameComposer(), LiveFocus.focusedField(AXUIElementCreateApplication(app.processIdentifier)) == field,
              Desktop.get(field,kAXValueAttribute) as? String == original,
              CGEventSource.flagsState(.combinedSessionState).intersection([.maskCommand,.maskControl,.maskAlternate,.maskShift]).isEmpty
        else { throw Notice("输入框已变化或有组合键按住，未发送") }
        try Desktop.sendKey(36,flags:key.flags,app:app)
        return "已按" + key.rawValue
    }

    static func containsHit(_ button:AXUIElement,at point:CGPoint,pid:pid_t) -> Bool {
        var hit:AXUIElement?
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(),Float(point.x),Float(point.y),&hit) == .success,
              let hit else { return false }
        var owner:pid_t = 0
        guard AXUIElementGetPid(hit,&owner) == .success, owner == pid else { return false }
        // The text inside the button covers its centre in WeChat 4.
        return CFEqual(hit,button) ||
            ([kAXStaticTextRole,kAXImageRole].contains(Desktop.get(hit,kAXRoleAttribute) as? String ?? "") &&
             Desktop.element(hit,kAXParentAttribute) == button)
    }

    static func clickOnce(_ button:AXUIElement,app:NSRunningApplication,validate:() throws -> Void) throws {
        guard let rect = Desktop.composerBounds(button), rect.width >= 12, rect.height >= 12,
              rect.width <= 300, rect.height <= 120, rect.midX.isFinite, rect.midY.isFinite else {
            throw Notice("无法定位发送按钮，未发送")
        }
        let p = CGPoint(x:rect.midX,y:rect.midY)
        guard let down = CGEvent(mouseEventSource:nil,mouseType:.leftMouseDown,mouseCursorPosition:p,mouseButton:.left),
              let up = CGEvent(mouseEventSource:nil,mouseType:.leftMouseUp,mouseCursorPosition:p,mouseButton:.left) else {
            throw Notice("无法创建点击事件，未发送")
        }
        for event in [down,up] {
            event.flags = []
            event.setIntegerValueField(.mouseEventClickState,value:1)
        }
        try Task.checkCancellation()
        try validate()
        guard Desktop.foreground(app), NSEvent.pressedMouseButtons == 0,
              Desktop.get(button,kAXEnabledAttribute) as? Bool == true,
              Desktop.get(button,"AXHidden") as? Bool != true,
              Desktop.composerBounds(button) == rect,
              containsHit(button,at:p,pid:app.processIdentifier) else {
            throw Notice("发送按钮被遮挡或已变化，未点击")
        }
        // A process-directed mouse event can be discarded by AppKit. Post
        // one matched pair, with no suspension after the system hit test.
        down.post(tap:.cghidEventTap)
        up.post(tap:.cghidEventTap)
    }

    func press(_ button:AXUIElement,kind:ComposerAction,validate:() throws -> Void) throws {
        func check() throws {
            try validate()
            guard sameComposer(), Desktop.buttonKind(button) == kind,
                  Desktop.get(button,kAXEnabledAttribute) as? Bool == true,
                  Desktop.get(button,"AXHidden") as? Bool != true,
                  Desktop.get(field,kAXValueAttribute) as? String == original else {
                throw Notice("输入框或发送按钮已变化，未发送")
            }
            if app.bundleIdentifier == Self.bundle {
                guard kind == .send, Desktop.element(button,kAXParentAttribute) == parent,
                      let title = Desktop.get(button,kAXTitleAttribute) as? String,
                      ComposerAction.classify(title) == .send else { throw Notice("微信发送按钮不明确，未发送") }
            }
        }
        var actions:CFArray?
        guard AXUIElementCopyActionNames(button,&actions) == .success, let names = actions as? [String] else {
            throw Notice("无法确认发送方式，未发送")
        }
        if names.contains(kAXPressAction) {
            try check()
            guard AXUIElementPerformAction(button,kAXPressAction as CFString) == .success else {
                throw Notice("未能核实发送结果，请检查聊天，未重试")
            }
        } else {
            guard kind == .send, Desktop.get(button,kAXRoleAttribute) as? String == kAXButtonRole,
                  let frame = Desktop.composerBounds(field), let rect = Desktop.composerBounds(button),
                  frame.insetBy(dx:-140,dy:-108).intersects(rect) else { throw Notice("无法确认发送按钮，未点击") }
            try Self.clickOnce(button,app:app,validate:check)
        }
    }

    enum Observation:Equatable { case empty, unchanged, changed, unknown }
    static func observe(original:String,value:String?,count:Int?,codexEditor:Bool = false) -> Observation {
        if codexEditor, value == "\n", count == nil || count == 0 || count == 1 { return .empty }
        guard let value, count == nil || (count == 0) == value.isEmpty else { return .unknown }
        if value.isEmpty { return .empty }
        return value == original ? .unchanged : .changed
    }
    static func waitForClear(_ read:() -> Observation) async throws -> String {
        var previous:Observation = .unknown
        for ms in [60,90,140,200,300,450] {
            try await Task.sleep(for:.milliseconds(ms))
            let current = read()
            if current == .empty && previous == .empty { return "输入框已清空，请以会话记录为准" }
            previous = current
            if current == .changed { break }
        }
        if previous == .unchanged { throw Notice("草稿还在，未确认发送。没有重试") }
        throw Notice("无法核实发送结果，请查看聊天。没有重试")
    }
    func checkOutcome() async throws -> String {
        try await Self.waitForClear {
            guard sameComposer() else { return .changed }
            let value = Desktop.get(field,kAXValueAttribute) as? String
            let count = Desktop.get(field,kAXNumberOfCharactersAttribute) as? Int
            return Self.observe(original:original,value:value,count:count,codexEditor:app.bundleIdentifier == Self.codex)
        }
    }
}
