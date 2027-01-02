// SPDX-License-Identifier: GPL-3.0-only
import AppKit

/// A press owns its progress. ASR may replace a whole preview, including
/// destinations that have already been visited. Never plan those again.
@MainActor final class LiveWalk {
    enum Step:Equatable {
        case navigation(bundle:String,goal:InterfacePlan.Step)
        case appearance(SystemAppearance)
        var bundle:String {
            switch self {
            case .navigation(let id,_): id
            case .appearance: SidebarTrail.settings
            }
        }
        var label:String {
            switch self {
            case .navigation(_,let goal): goal.label
            case .appearance(let style): style.rawValue
            }
        }
        var navigationGoal:InterfacePlan.Step? {
            if case .navigation(_,let goal) = self {return goal}
            return nil
        }
        var category:String {
            switch self {
            case .appearance: return "appearance"
            case .navigation(let id,let goal):
                guard id == SidebarTrail.settings,goal.zone == .sidebar else {return "navigation"}
                // Fixed diagnostics only. Never record arbitrary AX labels or speech.
                return ["蓝牙":"bluetooth","电池":"battery","一般":"general","辅助功能":"accessibility",
                        "外观":"appearance-pane"][goal.label] ?? "settings"
            }
        }
        static func ==(a:Step,b:Step) -> Bool {
            switch (a,b) {
            case let (.navigation(id,l),.navigation(other,r)):
                id == other && l.zone == r.zone && l.position == r.position && l.label == r.label && l.expanded == r.expanded
            case let (.appearance(l),.appearance(r)): l == r
            default: false
            }
        }
    }
    private(set) var verified:[Step] = []
    private(set) var pending:Step?
    private var snapshot = ""
    private var clauses:[String] = []
    private var cursor = 0
    // Only a verified action can move this anchor. A briefly truncated
    // partial must not rewind it and replay steps when the text returns.
    private var anchor:(offset:Int,clause:String)?
    var pace = SpeechPace()
    private var consumedBreaks = 0
    private var observedBreaks = 0
    private var pauseCuts:[Int:String] = [:]
    private var candidate:Step?
    private var waitingForRevision:Step?
    private var dirty = true
    private var finalPass = false
    private var since = 0.0
    var task:Task<Void,Never>?
    var executing = false
    var released = false
    var failure:String?
    var focus:LiveFocus?
    var started:Bool {executing || !verified.isEmpty || failure != nil}

    /// Preserve explicit speech boundaries before the normalizer drops punctuation.
    /// Keep an introductory application name with its first destination.
    private func split(_ raw:String,origin:String? = nil) -> [String] {
        var text = raw.applyingTransform(.init("Traditional-Simplified"),reverse:false) ?? raw
        if (verified.last?.bundle ?? origin) == SidebarTrail.settings || text.contains("系统设置") || text.contains("系统设定") {
            // ASR can add the full stops separating two "打开…" clauses only
            // at release. Don't let the next verb become part of a page name.
            text = text
                .replacingOccurrences(of:#"(?<=\p{Han})\p{Zs}+(?=\p{Han})"#,with:"",options:.regularExpression)
                .replacingOccurrences(of:#"((?:打开|调到|按到|切到|进入|选择|选)[\p{L}\p{N}]{1,32}?)(?=打开)"#,with:"$1，",options:.regularExpression)
                .replacingOccurrences(of:#"(?:切)?换成(?=深色|浅色|暗色|自动模式)"#,with:"调成",options:.regularExpression)
                .replacingOccurrences(of:#"((?:打开|调到|切到|进入|选择|选)外观(?:界面|页面)?)(?=帮我|调成|调为|改成|改为|切换|设为|设置成|设置为)"#,with:"$1，",options:.regularExpression)
                .replacingOccurrences(of:#"(?:再|[，,。；;、！!]\s*)(?=(?:把|将)?(?:系统)?(?:外观)?(?:调成|调为|改成|改为|切换成|切换为|设为|设置成|设置为))"#,with:"然后",options:.regularExpression)
        }
        var parts = text
            .replacingOccurrences(of:#"(系统设[置定](?:里面|里|中)?)[，,。；;、！!\s]+"#,with:"$1",options:.regularExpression)
            .replacingOccurrences(of:#"(?:打开|进入)(?:这个|该)?(?:界面|页面)(?:之后|以后|后)"#,with:"然后",options:.regularExpression)
            .replacingOccurrences(of:#"(?:你现在|现在|接下来)(?:再|在)?(?=选择|选中|切到|切换到|按到|调到|进入|去)"#,with:"然后",options:.regularExpression)
            .replacingOccurrences(of:#"(?:然后|接着|随后|接下来|之后|下一步|最后再|再(?=去|到|选|调|按|切|跳|转到|进入|打开|点|找|展开|收起|聚焦|帮我)|[，,。；;、！!](?=\s*(?:请|帮我|去|选|调到|按到|切|跳到|转到|进入|打开|点|找|展开|收起|聚焦|别|不要|取消|算了|停下)))+"#,with:"\n",options:.regularExpression)
            .split(separator:"\n").map { $0.trimmingCharacters(in:CharacterSet(charactersIn:"，,。；;、！!").union(.whitespaces)) }.filter { !$0.isEmpty }
        if parts.count > 1,parts[0].hasSuffix("系统设置") {
            let intro = parts.removeFirst()
            parts[0] = intro + parts[0]
        }
        // A pause can separate two complete commands even when ASR joins
        // their text. Only split after the exact, already consumed clause.
        for i in pauseCuts.keys.sorted() {
            if parts.indices.contains(i),let clause = pauseCuts[i],parts[i].hasPrefix(clause) {
                let suffix = String(parts[i].dropFirst(clause.count)).trimmed
                if suffix.prefixMatch(of:#/^(?:选|调到|去|聚焦|打开|展开|收起|切到|切换到|点|转到)/#) != nil {
                    parts[i] = clause
                    parts.insert(suffix,at:i+1)
                }
            }
        }
        return parts
    }

    /// Find the end of the consumed prefix, not a matching *path*. Keep the
    /// ordinal when the recognizer substitutes even the last destination.
    /// A surviving last clause also lets the prefix shrink or grow. Prefer
    /// its nearest occurrence so a later deliberate return is still possible.
    private func boundary(in parts:[String]) -> Int {
        guard let anchor,let last = verified.last else {return 0}
        let (cursor,old) = anchor
        if parts.count >= cursor && parts[cursor-1] == old {return cursor}
        func matches(_ part:String) -> Bool {
            if part == old {return true}
            guard last.navigationGoal?.position == nil, !last.label.isEmpty else {return false}
            let key = WindowCommand.name(part)
                .replacingOccurrences(of:#"(?:界面|介面|页面|面板|那一项|这一项)$"#,with:"",options:.regularExpression)
            if key.hasSuffix(last.label) {return true}
            guard last.bundle == SidebarTrail.settings else {return false}
            let target = key.replacingOccurrences(of:#"^.*(?:选择到|选中|选择|选到|选|打开|找到|按到|调到|跳到|转到|切到|切换到|进入|点击|去|到)"#,with:"",options:.regularExpression)
            return SidebarTrail.label(target,app:last.bundle) == last.label
        }
        if parts.count >= cursor && matches(parts[cursor-1]) {return cursor}
        if let hit = parts.indices.filter({matches(parts[$0])}).min(by:{abs($0+1-cursor) < abs($1+1-cursor)}) {
            if hit+1 < cursor, parts.count <= cursor {
                // A reorder of already visited targets is not an appended
                // instruction. Prefer a new destination after a merged prefix.
                let labels = Set(verified.map(\.label)).subtracting([""])
                if parts.allSatisfy({ part in
                    let key = WindowCommand.name(part)
                    return labels.contains(where:key.hasSuffix)
                }) {
                    return parts.count
                }
            }
            return hit+1
        }
        return min(cursor,parts.count)
    }

    private static func veto(_ text:String) -> Bool {
        SpokenTarget.cancelled(text) || ["不要","算了","说错","先别","改口","不对","换成","取消","别动","不是"].contains(where:text.contains)
    }
    func cancelled(_ text:String) -> Bool {
        if text == snapshot {return false}
        let parts = split(text,origin:pending?.bundle)
        let tail = parts.dropFirst(boundary(in:parts))
        if case .appearance(let style) = pending {
            guard let first = tail.first,appearance(first,after:verified.last) == style else {return true}
        }
        return Self.veto(tail.joined())
    }

    func next(_ text:String,origin:String,at time:TimeInterval,final:Bool) -> Step? {
        guard failure == nil else {return nil}
        let newBreak = pace.breaks > observedBreaks
        if newBreak,let anchor { pauseCuts[anchor.offset-1] = anchor.clause }
        observedBreaks = pace.breaks
        if text != snapshot || final != finalPass || newBreak {
            guard !text.trimmed.isEmpty,text.count <= 5000,!text.contains(where:\.isNewline),
                  !text.contains("://") else {pending = nil;return nil}
            let parts = split(text,origin:origin)
            guard !parts.isEmpty else {pending = nil;return nil}
            let offset = boundary(in:parts)
            if offset != cursor {
                CodexComputer.log.notice("walk rebased consumed=\(self.verified.count,privacy:.public) offset=\(offset,privacy:.public)")
            }
            cursor = offset
            clauses = parts
            snapshot = text
            finalPass = final
            dirty = true
        }
        if dirty {
            dirty = false
            candidate = nil
            let tail = clauses.dropFirst(cursor)
            guard !Self.veto(tail.joined()) else {pending = nil;return nil}
            let previous = verified.last
            while cursor < clauses.count {
                let first = clauses[cursor]
                if let style = appearance(first,after:previous) {
                    if previous == .appearance(style) {
                        // Repeating "set dark" is not a toggle or another click.
                        consume()
                        continue
                    }
                    candidate = .appearance(style)
                } else {
                    let context = previous?.navigationGoal ?? (previous == nil ? nil : verified.reversed().compactMap(\.navigationGoal).first)
                    let steps = Self.parse(first,origin:previous?.bundle ?? origin,partial:true,previous:context)
                    if steps.count == 1 {candidate = steps[0]}
                }
                break
            }
        }
        guard let step = candidate,step != waitingForRevision else {
            pending = nil
            return nil
        }
        if step != pending { pending = step; since = time }
        // A following clause is stronger evidence than a single partial tail.
        let delay:TimeInterval
        if step.navigationGoal == nil {
            delay = 0.8
        } else if clauses.count > cursor+1 {
            delay = 0.14
        } else {
            delay = pace.paused && pace.breaks > consumedBreaks ? 0.16 : 0.48
        }
        return final || time-since >= delay ? step : nil
    }

    private func appearance(_ words:String,after previous:Step?) -> SystemAppearance? {
        guard let previous,previous.bundle == SidebarTrail.settings,
              previous.label == "外观" || previous.navigationGoal == nil || WindowCommand.name(words).contains("外观"),
              case .select(let style) = SystemAppearance.Request.parse(words) else {return nil}
        return style
    }

    private func consume() {
        if pace.paused && pace.breaks > consumedBreaks { pauseCuts[cursor] = clauses[cursor] }
        consumedBreaks = pace.breaks
        anchor = (cursor+1,clauses[cursor])
        cursor += 1
    }
    func confirmed(_ step:Step) {
        verified.append(step)
        consume()
        waitingForRevision = nil
        pending = nil
        dirty = true
    }
    func waitForRevision(_ step:Step) {
        waitingForRevision = step
        pending = nil
    }
    var hasRemainder:Bool { cursor < clauses.count }

    static func parse(_ words:String,origin:String,partial:Bool = false,previous:InterfacePlan.Step? = nil) -> [Step] {
        guard words.count <= 5000, !words.contains(where:\.isNewline),
              !veto(words)
        else {return []}
        if let plan = SidebarTrail.parse(words,origin:origin,partial:partial,continuing:previous?.zone == .sidebar,resolve:{_ in nil}),
           case .interface(let path) = plan.action {
            return path.steps.map { step in
                var goal = step
                if plan.bundle == SidebarTrail.settings {
                    goal = .init(words:step.words,zone:.sidebar,position:nil,
                                 label:SidebarTrail.label(step.label,app:plan.bundle),expanded:nil)
                }
                return .navigation(bundle:plan.bundle,goal:goal)
            }
        }
        // A local sequence can mix navigation roles. No inference, typing,
        // menu confirmations or arbitrary presses on the live partial stream.
        guard let plan = InterfacePlan.parse(ScreenCommand(words,choices:[],modelFirst:true),origin:origin,previous:previous),
              plan.steps.allSatisfy({ s in
                  switch s.zone {
                  case .tabs,.sidebar,.list,.search: true
                  case .disclosure: s.expanded != nil
                  case .button,.toolbar: s.position == nil && ["显示侧边栏","隐藏侧边栏","搜索","查找","预览","放大","缩小"].contains(s.label)
                  }
              }) else {return []}
        return plan.steps.map { .navigation(bundle:origin,goal:$0) }
    }
}

extension Controller {
    func followSpeech(_ token:UUID) {
        let walk = live.preview.walk
        guard walk.task == nil,let origin = live.capture?.app.bundleIdentifier else {return}
        walk.task = Task { [weak self,weak walk] in
            guard let walk else {return}
            defer {walk.task = nil}
            while !Task.isCancelled && !walk.released {
                do {try await Task.sleep(for:.milliseconds(walk.pending == nil ? 90 : 55))} catch {return}
                guard let self, self.live.preview.token == token,self.recording == "遥控器",self.live.computerRecording,
                      !self.live.switched,!self.stoppedForBudget,self.remote.exclusive,self.liveMode,!walk.released else {return}
                let text = self.live.preview.text
                guard let step = walk.next(text,origin:origin,at:ProcessInfo.processInfo.systemUptime,final:false),
                      self.setup.allowsNavigation(step.bundle,mode:.local),
                      let focus = self.live.capture,focus.app.bundleIdentifier == step.bundle,
                      (try? focus.checkWindow()) != nil else {continue}
                do {
                    try await self.performWalkStep(step,walk:walk)
                    if self.live.preview.token == token { self.showStreaming() }
                } catch is SidebarTrail.Missing {
                    // No press was issued. Wait for a different target, never
                    // retry an action whose effect could not be verified.
                    walk.waitForRevision(step)
                    CodexComputer.log.notice("walk awaiting revision verified=\(walk.verified.count,privacy:.public)")
                } catch {
                    guard !Task.isCancelled else {return}
                    CodexComputer.log.notice("walk stopped verified=\(walk.verified.count,privacy:.public)")
                    walk.failure = error.localizedDescription
                    if self.live.preview.token == token {self.showStreaming()}
                    return
                }
            }
        }
    }

    private func performWalkStep(_ step:LiveWalk.Step,walk:LiveWalk) async throws {
        guard let focus = walk.focus ?? live.capture,focus.app.bundleIdentifier == step.bundle else {throw LiveFocus.changed}
        walk.focus = focus
        func check() throws {
            try Task.checkCancellation()
            guard live.computerRecording,!live.switched,liveMode,remote.exclusive,
                  setup.useMacWork,setup.computerMode == .local,!stoppedForBudget,
                  setup.allowsNavigation(step.bundle,mode:.local),
                  (walk.released ? busy : (live.preview.walk === walk && recording == "遥控器")) else {throw LiveFocus.changed}
            try focus.checkWindow()
            if !walk.released, walk.cancelled(live.preview.text) {
                throw Notice("已取消后续步骤")
            }
        }
        try check()
        walk.executing = true
        defer {walk.executing = false}
        let target = try await SkyTarget.select(step.bundle,origin:focus,named:false)
        try check()
        let start = ProcessInfo.processInfo.systemUptime
        switch step {
        case .navigation(_,let goal):
            _ = try await InterfaceNavigator.run(.init(steps:[goal]),in:target,bound:nil,service:nil,
                                                 point:{frame,_ in self.live.nativeCursor.point(frame,step:walk.verified.count+1)},
                                                 progress:{_,_ in},validate:check)
        case .appearance(let style):
            _ = try await target.setAppearance(.select(style),validateTask:check)
        }
        walk.confirmed(step)
        let ms = Int((ProcessInfo.processInfo.systemUptime-start)*1000)
        let index = walk.verified.count
        let streaming = !walk.released
        let key = remote.micKeyPhase
        let afterKeyUp = remote.releaseAt.map {Int((ProcessInfo.processInfo.systemUptime - $0)*1000)} ?? -1
        CodexComputer.log.notice("walk verified index=\(index,privacy:.public) streaming=\(streaming,privacy:.public) key=\(key,privacy:.public) after_up_ms=\(afterKeyUp,privacy:.public) ms=\(ms,privacy:.public) kind=\(step.category,privacy:.public)")
    }

    func finishWalk(_ walk:LiveWalk,words:String) async throws {
        await walk.task?.value
        try Task.checkCancellation()
        liveResult = words
        originalSpeech = ""
        recentSpeech = words
        let previous = walk.verified.count
        speechTiming += " · 收音时完成 \(previous) 步"
        if let failure = walk.failure {throw Notice("完成 \(previous) 步后停止 · " + failure)}
        guard let id = walk.focus?.app.bundleIdentifier else {throw LiveFocus.changed}
        while let step = walk.next(words,origin:id,at:0,final:true) {
            try await performWalkStep(step,walk:walk)
        }
        CodexComputer.log.notice("walk finished verified=\(walk.verified.count,privacy:.public) remaining=\(walk.hasRemainder,privacy:.public)")
        if walk.hasRemainder {throw Notice("已核实 \(walk.verified.count) 步，后续目标未确认，未操作")}
        endLive("已核实 \(walk.verified.count) 步")
    }
}
