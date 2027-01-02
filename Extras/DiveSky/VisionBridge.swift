// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import DiveSkyCore

/// Private configuration for the packaged PlanRunner. No provider keys,
/// inherited user defaults, external endpoints or cloud fallback.
@MainActor
struct PlannerSettings {
    let validate: @MainActor () throws -> Void
    let planner = LocalPlanner()
    let plannerBackend = PlannerBackend.ollama
    let modelAvailable = true
    let commandsOnly = false
    let includeFrame = true
    let providerModel = "qwen3-vl:2b"
    let providerKey = ""
    func requirePlanner() throws { try validate() }
}

@MainActor
public enum YaoDive {
    @TaskLocal nonisolated static var port: UInt16 = 0
    public struct Text:Sendable {
        public let value:String
        public let box:CGRect
    }
    public static func read(_ running:NSRunningApplication,title:String?) async throws -> (CGWindowID,[Text]) {
        guard let app = DesktopApp(running) else {throw DesktopError.noTarget}
        let frame = try await WindowReader.capture(app:app,title:title)
        let blocks = try await WindowReader.recognize(frame.image)
        return (frame.windowID,blocks.map { Text(value:$0.text,box:$0.box) })
    }
    public enum Result {
        case finished(Int), answer(String), question(String), limit
    }
    private struct EndNavigation:Error {}
    public enum Proposal: Equatable {
        case button(String)
        case scroll
        case arrow
        case point(Int,Int)
    }

    public static func run(_ goal:String, in running:NSRunningApplication, port:UInt16, stopAfterAction:Bool = false,
                           validate:@escaping @MainActor () throws -> Void,
                           review:@MainActor (Proposal) async throws -> Bool) async throws -> Result {
        guard port > 1024, let app = DesktopApp(running) else { throw DesktopError.noTarget }
        let desktop = Desktop()
        let settings = PlannerSettings(validate:validate)
        let runner = PlanRunner(desktop:desktop,settings:settings)
        do { return try await $port.withValue(port) {
            let result = try await runner.run(goal:goal,app:app,observe:{ _ in },
                disclose:{ _,_,_ in false }) { action,frame,title,input in
                try validate()
                guard let frame else { throw DesktopError.stale }
                let proposal: Proposal
                var control: Control?
                switch action {
                case .press(let selector):
                    let target = try await desktop.resolve(selector,on:app,rescan:false)
                    guard target.enabled, ["AXButton","AXLink","AXRadioButton","AXTab","AXRow","AXCell",
                        "AXDisclosureTriangle","AXMenuButton"].contains(target.role) else { throw DesktopError.stale }
                    control = target
                    proposal = .button(target.name)
                case .point(let x,let y): proposal = .point(x,y)
                case .scroll: proposal = .scroll
                case .key(let key) where [.up,.down,.left,.right].contains(key): proposal = .arrow
                default: throw DesktopError.unsupported("本机看屏只处理查看与导航，未执行其他动作")
                }
                guard try await review(proposal) else { throw CancellationError() }
                try validate()
                try await desktop.validateWindow(app)
                try input.check()
                if case .point(let x,let y) = proposal {
                    try await WindowReader.click(x:x,y:y,from:frame,app:app,title:title,inputGuard:input)
                } else {
                    try await desktop.perform(action,control:control,on:app,revalidateFocus:true,inputGuard:input)
                }
                // A single comparison/preview is terminal. The host verifies
                // its new screen independently before claiming a result.
                if stopAfterAction {throw EndNavigation()}
            }
            try validate()
            switch result {
            case .inserted: throw DesktopError.stale
            case .limit: return .limit
            case .finished(let count): return .finished(count)
            case .answer(let answer): return .answer(answer)
            case .question(let question): return .question(question)
            }
        }} catch is EndNavigation {return .finished(1)}
    }
}
