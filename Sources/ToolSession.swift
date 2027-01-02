// SPDX-License-Identifier: GPL-3.0-only
import AppKit
#if canImport(MacWorkAX)
import MacWorkAX
#endif

/// One owner for the lifetime of a press. Only the latest unprocessed
/// transcript is retained, and release joins any outstanding model request.
@MainActor final class ToolSession {
    let service:CommandService
    var latest = ""
    var released = false
    var pending:Task<Void,Never>?
    var running:Task<Void,Never>?
    var failed:String?
    var completed:[ComputerTool] = []
    // Only advance after an entire batch is verified. Preserve incomplete
    // clauses and pending drafts. Never use a character count across edits.
    private var verifiedSpeech = ""
    static func remainder(_ words:String,after verified:String) -> String {
        guard !verified.isEmpty,words.hasPrefix(verified) else {return words}
        let tail = words.dropFirst(verified.count)
        let boundary = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn:"，。；、？！,.!?;"))
        guard let first = tail.unicodeScalars.first,let last = verified.unicodeScalars.last,
              boundary.contains(first) || boundary.contains(last) else {return words}
        let next = String(tail.drop(while:{$0.unicodeScalars.allSatisfy(boundary.contains)}))
        return next.isEmpty ? words : next
    }
    var handled = ""
    var heldSteps:[ComputerTool] = []
    var offers:[ToolbarBinding] = []
    var wait = false
    var calls = 0
    var chat:String?
    var last = ""
    var preview:String?
    init(_ service:CommandService) {self.service = service}
    static func context(_ app:String,chatVerified:Bool) -> String {
        chatVerified ? app + "（已定位当前会话，send 只将草稿交给本人确认，不会自动发送）" : app
    }
    func cancel() { pending?.cancel(); running?.cancel() }

    static func canShare(_ words:String) -> Bool {
        guard (2...5000).contains(words.trimmed.count),!words.contains(where:\.isNewline),
              !SpokenTarget.cancelled(words),!words.contains("://"),
              words.range(of:#"\d{6,}|[a-zA-Z0-9_-]{24,}|[\w.-]+@[\w.-]+"#,options:.regularExpression) == nil
        else {return false}
        let key = WindowCommand.name(words)
        return !["密码","验证码","令牌","账号","密钥","银行卡","身份证","apikey","token","pin码"].contains(where:key.contains)
    }
    static func currentChat(_ focus:LiveFocus?) -> String? {
        #if canImport(MacWorkAX)
        guard let focus,focus.app.bundleIdentifier == ComposerSubmission.bundle,
              (try? focus.checkWindow()) != nil,SearchNavigation.capture() == nil,
              let nodes = try? MacWork.snapshot(window:focus.window).map(MacWorkContact.Node.init),
              let title = MacWorkContact.current(nodes),!title.isEmpty
        else {return nil}
        do {_ = try MacWorkContact.match(in:nodes,name:title,results:false)} catch {return nil}
        return title
        #else
        return nil
        #endif
    }
    func check(_ c:Controller) throws {
        try Task.checkCancellation()
        guard c.liveMode,c.remote.exclusive,!c.live.switched,c.live.computerRecording,
              c.setup.modelPolicy == .tools,c.setup.commandService == service,
              (released ? c.busy : c.live.preview.tools === self && c.recording == "遥控器") else {throw LiveFocus.changed}
    }
    func update(_ text:String,controller c:Controller) {
        guard text != latest,!released,failed == nil else {return}
        latest = text
        scheduled(c)
    }
    private func scheduled(_ c:Controller) {
        pending?.cancel()
        guard running == nil,!released,failed == nil,Self.canShare(latest),latest.count >= 4,
              latest.normalized != handled,calls < 24 else {return}
        pending = Task { [weak self,weak c] in
            do {try await Task.sleep(for:.milliseconds(480))} catch {return}
            guard let self,let c,!self.released,c.live.preview.tools === self else {return}
            let text = self.latest
            self.running = Task { [weak self,weak c] in
                guard let self,let c else {return}
                defer {
                    self.running = nil
                    if !self.released {
                        if c.live.preview.tools === self {c.showStreaming()}
                        if self.latest != text { self.scheduled(c) }
                    }
                }
                do { try await self.advance(text,c:c,final:false) }
                catch {
                    guard !Task.isCancelled else {return}
                    self.failed = error.localizedDescription
                }
            }
        }
    }
    func finish(_ words:String,controller c:Controller) async throws -> String {
        defer {cancel()}
        await withTaskCancellationHandler {
            await running?.value
        } onCancel: {
            Task { @MainActor [weak self] in self?.cancel() }
        }
        try check(c)
        if let failed {throw Notice(failed)}
        guard Self.canShare(words) else {throw Notice("口令已取消或含隐私信息，未继续操作")}
        try await advance(words,c:c,final:true)
        if wait {throw ComputerTool.invalid}
        return last.isEmpty ? "没有新的操作" : last
    }

    private func advance(_ words:String,c:Controller,final:Bool) async throws {
        try check(c)
        let key = words.normalized
        let pendingWords = Self.remainder(words,after:verifiedSpeech)
        guard key != handled || final && (wait || !heldSteps.isEmpty) else {return}
        if key != handled || wait {
            let origin = c.live.capture
            if let origin {
                try origin.checkWindow()
                guard let bundle = origin.app.bundleIdentifier,LiveFocus.safeApplication(bundle),
                      bundle != Bundle.main.bundleIdentifier else {throw LiveFocus.changed}
                let root = AXUIElementCreateApplication(origin.app.processIdentifier)
                if let field = LiveFocus.focusedField(root),
                   Desktop.get(field,"AXProtectedContent") as? Bool == true ||
                    (Desktop.get(field,kAXSubroleAttribute) as? String ?? "").lowercased().contains("secure") {
                    throw Notice("密码框中不调用模型")
                }
            }
            let bundle = origin?.app.bundleIdentifier ?? ""
            let started = ProcessInfo.processInfo.systemUptime
            offers = []
            heldSteps = []
            preview = nil
            if let origin,service.shareToolbar == true,c.setup.allowsNavigation(bundle,mode:.local) {
                offers = InterfaceNavigator.bindings(origin)
            }
            let result:[ComputerTool]
            if completed.isEmpty,let name = LivePreview.application(words),
               WindowCommand.name(words) == "打开" + WindowCommand.name(name),
               let app = try? AppNames.resolve(name,choices:c.destinations),app.kind == .application {
                result = [.init(op:.open,value:name)]
            } else {
                calls += 1
                let current = Self.context(origin?.name ?? "",chatVerified:chat != nil)
                let (steps,tokens) = try await CommandClient(service:service).computerUse(pendingWords,app:current,
                                                                                 toolbar:offers.map(\.hint),completed:completed,final:final)
                let ms = Int((ProcessInfo.processInfo.systemUptime-started)*1000)
                CodexComputer.log.notice("computer tools model_ms=\(ms,privacy:.public) tokens=\(tokens ?? -1,privacy:.public) steps=\(steps.count,privacy:.public) streaming=\(!final,privacy:.public)")
                result = steps
            }
            try check(c)
            if let origin {try origin.checkWindow()}
            if !final && (released || latest.normalized != key) {
                if released || !latest.normalized.hasPrefix(key) {
                    // Handoff can reuse the result only for an identical final transcript.
                    if released {handled = key;heldSteps = result;wait = result.first?.op == .wait}
                    return
                }
            }
            handled = key
            wait = result.first?.op == .wait
            heldSteps = result
        }
        if wait || heldSteps.first?.op == .done {heldSteps = [];return}
        while let step = heldSteps.first {
            try check(c)
            guard final || !released else {return}
            if !final && (!latest.normalized.hasPrefix(key) || !Self.canShare(latest)) {return}
            if !final && step.needsRelease {
                if step.isMessage,step.allowedBody(in:pendingWords) {
                    preview = step.value.count == 1 ? "已选 \(step.value) · 松开核对" : "草稿已准备 · 松开核对"
                }
                return
            }
            if completed.last == step && ![.page,.tab,.list,.sidebar].contains(step.op) {
                heldSteps.removeFirst()
                continue
            }
            let start = ProcessInfo.processInfo.systemUptime
            try await execute(step,words:pendingWords,c:c,final:final)
            let ms = Int((ProcessInfo.processInfo.systemUptime-start)*1000)
            completed.append(step)
            heldSteps.removeFirst()
            CodexComputer.log.notice("computer tools op=\(step.op.rawValue,privacy:.public) ms=\(ms,privacy:.public) key=\(c.remote.micKeyPhase,privacy:.public)")
            if c.live.search != nil {
                heldSteps = []
                if !final {failed = last}
                return
            }
            if !final && !released {c.showStreaming()}
        }
        if !completed.isEmpty {verifiedSpeech = words}
    }

    private func execute(_ step:ComputerTool,words:String,c:Controller,final:Bool) async throws {
        let origin = c.live.capture
        var bundle = origin?.app.bundleIdentifier ?? ""
        let value = step.value
        let action:LocalNavigation.Action
        var bound:ToolbarBinding?
        if step.op != .open { guard let origin else {throw LiveFocus.changed};try origin.checkWindow() }
        switch step.op {
        case .open:
            if let site = BrowserSite.named(value) {
                guard let origin,site.requested(in:words,browser:bundle),
                      c.setup.allowsNavigation(bundle,mode:.local) else {throw Notice("先切到获准的浏览器，再说出网站名")}
                if completed.contains(where:{$0.op == .open && BrowserSite.named($0.value) == site}) {return}
                try origin.checkWindow()
                try await site.open(in:origin.app,words:words)
                try check(c)
                guard let current = LiveFocus.capture(readText:false),current.app == origin.app else {throw LiveFocus.changed}
                c.live.capture = current
                chat = nil
                last = "已请求浏览器打开 " + site.rawValue
                return
            }
            guard let spoken = AppNames.spokenName(value,in:words),
                  let app = try? AppNames.resolve(spoken,choices:c.destinations),app.kind == .application,
                  let id = app.appID,LiveFocus.safeApplication(id),id != Bundle.main.bundleIdentifier else {throw ComputerTool.invalid}
            bundle = id
            action = .application
        case .conversation:
            guard words.localizedCaseInsensitiveContains(value),MacWorkRequest.safeLabel(value),!SpokenTarget.unresolved(value)
            else {throw ComputerTool.invalid}
            action = .macWork(.init(bundle:nil,kind:.conversation,name:value))
        case .search,.sidebar,.button,.list,.tab,.toolbar:
            var goal = try step.step(words:words,bundle:bundle)
            if step.op == .toolbar {
                guard let match = offers.first(where:{$0.hint.id == value}),let origin,
                      Desktop.element(match.element,kAXWindowAttribute) == origin.window else {throw LiveFocus.changed}
                bound = match
                goal = .init(words:words,zone:.toolbar,position:nil,label:match.hint.label,expanded:nil)
            }
            action = .interface(.init(steps:[goal]))
        case .page:
            guard ["up","down"].contains(value) else {throw ComputerTool.invalid}
            action = .page(value == "up" ? -1 : 1)
        case .focus:action = .focus
        case .appearance:
            guard let style = SystemAppearance(rawValue:value),WindowCommand.name(words).contains(value) else {throw ComputerTool.invalid}
            bundle = SidebarTrail.settings
            action = .appearance(.select(style))
        case .draft,.send:
            guard final,let origin,step.allowedBody(in:words),c.setup.allowsNavigation(bundle,mode:.local),
                  c.lastSource == "实体" else {throw ComputerTool.invalid}
            if bundle == ComposerSubmission.bundle {
                guard let chat,Self.currentChat(origin) == chat else {throw Notice("当前微信会话无法核实，未写入")}
                let draft = SpokenDraft(lookup:"",recipient:chat,body:value)
                last = try await c.stageDraft(draft,window:origin.window,validate:{try self.check(c)})
            } else {
                let field = try await origin.focusInput()
                try check(c)
                guard field.isComposer,field.caret?.text.isEmpty == true else {throw Notice("需要空白聊天框，保留原内容")}
                let edit = try await field.insert(value,direct:true)
                try check(c)
                guard edit.after.caret?.text == value else {throw LiveFocus.changed}
                c.live.remember(edit)
                if step.op == .send { _ = c.prepareCenterSend(edit.after,source:"请核对草稿") }
            }
            if step.op == .draft {c.live.cancelPrompt()}
            last = c.live.confirm == nil ? "已写入草稿，未发送" : c.status
            return
        case .wait,.done:return
        }
        guard final || c.setup.allowsNavigation(bundle,mode:.local) else {throw Notice("请先在电脑操作里允许这个应用")}
        let plan = LocalNavigation(bundle:bundle,action:action)
        if step.op == .open {c.live.origin = nil}
        guard let result = try await c.directNavigation(plan,origin:origin,mode:.local,shortcut:true,keepBackground:false,
                                                       viaModel:true,bound:bound,voiceStep:completed.count+1,validate:{try self.check(c)}) else {throw LiveFocus.changed}
        last = result
        if step.op == .open || step.op == .conversation {
            guard let focus = LiveFocus.capture(readText:false),focus.app.bundleIdentifier == bundle else {throw LiveFocus.changed}
            c.live.origin = focus.app.processIdentifier
            c.live.capture = focus
            chat = Self.currentChat(focus)
        }
    }
}
