// SPDX-License-Identifier: GPL-3.0-only
// Compiled into the optional pinned OpenSkydive helper; all access is
// scoped to one user-approved window, including while it is in the background. No screen captures.
import AppKit
import ApplicationServices

extension Toolbox {
    static let exposed = ["observe","click","act","find"]
    static let summary = """
    OpenSkydive navigation. The host has pinned one approved window. It may be behind other apps. Use observe or find for its controls.
    Prefer click with a visible name or e-id, or act with several known click steps. Verify the returned outline.
    No coordinates, input, global shortcuts, screenshots or other apps. Stop on an error.
    """
    var limitedDefinitions:[JSON] {
        definitions.filter { Self.exposed.contains($0["name"] as? String ?? "") }.map { def in
            var limited = def
            guard let name = def["name"] as? String else { return def }
            if name == "observe" || name == "click" || name == "act" {
                let target:JSON = ["type":"string","description":"Visible control text or observed element id."]
                let step:JSON = ["type":"object","properties":["action":["type":"string","enum":["click"]],"target":target] as JSON,"required":["action","target"]]
                let properties:JSON = name == "act" ? ["steps":["type":"array","items":step,"maxItems":5] as JSON] : name == "click" ? ["target":target] : [:]
                limited["inputSchema"] = ["type":"object","properties":properties,"required":Array(properties.keys),"additionalProperties":false] as JSON
                limited["description"] = name == "observe" ? "Read the pinned window controls, without image." :
                    name == "act" ? "Run 1-5 named control click steps. Returns final controls." : "Click one named control and return controls."
            }
            return limited
        }
    }
    // The helper is a private, single-task MCP server. Its stdio loop runs
    // serially. Once bound, a closed window is never replaced by another.
    private static var pinned:BoundWindow?
    private final class BoundWindow {
        let app:NSRunningApplication
        let root:AXUIElement
        let window:AXUIElement
        let path:String
        let token:Data
        let pane:SkySettingsPane?
        init?(_ path:String) {
            guard let token = FileManager.default.contents(atPath:path),
                  let key = try? JSONDecoder().decode(SkyWindow.self,from:token),
                  key.pid > 0, let app = NSRunningApplication(processIdentifier:key.pid),
                  app.bundleIdentifier == key.bundle, app.launchDate == key.launch,
                  key.pane == nil || key.bundle == "com.apple.systempreferences" else { return nil }
            let root = AX.application(key.pid)
            guard let window = key.resolve(in:AX.windows(root)) else { return nil }
            self.app = app; self.root = root; self.window = window
            self.path = path; self.token = token; self.pane = key.pane
        }
        func current() -> Bool {
            guard !app.isTerminated, FileManager.default.contents(atPath:path) == token,
                  SkyWindow.isUsable(window,pid:app.processIdentifier),
                  AX.windows(root).contains(where:{ CFEqual($0,window) }) else { return false }
            if let field = AX.focusedElement(root), let owner = AX.element(field,kAXWindowAttribute),
               CFEqual(owner,window), AX.attribute(field,kAXSubroleAttribute) as? String == kAXSecureTextFieldSubrole { return false }
            return true
        }
        func contains(_ element:AXUIElement) -> Bool {
            var pid:pid_t = 0
            guard AXUIElementGetPid(element,&pid) == .success, pid == app.processIdentifier else { return false }
            if let owner = AX.element(element,kAXWindowAttribute) { return CFEqual(owner,window) }
            var node = element
            for _ in 0..<60 {
                if CFEqual(node,window) { return true }
                guard let parent = AX.element(node,kAXParentAttribute) else { break }
                node = parent
            }
            return false
        }
        func control(_ target:String) -> AXUIElement? {
            let key = target.trimmingCharacters(in:.whitespacesAndNewlines)
            var candidate:AXUIElement?
            if key.range(of:#"^[ef]\d+$"#,options:.regularExpression) != nil {
                candidate = Registry.get(key)
            } else {
                let (text,kind) = Toolbox.splitKind(key)
                guard !text.isEmpty else { return nil }
                let matches = Finder.find(text:text,kind:kind,limit:2,window:window)
                guard let best = matches.first, matches.count < 2 || matches[1].score < best.score else { return nil }
                candidate = best.element
            }
            // A sidebar item can expose its label as static text on a row.
            for _ in 0..<6 {
                guard let element = candidate, !CFEqual(element,window), contains(element) else { break }
                let info = AX.info(element)
                if Toolbox.pressable.contains(info.kind) || info.kind == "row" { return element }
                candidate = AX.element(element,kAXParentAttribute)
            }
            return nil
        }
    }
    func scopedCall(_ name:String,_ args:JSON) -> ToolResult {
        guard let path = ProcessInfo.processInfo.environment["YAOVOX_SCOPE"], AX.isTrusted,
              !Takeover.consume() else { return .error("No access or interrupted.") }
        if Self.pinned == nil { Self.pinned = BoundWindow(path) }
        guard let bound = Self.pinned, bound.path == path, bound.current() else {
            return .error("Approved window closed or unavailable. Stop.")
        }
        if let pane = bound.pane { return sidebarCall(name,args,pane:pane,bound:bound) }
        func outline() -> ToolResult {
            guard bound.current(), let frame = AX.frame(bound.window) else { return .error("Window unavailable. Stop.") }
            Registry.reset()
            var tree = Outline(maxNodes:180,focused:nil,clip:frame)
            tree.walk(bound.window)
            guard bound.current() else { return .error("Window changed. Stop.") }
            return ToolResult(text:tree.lines.joined(separator:"\n") + (tree.truncated ? "\nMore controls available with find." : ""))
        }
        switch name {
        case "observe": return outline()
        case "find":
            guard let term = args["text"] as? String, !term.isEmpty, term.count <= 160 else { return .error("Supply a control name.") }
            let matches = Finder.find(text:term,kind:args["role"] as? String,limit:max(1,min(int(args["limit"]) ?? 10,30)),window:bound.window)
            Registry.reset()
            var lines:[String] = []
            for (i,m) in matches.enumerated() where bound.contains(m.element) {
                let key = "f\(i+1)"
                Registry.add(m.element,as:key)
                lines.append("\(key) \(m.info.kind) \(Outline.clean(m.info.label,90))")
            }
            guard bound.current() else { return .error("Window changed. Stop.") }
            return ToolResult(text:lines.isEmpty ? "No matching controls." : lines.joined(separator:"\n"))
        case "click","act":
            let steps = name == "act" ? (args["steps"] as? [JSON] ?? []) : [args]
            guard (1...5).contains(steps.count) else { return .error("Expected 1-5 clicks.") }
            for step in steps {
                guard bound.current(), name == "click" || step["action"] as? String == "click",
                      let target = step["target"] as? String, !target.isEmpty, target.count < 120,
                      target.range(of:#"^\s*-?\d+\s*,\s*-?\d+"#,options:.regularExpression) == nil else { return .error("Use an accessible control in the approved app.") }
                // Recheck the AX element at press time. The upstream mouse
                // fallback and screenshot-based settling are not used here.
                guard AX.isTrusted, !Takeover.consume() else { return .error("No access or interrupted.") }
                guard let element = bound.control(target) else { return .error("No unique pressable control in target window. Stop.") }
                let info = AX.info(element)
                let label = (info.label.isEmpty ? Outline.text(in:info.children,budget:3) : info.label).lowercased()
                let denied = ["发送","送出","提交","确认","确定","允許","允许","授權","授权","同意","付款","支付","删除","刪除",
                              "购买","安裝","安装","send","submit","confirm","authorize","allow","delete","purchase","install"]
                guard !denied.contains(where:label.contains) else { return .error("Not a navigation control. Stop.") }
                guard info.enabled, AX.actions(element).contains(kAXPressAction),
                      bound.contains(element), bound.current(), !Takeover.requested else {
                    return .error("Control unavailable in the pinned window. Stop.")
                }
                guard AXUIElementPerformAction(element,kAXPressAction as CFString) == .success
                else { return .error("Cannot verify press. Do not retry.") }
                usleep(180_000)
            }
            return outline()
        default: return .error("Unsupported tool.")
        }
    }

    // Only expose the requested navigation item. In particular the Bluetooth
    // device list, switches and device names are never part of this result.
    private func sidebarCall(_ name:String,_ args:JSON,pane:SkySettingsPane,bound:BoundWindow) -> ToolResult {
        guard let item = pane.item(in:bound.window), bound.contains(item.button) else {
            return .error("Requested System Settings sidebar button is unavailable.")
        }
        func state() -> ToolResult {
            guard bound.current() else { return .error("Window changed. Stop.") }
            let selected = pane.selected(in:bound.window)
            return ToolResult(text:"e1 button " + pane.name + (selected ? " — selected, verified window title" : " — not selected"))
        }
        switch name {
        case "observe","find": return state()
        case "click","act":
            let steps = name == "act" ? (args["steps"] as? [JSON] ?? []) : [args]
            guard steps.count == 1, let step = steps.first, name == "click" || step["action"] as? String == "click",
                  let target = step["target"] as? String, target == "e1" || pane.matches(target) else {
                return .error("Only the requested sidebar item is available.")
            }
            if pane.selected(in:bound.window) { return state() }
            guard AX.isTrusted, !Takeover.consume(), AX.info(item.button).enabled,
                  AX.actions(item.button).contains(kAXPressAction), bound.contains(item.button),
                  bound.current(), !Takeover.requested,
                  AXUIElementPerformAction(item.button,kAXPressAction as CFString) == .success else {
                return .error("Sidebar button unavailable. Do not retry.")
            }
            for _ in 0..<24 {
                usleep(75_000)
                guard bound.current(), !Takeover.requested else { break }
                if pane.selected(in:bound.window) { return state() }
            }
            return .error("Could not verify sidebar selection and window title. Do not retry.")
        default: return .error("Unsupported tool.")
        }
    }
}
