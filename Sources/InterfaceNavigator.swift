// SPDX-License-Identifier: GPL-3.0-only
import AppKit
#if canImport(MacWorkAX)
import MacWorkAX
#endif

struct ToolbarBinding {
    let hint:ToolbarHint
    let element:AXUIElement
    let frame:CGRect
}

@MainActor enum InterfaceNavigator {
    typealias Control = InterfaceState.Control

    private static func toolbar(in window:AXUIElement) -> AXUIElement? {
        guard let roots = Desktop.get(window,kAXChildrenAttribute) as? [AXUIElement],roots.count <= 48 else {return nil}
        let bars = roots.filter { Desktop.get($0,kAXRoleAttribute) as? String == "AXToolbar" }
        guard bars.count == 1, Desktop.element(bars[0],kAXWindowAttribute) == window,
              Desktop.get(bars[0],"AXHidden") as? Bool != true else {return nil}
        return bars[0]
    }

    /// Do not scan a document for model context. Only use a native toolbar
    /// attached directly to the current window. A missing toolbar is normal.
    static func bindings(_ origin:LiveFocus) -> [ToolbarBinding] {
        #if canImport(MacWorkAX)
        do {
            try origin.checkWindow()
            guard let frame = Desktop.composerBounds(origin.window),let bar = toolbar(in:origin.window) else {return []}
            let state = InterfaceState(try MacWork.snapshot(window:bar),window:frame)
            let controls = state.toolbar
            let result = try zip(InterfaceState.hints(controls),controls).map { hint,c in
                ToolbarBinding(hint:hint,element:try MacWork.element(c.ref),frame:c.frame)
            }
            try origin.checkWindow()
            return result
        } catch {return []}
        #else
        return []
        #endif
    }

    static func run(_ plan:InterfacePlan,in target:SkyTarget,bound:ToolbarBinding?,service:CommandService?,
                    recall:ToolbarRecall? = nil,
                    point:(CGRect,Int)->Void = {_,_ in},
                    progress:(Int,Int)->Void,validate:() throws -> Void) async throws -> String {
        #if canImport(MacWorkAX)
        guard !plan.steps.isEmpty, let frame = Desktop.composerBounds(target.window) else {throw LiveFocus.changed}
        let start = ProcessInfo.processInfo.systemUptime
        var issued = 0, calls = 0
        defer {
            let ms = Int((ProcessInfo.processInfo.systemUptime-start)*1000)
            CodexComputer.log.notice("interface issued=\(issued,privacy:.public) lookup_calls=\(calls,privacy:.public) ms=\(ms,privacy:.public)")
        }
        func check() throws {
            try Task.checkCancellation()
            try validate()
            try target.validate()
            guard Desktop.composerBounds(target.window) == frame else {throw LiveFocus.changed}
        }
        let narrow = plan.steps.count == 1 && plan.steps.first?.zone == .toolbar
        func observe() throws -> InterfaceState {
            try check()
            let nodes: [[String:Any]]
            let root = narrow ? toolbar(in:target.window) ?? target.window : target.window
            do {nodes = try MacWork.snapshot(window:root)}
            catch {throw Notice("当前窗口没有提供完整的控件列表，已停止")}
            try check()
            return InterfaceState(nodes,window:frame)
        }
        var seen = [AXUIElement]()
        var previous:InterfaceState?
        var last = ""
        for (i,step) in plan.steps.enumerated() {
            try check()
            progress(i+1,plan.steps.count)
            if step.zone == .sidebar, step.position == nil, target.app.bundleIdentifier == SidebarTrail.settings {
                previous = nil
                let stepStart = ProcessInfo.processInfo.systemUptime
                try await SidebarTrail.selectPage(step.label,in:target,point:{point($0,i+1)},validate:check)
                let stepMS = Int((ProcessInfo.processInfo.systemUptime-stepStart)*1000)
                CodexComputer.log.notice("sidebar verified index=\(i+1,privacy:.public) ms=\(stepMS,privacy:.public)")
                last = SidebarTrail.label(step.label,app:SidebarTrail.settings)
                continue
            }
            let initial = try previous ?? observe()
            previous = nil
            let control:Control
            let state:InterfaceState
            var proposal:(ToolbarRecall.Key,ToolbarHint,[ToolbarHint])?
            if let bound {
                state = initial
                control = try resolve(bound,in:state)
            } else if let local = try initial.match(step,window:frame) {
                control = local
                state = initial
            } else if step.zone == .button, let expand = step.expanded,
                      ["显示侧边栏","隐藏侧边栏"].contains(step.label),
                      initial.controls.contains(where:{ $0.button && $0.enabled &&
                          LocalNavigation.buttonKey($0.label) == (expand ? "隐藏侧边栏" : "显示侧边栏") }) {
                last = expand ? "侧边栏已展开" : "侧边栏已收起"
                continue
            } else {
                // Only an unresolved, non-positional toolbar operation may ask
                // the configured model. Never re-plan after an uncertain press.
                guard [.toolbar,.button].contains(step.zone), step.position == nil,
                      let service, service.shareToolbar == true, InterfacePlan.canConsult(step.words),
                      !WindowCommand.name(step.words).contains("角"),
                      let focus = LiveFocus.capture(readText:false), focus.window == target.window else {throw InterfaceState.missing}
                let offers = bindings(focus)
                guard !offers.isEmpty else {throw InterfaceState.missing}
                try check()
                let hints = offers.map(\.hint)
                let key = ToolbarRecall.Key(words:step.words,bundle:focus.app.bundleIdentifier ?? "",
                                             pid:focus.app.processIdentifier,service:service)
                let intent:CommandIntent
                if let cached = recall?.take(key,from:hints) {
                    intent = cached
                    CodexComputer.log.notice("interface toolbar recall lookup_calls=0")
                } else {
                    calls += 1
                    intent = try await CommandClient(service:service).interpret(step.words,app:focus.name,toolbar:hints)
                }
                guard intent.action == .control,let chosen = offers.first(where:{$0.hint.id == intent.name}) else {throw InterfaceState.missing}
                if let key {proposal = (key,chosen.hint,hints)}
                state = try observe()
                control = try resolve(chosen,in:state)
            }
            try check()
            let item = try MacWork.element(control.ref)
            try validateItem(item,control,in:target)
            guard !seen.contains(item) else {throw Notice("目标重复，已停止操作")}
            seen.append(item)
            point(control.frame,i+1)
            last = String(control.label.prefix(28))
            let already = selected(item,control,expanded:step.expanded)
            if already { continue }
            let nextStep = i+1 < plan.steps.count ? plan.steps[i+1] : nil
            let missingNext = nextStep.map { next in
                !state.controls.contains { $0.zone == next.zone || (next.zone == .button && $0.button) }
            } ?? false
            try check()
            // Only one AX mutation is ever dispatched for this observation.
            let write = try mutation(item,control,expanded:step.expanded)
            try check()
            try validateItem(item,control,in:target)
            issued += 1
            do {try write()} catch {throw Notice("未能核实控件的响应，已停止，不重复操作")}
            var verified = false
            for wait in [35,75,145,245,300] {
                try await Task.sleep(for:.milliseconds(wait))
                try check()
                if selected(item,control,expanded:step.expanded) {
                    verified = true
                    if nextStep == nil {break}
                }
                guard verified || wait == 75 || wait == 245 || wait == 300 else {continue}
                let after = try observe()
                if let nextStep, let next = try? after.match(nextStep,window:frame) {
                    if verified || (missingNext && next.enabled) {
                        previous = after
                        verified = true
                        break
                    }
                }
                if provesAction(control,after:after,before:state) {
                    verified = true
                    if nextStep == nil {break}
                }
            }
            guard verified else { throw Notice("已请求操作「" + last + "」，未能核实结果，不重复执行") }
            if let (key,chosen,hints) = proposal {recall?.verified(key,chosen:chosen,among:hints)}
            if nextStep != nil { previous = try previous ?? observe() }
        }
        return plan.steps.count > 1 ? "已核实 \(plan.steps.count) 步 · " + last :
            (issued == 0 ? "已处于目标状态 · " : "已核实 · ") + last
        #else
        throw Notice("此版本未包含本机导航")
        #endif
    }

    static func provesAction(_ c:Control,after:InterfaceState,before:InterfaceState) -> Bool {
        let key = LocalNavigation.buttonKey(c.label)
        if key == "搜索" || key == "查找" {
            return after.controls.contains { $0.zone == .search && $0.focused } &&
                !before.controls.contains { $0.zone == .search && $0.focused }
        }
        let changes = ["显示侧边栏":"隐藏侧边栏","隐藏侧边栏":"显示侧边栏","展开":"收起","收起":"展开",
                       "播放":"暂停","暂停":"播放","play":"pause","pause":"play","显示检查器":"隐藏检查器","隐藏检查器":"显示检查器"]
        guard let opposite = changes[key] else {return false}
        func count(_ s:InterfaceState,_ label:String) -> Int {
            s.controls.filter { $0.enabled && $0.zone == c.zone && LocalNavigation.buttonKey($0.label) == label }.count
        }
        return count(before,opposite) == 0 && count(after,opposite) == 1 && count(after,key) == 0
    }

    #if canImport(MacWorkAX)
    private static func resolve(_ binding:ToolbarBinding,in state:InterfaceState) throws -> Control {
        let hits = state.toolbar.filter { $0.label == binding.hint.label && $0.role == binding.hint.type }
        guard hits.count == 1, let hit = hits.first, hit.selected == binding.hint.selected, hit.frame == binding.frame,
              try MacWork.element(hit.ref) == binding.element else {throw LiveFocus.changed}
        return hit
    }
    private static func validateItem(_ item:AXUIElement,_ c:Control,in target:SkyTarget) throws {
        var pid:pid_t = 0
        guard AXUIElementGetPid(item,&pid) == .success,pid == target.app.processIdentifier,
              Desktop.element(item,kAXWindowAttribute) == target.window,
              Desktop.element(item,kAXParentAttribute) == (try MacWork.element(c.parent)),
              Desktop.get(item,kAXRoleAttribute) as? String == c.role,
              Desktop.get(item,kAXEnabledAttribute) as? Bool != false,
              Desktop.get(item,"AXHidden") as? Bool != true, Desktop.get(item,"AXProtectedContent") as? Bool != true,
              let rect = Desktop.composerBounds(item), abs(rect.midX-c.frame.midX)<2, abs(rect.midY-c.frame.midY)<2,
              InterfacePlan.safe(c.label) else {throw LiveFocus.changed}
        if c.button {
            guard LiveFocus.buttonTitle(item) == c.label else {throw LiveFocus.changed}
            for key in [kAXTitleAttribute,kAXDescriptionAttribute,kAXHelpAttribute] {
                if let raw = Desktop.get(item,key) as? String, !raw.trimmed.isEmpty, !InterfacePlan.safe(raw) { throw InterfaceState.denied }
            }
        } else if c.zone != .search {
            let current = [kAXTitleAttribute,kAXDescriptionAttribute].compactMap { Desktop.get(item,$0) as? String }.first { !$0.trimmed.isEmpty }
            if let current, current.trimmed != c.label {throw LiveFocus.changed}
        }
    }
    private static func selected(_ e:AXUIElement,_ c:Control,expanded:Bool?) -> Bool {
        if c.zone == .search {return Desktop.get(e,kAXFocusedAttribute) as? Bool == true}
        if let expanded,c.expandable {return Desktop.get(e,"AXExpanded") as? Bool == expanded}
        return Desktop.get(e,kAXSelectedAttribute) as? Bool == true ||
            (c.zone == .tabs && Desktop.get(e,kAXValueAttribute) as? Int == 1)
    }
    private static func mutation(_ e:AXUIElement,_ c:Control,expanded:Bool?) throws -> @MainActor () throws -> Void {
        func writable(_ key:String) -> Bool {
            var flag:DarwinBoolean = false
            return AXUIElementIsAttributeSettable(e,key as CFString,&flag) == .success && flag.boolValue
        }
        if c.zone == .search {
            guard writable(kAXFocusedAttribute) else {throw InterfaceState.denied}
            return {try MacWork.focus(c.ref)}
        }
        if let expanded,c.expandable {
            guard Desktop.get(e,"AXExpanded") != nil,writable("AXExpanded") else {throw InterfaceState.denied}
            return {
                guard AXUIElementSetAttributeValue(e,"AXExpanded" as CFString,expanded ? kCFBooleanTrue : kCFBooleanFalse) == .success
                else {throw LiveFocus.changed}
            }
        }
        if [.tabs,.sidebar,.list].contains(c.zone),writable(kAXSelectedAttribute) {return {try MacWork.select(c.ref)}}
        guard try MacWork.actions(c.ref).contains(kAXPressAction) else {throw InterfaceState.denied}
        return {try MacWork.press(c.ref)}
    }
    #endif
}
