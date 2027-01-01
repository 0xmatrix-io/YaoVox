// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import ApplicationServices

@MainActor struct SkyTarget {
    let app:NSRunningApplication
    let window:AXUIElement
    let root:AXUIElement
    static let lost = Notice("目标窗口已关闭或无法核实，已停止 OpenSkydive")

    /// A named app may already be behind another window. Keep it there
    /// until the task finishes. An implicit target is always the mic-down window.
    static func select(_ id:String,origin:LiveFocus?,named:Bool) async throws -> Self {
        guard AXIsProcessTrusted(), LiveFocus.safeApplication(id), id != Bundle.main.bundleIdentifier else { throw lost }
        if let origin, origin.app.bundleIdentifier == id {
            let target = Self(app:origin.app,window:origin.window,root:root(for:origin.app))
            try target.validate()
            return target
        }
        guard named, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier:id) else { throw lost }
        let active = NSRunningApplication.runningApplications(withBundleIdentifier:id).filter { !$0.isTerminated && $0.activationPolicy == .regular }
        guard active.count <= 1 else { throw Notice("同一应用有多个进程，请在目标窗口按住话筒") }
        if let app = active.first {
            let root = root(for:app)
            if !SkyWindow.windows(root).isEmpty { return try selectWindow(app,root:root) }
        }
        try Task.checkCancellation()
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        let app = try await NSWorkspace.shared.openApplication(at:url,configuration:config)
        guard app.bundleIdentifier == id else { throw lost }
        let root = root(for:app)
        for _ in 0..<40 {
            try Task.checkCancellation()
            guard !app.isTerminated else { throw lost }
            if !SkyWindow.windows(root).isEmpty, let target = try? selectWindow(app,root:root) { return target }
            try await Task.sleep(for:.milliseconds(100))
        }
        throw Notice("没有找到可在后台操作的目标窗口")
    }

    private static func root(for app:NSRunningApplication) -> AXUIElement {
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root,0.20)
        var settable:DarwinBoolean = false
        if AXUIElementIsAttributeSettable(root,"AXManualAccessibility" as CFString,&settable) == .success,
           settable.boolValue, Desktop.get(root,"AXManualAccessibility") as? Bool != true {
            AXUIElementSetAttributeValue(root,"AXManualAccessibility" as CFString,kCFBooleanTrue)
        }
        return root
    }
    private static func selectWindow(_ app:NSRunningApplication,root:AXUIElement) throws -> Self {
        let windows = SkyWindow.windows(root).filter { SkyWindow.isUsable($0,pid:app.processIdentifier) }
        guard let window = Desktop.element(root,kAXFocusedWindowAttribute) ?? Desktop.element(root,kAXMainWindowAttribute)
              ?? (windows.count == 1 ? windows.first : nil) else { throw lost }
        let target = Self(app:app,window:window,root:root)
        try target.validate()
        return target
    }
    func validate() throws {
        guard !app.isTerminated, SkyWindow.isUsable(window,pid:app.processIdentifier),
              SkyWindow.windows(root).contains(where:{ CFEqual($0,window) }) else { throw Self.lost }
        if let field = LiveFocus.focusedField(root),
           let owner = Desktop.element(field,kAXWindowAttribute), CFEqual(owner,window),
           (Desktop.get(field,kAXSubroleAttribute) as? String)?.lowercased().contains("secure") == true {
            throw Notice("密码输入框中不使用 OpenSkydive")
        }
    }
    func descriptor() throws -> SkyWindow {
        try validate()
        guard let id = app.bundleIdentifier,
              let scope = SkyWindow.bind(bundle:id,pid:app.processIdentifier,launch:app.launchDate,
                                          window:window,windows:SkyWindow.windows(root)) else {
            throw Notice("无法区分目标窗口，请移开重叠窗口后重试")
        }
        return scope
    }
}
