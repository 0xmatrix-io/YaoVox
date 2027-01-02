// SPDX-License-Identifier: GPL-3.0-only
import AppKit

/// One preview per recording. Never synthesize keyboard input from unstable text.
@MainActor final class LivePreview {
    var text = ""
    var prefix:String?
    var opened:String?
    var pending:Task<Void,Never>?
    var walk = LiveWalk()
    var tools:ToolSession?
    func releaseTools() -> ToolSession? {
        let session = tools
        tools = nil
        session?.released = true
        session?.pending?.cancel()
        return session
    }
    func handoff() -> LiveWalk? {
        guard walk.started else {return nil}
        let active = walk
        active.released = true
        walk = LiveWalk()
        return active
    }
    var token = UUID()
    func reset() {
        token = UUID()
        tools?.cancel()
        tools = nil
        walk.task?.cancel()
        walk = LiveWalk()
        pending?.cancel()
        pending = nil
        prefix = nil
        text = ""
        opened = nil
    }
    static func application(_ words:String) -> String? {
        guard !SpokenTarget.cancelled(words),!words.contains(where:\.isNewline),
              !["不要","别开","先别","算了","改口","不是","说错","或者","不对","还是","别切"].contains(where:words.contains),
              let match = words.trimmed.prefixMatch(of:#/^(?:请帮我|帮我|请|麻烦)?(?:打开|打開|切换到|切到|启动)\s*([\p{L}\p{N}\p{Zs}_.-]{1,28}?)(?=，|,|。|、|！|打开|再去|再选|找到|搜索|查找|选择|选中|然后|调到|跳到|切到|进入|$)/#)
        else {return nil}
        return String(match.1).trimmed
    }
}

extension Controller {
    func showStreaming() {
        var caption = remote.continuous ? "连续收音 · 再按停止" : (live.computerRecording ? "控制电脑" : "正在听写")
        let walk = live.preview.walk
        if live.sessionFocus != nil {caption = (live.capture?.name ?? "Agent") + " · 当前会话"}
        if let tools = live.preview.tools {
            if tools.failed != nil {caption = "操作已停 · 仍在收音"}
            else if let preview = tools.preview {caption = preview}
            else if !tools.completed.isEmpty {caption = "已操作 \(tools.completed.count) 步 · 仍在听"}
            else if tools.running != nil {caption = "模型正在判断 · 仍在听"}
        }
        if walk.failure != nil { caption = "操作已停 · 仍在收音" }
        else if let last = walk.verified.last {
            let label = last.label.isEmpty ? "已核实" : String(last.label.prefix(10))
            caption = "第 \(walk.verified.count) 步 · " + label + " ✓"
        }
        let detail = live.preview.text.isEmpty ? (dictationEngine == .doubao ? "正在听…" : "结束后在本机识别") : live.preview.text
        live.hud.showStream(caption,text:detail,latched:remote.continuous)
    }

    func previewSpeech(_ text:String,token:UUID) {
        let preview = live.preview
        guard token == preview.token,liveMode,remote.exclusive,recording == "遥控器",
              !live.switched,!stoppedForBudget else {return}
        preview.text = text
        showStreaming()
        guard live.computerRecording,setup.computerMode == .local,setup.useMacWork else {return}
        if setup.modelPolicy == .tools {
            preview.tools?.update(text,controller:self)
            return
        }
        followSpeech(token)
        guard preview.opened == nil, !preview.walk.started else {return}
        // Only the initial, literal "open app" can run while speech continues.
        // A changed partial restarts the stability timer, never a contact lookup.
        let name = LivePreview.application(text)
        guard name != preview.prefix else {return}
        preview.pending?.cancel()
        preview.prefix = name
        guard let name,!name.isEmpty else {return}
        preview.pending = Task { [weak self] in
            do {try await Task.sleep(for:.milliseconds(500))} catch {return}
            guard let self,!Task.isCancelled,token == self.live.preview.token,
                  self.recording == "遥控器",self.live.computerRecording,!self.live.switched,
                  self.remote.exclusive,self.liveMode,self.setup.computerMode == .local,
                  self.live.preview.prefix == name,let original = self.live.capture,
                  (try? original.checkWindow()) != nil,
                  let destination = try? AppNames.resolve(name,choices:self.destinations),
                  destination.kind == .application,let id = destination.appID,id != original.app.bundleIdentifier,
                  self.setup.allowsNavigation(id,mode:.local),
                  let verified = NavigationConsent.App.installed(id),
                  URL(fileURLWithPath:destination.path).resolvingSymlinksInPath().path == verified.path
            else {return}
            let root = AXUIElementCreateApplication(original.app.processIdentifier)
            if let field = LiveFocus.focusedField(root),
               (Desktop.get(field,kAXSubroleAttribute) as? String ?? "").lowercased().contains("secure") {return}
            self.live.preview.opened = id
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            config.createsNewApplicationInstance = false
            do {
                let app = try await NSWorkspace.shared.openApplication(at:URL(fileURLWithPath:verified.path),configuration:config)
                guard self.live.preview.token == token,!Task.isCancelled,app.bundleIdentifier == id else {return}
                CodexComputer.log.notice("stream opened app")
                self.updateStreamingFocus()
            } catch {
                if self.live.preview.token == token {self.live.preview.opened = nil}
            }
        }
    }

    func updateStreamingFocus() {
        guard live.computerRecording,!live.switched,let id = live.preview.opened,
              let app = NSWorkspace.shared.frontmostApplication,app.bundleIdentifier == id else {return}
        live.origin = app.processIdentifier
        if let focus = LiveFocus.capture(readText:false),focus.app.processIdentifier == app.processIdentifier {
            live.capture = focus
        }
    }
}
