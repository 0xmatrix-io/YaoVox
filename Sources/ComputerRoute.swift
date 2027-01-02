// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Decide from the words and the current mode alone. This stage never
/// captures a screen, starts a server or asks a model for a classification.
enum ComputerRoute:Equatable {
    case direct(LocalNavigation,shortcut:Bool = false)
    case model
    case vision(String)
    case codex

    @MainActor static func select(_ request:ScreenCommand,origin:String?,mode:ComputerMode,
                                  setup:RemoteSetup) throws -> Self {
        let words = request.words
        if mode == setup.computerMode, setup.useMacWork, SpokenTarget.cancelled(words) {
            throw Notice("已取消操作")
        }
        // Exact, standalone OS appearance commands are local even if
        // automatic routing is off. Never send a failed toggle to a planner.
        if mode != .codex, let appearance = request.appearance {
            return .direct(LocalNavigation(bundle:"com.apple.systempreferences",action:.appearance(appearance)),shortcut:true)
        }
        let local = setup.prefersLocal && mode == setup.computerMode
        let sequence = DiveSkyNavigation.explicit(words)
        let privateGoal = LocalVision.explicit(words)
        // Explicit local requests must never fall through to a cloud planner.
        if let goal = privateGoal {
            guard mode == .display, local, setup.useVision, !goal.trimmed.isEmpty,
                  !request.keepBackground else {
                throw Notice("本机看屏不可用，未交给 Codex")
            }
            return .vision(goal)
        }
        if mode == .local, setup.useMacWork, sequence == nil, request.draft == nil {
            if let page = LocalNavigation.systemPage(words) { return .direct(page,shortcut:true) }
            if !request.needsDisplay, !request.keepBackground, let pages = SidebarTrail.parse(words,origin:origin,resolve:{
                (try? AppNames.resolve($0,choices:[]))?.appID
            }) {return .direct(pages,shortcut:true)}
            if request.macWork == nil, let origin, let steps = InterfacePlan.parse(request,origin:origin) {
                return .direct(LocalNavigation(bundle:origin,action:.interface(steps)),shortcut:true)
            }
            if setup.modelPolicy == .first, let origin, LiveFocus.safeApplication(origin),
               origin != Bundle.main.bundleIdentifier, !request.keepBackground, !request.needsDisplay, Sidebar.requested(words),
               let row = SpokenTarget.shorthand(words,resolve:{ _ in nil }), row.bundle == nil, row.kind == .row {
                return .direct(LocalNavigation(bundle:origin,action:.macWork(row)),shortcut:true)
            }
        }
        if mode == .local, setup.modelPolicy == .first, sequence == nil {
            if let shortcut = LocalNavigation.shortcut(words) { return .direct(shortcut,shortcut:true) }
            guard CommandIntent.eligible(request,origin:origin) else {throw CommandIntent.unclear}
            return .model
        }
        if mode == setup.computerMode, setup.useMacWork, let goal = request.macWork,
           sequence == nil, request.launchBundle == nil {
            guard !SpokenTarget.unresolved(goal.name) else { throw Notice("请说出完整名称，未执行") }
            guard let id = goal.bundle ?? origin, LiveFocus.safeApplication(id), id != Bundle.main.bundleIdentifier,
                  request.preferredBundle == nil || request.preferredBundle == id else {
                throw Notice("未能核实目标窗口，已停止本机操作")
            }
            return .direct(LocalNavigation(bundle:id,action:.macWork(goal)),shortcut:true)
        }
        if mode == .display, request.lookup != nil { return .codex }
        if mode == .local {
            guard setup.useMacWork, setup.computerMode == .local, sequence == nil
            else {throw Notice("本机未匹配到这项操作，请说出界面上的名称")}
            if let plan = LocalNavigation.shortcut(words) ?? LocalNavigation.plan(request,origin:origin,mode:.display) {
                return .direct(plan,shortcut:true)
            }
            if setup.modelPolicy == .fallback, CommandIntent.eligible(request,origin:origin) {return .model}
            throw Notice("本机未匹配到这项操作，请说出界面上的名称")
        }
        if mode == .display, let shortcut = LocalNavigation.shortcut(words) {
            return .direct(shortcut,shortcut:true)
        }
        if mode == .display, local, setup.useDiveSky,
           let navigation = DiveSkyNavigation.parse(sequence ?? words) {
            guard let origin, LiveFocus.safeApplication(origin), !request.keepBackground else {
                throw LiveFocus.changed
            }
            return .direct(LocalNavigation(bundle:origin,action:.diveSky(navigation)))
        }
        if sequence != nil {throw Notice("本机连按未匹配，未交给 Codex")}
        guard local else {return .codex}
        if mode == .display, origin == nil, LocalNavigation.foregroundAction(words) != nil {
            throw Notice("原窗口已切换或不可用，操作已取消")
        }
        if let plan = LocalNavigation.plan(request,origin:origin,mode:mode) {return .direct(plan)}
        guard mode == .display, setup.useVision, !request.keepBackground,
              request.preferredBundle == nil, LocalVision.automatic(words) else {return .codex}
        return .vision(words)
    }
}
