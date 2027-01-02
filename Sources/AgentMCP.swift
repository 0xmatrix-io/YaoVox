// SPDX-License-Identifier: GPL-3.0-only
import AppKit
#if canImport(MacWorkAX)
import MacWorkAX
#endif

/// Host tools are deliberately narrower than voice control. An agent gets
/// navigation, never a raw keyboard, shell, message sender or transcript.
struct AgentMCP {
    struct Request:Codable,Sendable {
        let name:String
        let bundle:String
        let activate:Bool
        let steps:[ComputerTool]
    }
    struct Result:Codable,Sendable {
        let text:String
        var failed = false
        static func error(_ text:String) -> Self { .init(text:text,failed:true) }
    }
    static let status = "yaovox_status"
    static let inspect = "yaovox_inspect"
    static let navigate = "yaovox_navigate"
    static let allowed:[ComputerTool.Op] = [.sidebar,.list,.tab,.search,.button,.focus]
    static func title(_ op:ComputerTool.Op) -> String {
        switch op {
        case .sidebar:"选侧栏"
        case .list:"选列表"
        case .tab:"切标签"
        case .search:"聚焦搜索"
        case .focus:"聚焦对话框"
        case .button:"操作按钮"
        default:"打开应用"
        }
    }
    static var catalog:[[String:Any]] {
        let step:[String:Any] = [
            "type":"object","additionalProperties":false,"required":["op","value"],
            "properties":[
                "op":["type":"string","enum":allowed.map(\.rawValue)] as [String:Any],
                "value":["type":"string","maxLength":80,"description":"Exact label, #1, next, prev, last. For search or focus use an empty string."] as [String:Any]
            ] as [String:Any]]
        return [
            ["name":status,"description":"Check YaoVox on this Mac. Returns availability and permitted foreground app ID, never chat content. No need to call before navigation.",
             "annotations":["readOnlyHint":true],
             "inputSchema":["type":"object","properties":[String:String](),"additionalProperties":false] as [String:Any]],
            ["name":inspect,"description":"Optional. Count visible navigation controls in one authorized foreground macOS app by bundle ID, including search focus. No labels, text, screenshots or activation.",
             "annotations":["readOnlyHint":true],
             "inputSchema":["type":"object","additionalProperties":false,"required":["bundle"],
                "properties":["bundle":["type":"string","maxLength":150] as [String:Any]]] as [String:Any]],
            ["name":navigate,"description":"YaoVox Native. Batch and verify up to 10 macOS navigation steps in one call. Use exact bundle ID. Set activate=true only for requested app opening/switching, with [] to just open. Example: com.apple.systempreferences, activate true, sidebar 蓝牙. search focuses search. focus targets the composer as the last step. button: 显示侧边栏, 隐藏侧边栏, 查找, 搜索, 放大, 缩小, 预览. No typing or sending. Stop on uncertainty.",
             "annotations":["readOnlyHint":false,"destructiveHint":false,"idempotentHint":false],
             "inputSchema":["type":"object","additionalProperties":false,"required":["bundle","steps"],
                "properties":["bundle":["type":"string","maxLength":150] as [String:Any],
                              "activate":["type":"boolean","default":false] as [String:Any],
                              "steps":["type":"array","maxItems":10,"items":step] as [String:Any]] as [String:Any]] as [String:Any]]
        ]
    }

    static func parse(_ name:String,_ args:[String:Any]) -> Request? {
        if name == status && args.isEmpty {return .init(name:name,bundle:"",activate:false,steps:[])}
        guard let bundle = args["bundle"] as? String,
              bundle.range(of:#"^[A-Za-z0-9_-]+(?:\.[A-Za-z0-9_-]+)+$"#,options:.regularExpression) != nil,
              bundle.utf8.count <= 150,!bundle.contains(where:\.isNewline) else {return nil}
        if name == inspect && args.count == 1 {return .init(name:name,bundle:bundle,activate:false,steps:[])}
        guard name == navigate,Set(args.keys).isSubset(of:["bundle","activate","steps"]),
              let raw = args["steps"] as? [[String:String]],raw.count <= 10 else {return nil}
        if let flag = args["activate"],CFGetTypeID(flag as CFTypeRef) != CFBooleanGetTypeID() {return nil}
        let activate = args["activate"] as? Bool ?? false
        guard !raw.isEmpty || activate else {return nil}
        var steps:[ComputerTool] = []
        for row in raw {
            guard row.count == 2,let op = ComputerTool.Op(rawValue:row["op"] ?? ""),allowed.contains(op),
                  let value = row["value"],value.count <= 80,value == value.trimmed,
                  !value.unicodeScalars.contains(where:CharacterSet.controlCharacters.contains),
                  (op == .search || op == .focus) == value.isEmpty,
                  op != .focus || steps.count == raw.count-1 else {return nil}
            steps.append(.init(op:op,value:value))
        }
        return .init(name:name,bundle:bundle,activate:activate,steps:steps)
    }

    @MainActor static func plan(_ request:Request) throws -> InterfacePlan {
        let actions = request.steps.dropLast(request.steps.last?.op == .focus ? 1 : 0)
        let steps = try actions.map { item in
            guard allowed.contains(item.op) else {throw ComputerTool.invalid}
            if item.op == .button {
                guard ["显示侧边栏","隐藏侧边栏","查找","搜索","放大","缩小","预览"].contains(LocalNavigation.buttonKey(item.value)) else {throw ComputerTool.invalid}
            }
            if item.value.hasPrefix("#"),item.value.range(of:#"^#([1-9][0-9]?|1[0-9]{2}|200)$"#,options:.regularExpression) == nil {throw ComputerTool.invalid}
            return try item.step(words:item.value,bundle:request.bundle)
        }
        return InterfacePlan(steps:steps)
    }

    /// Serialize only aggregate navigation data. AX values, labels and
    /// identifiers never become part of the model context.
    @MainActor static func summary(_ state:InterfaceState) -> String {
        let enabled = state.controls.filter(\.enabled)
        func count(_ zone:InterfacePlan.Zone) -> Int {enabled.filter{$0.zone == zone}.count}
        let search = enabled.contains{$0.zone == .search && $0.focused}
        return "sidebarRows=\(count(.sidebar)) listRows=\(count(.list)) tabs=\(count(.tabs)) searchFields=\(count(.search)) searchFocused=\(search)"
    }
}

extension Controller {
    func runMCP(_ request:AgentMCP.Request,alive:() -> Bool) async -> AgentMCP.Result {
        guard setup.mcpEnabled == true else {return .error("请在遥声的电脑操作中打开「遥声原生控制 · MCP」")}
        let start = ProcessInfo.processInfo.systemUptime
        if request.name == AgentMCP.status {
            let id = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
            let app = setup.allowsNavigation(id,mode:.local) ? id : "unavailable"
            let ready = setup.computerMode == .local && setup.useMacWork && AXIsProcessTrusted()
            return .init(text:"YaoVox Native · \(ready ? "ready" : "unavailable") · front \(app) · \(locked || mcpBusy ? "busy" : "idle")")
        }
        let bundle = request.bundle
        guard [AgentMCP.navigate,AgentMCP.inspect].contains(request.name),!mcpBusy,!locked,live.confirm == nil,
              !live.computerArmed,!live.codexActive,!live.pointer.active,live.picker == nil,
              live.navigation == nil,live.search == nil,AXIsProcessTrusted(),
              setup.allowsNavigation(bundle,mode:.local),let app = NavigationConsent.App.installed(bundle)
        else {return .error("遥声忙碌、目标不可用或没有本机导航授权。未执行")}
        mcpBusy = true
        defer {mcpBusy = false}
        let generation = mcpGeneration
        var verified = 0
        func check() throws {
            try Task.checkCancellation()
            guard alive(),mcpGeneration == generation,setup.mcpEnabled == true,
                  !locked,live.confirm == nil,!live.computerArmed,!live.codexActive,
                  setup.computerMode == .local,setup.useMacWork,setup.navigationPolicy == .always ||
                  (setup.navigationPolicy == .custom && setup.allowedApps.contains(app)),
                  ProcessInfo.processInfo.systemUptime - start < 12 else {throw LiveFocus.changed}
        }
        do {
            try check()
            let origin = LiveFocus.capture(readText:false)
            if request.name == AgentMCP.inspect {
                #if canImport(MacWorkAX)
                guard let origin,origin.app.bundleIdentifier == bundle,
                      origin.app.bundleURL?.resolvingSymlinksInPath().path == app.path,
                      let frame = Desktop.composerBounds(origin.window) else {return .error("请先将目标窗口置前")}
                try origin.checkWindow()
                let state = InterfaceState(try MacWork.snapshot(window:origin.window),window:frame)
                try check()
                try origin.checkWindow()
                return .init(text:"\(bundle) · \(AgentMCP.summary(state))")
                #else
                return .error("此版本未包含原生控制")
                #endif
            }
            let plan = try AgentMCP.plan(request)
            guard request.activate || origin?.app.bundleIdentifier == bundle else {return .error("目标应用不在前台，未执行")}
            if request.activate && origin?.app.bundleIdentifier != bundle {
                guard app.path.hasPrefix("/Applications/") || app.path.hasPrefix("/System/Applications/") ||
                        !NSRunningApplication.runningApplications(withBundleIdentifier:bundle).isEmpty
                else {return .error("请先自行打开目标应用")}
            }
            let target = try await SkyTarget.select(bundle,origin:origin,named:request.activate)
            try check()
            guard target.app.bundleURL?.resolvingSymlinksInPath().path == app.path else {throw LiveFocus.changed}
            if !Desktop.foreground(target.app) {
                guard request.activate,try await WindowSwitch.raiseAfterComputerUse(bundle,pinned:target) else {throw LiveFocus.changed}
            }
            guard let focus = LiveFocus.capture(readText:false),focus.window == target.window else {throw LiveFocus.changed}
            try check()
            let count = request.steps.count
            func progress(_ index:Int) {
                let label = AgentMCP.title(request.steps[index-1].op)
                status = "\(app.name) · \(index)/\(count) · \(label)"
                live.hud.show(status,icon:"cursorarrow",seconds:12)
            }
            if !plan.steps.isEmpty {
                _ = try await InterfaceNavigator.run(plan,in:target,bound:nil,service:nil,
                    point:{self.live.nativeCursor.point($0,step:$1,total:count)},progress:{ index,_ in
                    verified = index-1
                    progress(index)
                },validate:{try check();try focus.checkWindow()})
            }
            verified = plan.steps.count
            if request.steps.last?.op == .focus {
                progress(count)
                try check()
                try focus.checkWindow()
                let editor = try await focus.focusInput(sessionOnly:LiveFocus.sessionHost(bundle))
                guard editor.sameWindow(focus),let field = editor.caret?.field else {throw LiveFocus.changed}
                if let frame = Desktop.composerBounds(field) {live.nativeCursor.point(frame,step:count,total:count)}
                verified += 1
            }
            try check()
            try focus.checkWindow()
            let ms = Int((ProcessInfo.processInfo.systemUptime - start)*1000)
            let trail = request.steps.suffix(3).map{AgentMCP.title($0.op)}.joined(separator:" → ")
            status = count == 0 ? "\(app.name) · 已置前" : "\(verified) 步 · \(trail) · \(ms) ms"
            live.hud.show(status,icon:"checkmark.circle.fill",seconds:2)
            CodexComputer.log.notice("MCP verified steps=\(verified,privacy:.public) ms=\(ms,privacy:.public)")
            return .init(text:"\(bundle) foreground verified · verifiedSteps=\(verified) · elapsedMs=\(ms)")
        } catch {
            // Never echo labels or selected list text to the client.
            if request.name == AgentMCP.inspect {return .error("窗口不可读或已变化。未执行操作。")}
            live.nativeCursor.hide()
            status = "遥声原生控制 · 已停止 · 核实 \(verified) 步"
            live.hud.show(status,icon:"exclamationmark.circle",seconds:3)
            return .error("verifiedSteps=\(verified) of \(request.steps.count) · 结果未完全核实或已取消，请检查窗口，不要重试。")
        }
    }
}
