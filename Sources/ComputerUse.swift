import AppKit

/// One command for the window captured at microphone-down. No chat, deep link,
/// screenshot, shell, or remote service is involved.
enum WindowCommand:Equatable {
    case press(String), page(Int), focus, list, open(String), cancel, unknown

    static func name(_ s:String) -> String {
        let folded = s.applyingTransform(.init("Traditional-Simplified"),reverse:false) ?? s
        return folded.normalized
    }
    static func parse(_ speech:String) -> Self {
        var line = name(speech)
        func consume(_ terms:[String]) -> Bool {
            guard let prefix = terms.first(where:line.hasPrefix) else { return false }
            line.removeFirst(prefix.count)
            return true
        }
        _ = consume(["口令","电脑操作","控制电脑"])
        _ = consume(["麻烦你帮我","麻烦帮我","请你帮我","请帮我","帮我","麻烦你","帮忙","请你","请"])
        func location() -> Bool {
            var matched = false
            for options in [["在我面前的这个窗口","在当前窗口","在这个窗口","我面前的这个窗口","我面前的窗口","当前窗口","当前页面","这个窗口","这个页面","本窗口","页面上"],
                            ["里面","上面","的","里"],
                            ["右上角","左上角","右下角","左下角","上方","下方","右边","左边","右侧","左侧"]] {
                if consume(options) { matched = true }
            }
            if matched { _ = consume(["的那个","的这个","的","那个","这个"]) }
            return matched
        }
        let near = location()
        if ["取消","算了","取消操作"].contains(line) { return .cancel }
        if ["有哪些按钮","显示按钮","显示选项","列出按钮","列出选项","有哪些选项","显示所有按钮"].contains(line) { return .list }
        if ["找输入框","点击输入框","聚焦输入框","定位输入框","点一下输入框","打开输入框","点输入框","定位对话框"].contains(line) { return .focus }
        if ["下一页","下翻","向下滚动","往下滚动","下滑","往下滑","往下翻","往下翻一页","向下翻页","向下滚动一页","往下滚","向下翻一页","下翻一页"].contains(line) { return .page(1) }
        if ["上一页","上翻","向上滚动","往上滚动","上滑","往上滑","往上翻","往上翻一页","向上翻页","向上滚动一页","往上滚","向上翻一页","上翻一页"].contains(line) { return .page(-1) }
        let opening = consume(["打开","切换到","切到"])
        guard opening || consume(["点击一下","点击","点一下","点开","点按","按一下","按下","选择","点","按"]) else { return .unknown }
        let located = location()
        let isButton = line.hasSuffix("按钮") || line.hasPrefix("按钮")
        if line.hasSuffix("按钮") { line.removeLast(2) }
        _ = consume(["按钮","那个","这个"])
        if line.hasSuffix("的") { line.removeLast() }
        if opening && !isButton && !located && !near {
            _ = consume(["访达里的","访达的","finder里的","finder的","我的电脑的"])
            let explicit = consume(["应用程序","应用"])
            if !line.isEmpty && (explicit || FinderPlace.resolve(line) != nil || AppNames.alias[line] != nil) {
                return .open(line)
            }
        }
        guard !line.isEmpty, line.count <= 64 else { return .unknown }
        return .press(line)
    }
    static func immediate(_ label:String) -> Bool {
        ["搜索","查找","帮助","预览","展开","收起","显示更多","更多","菜单","侧边栏","显示侧边栏",
         "隐藏侧边栏","设置","放大","缩小","测试","search","find","help","preview","expand","collapse",
         "menu","sidebar","settings","showmore","zoomin","zoomout"].contains(name(label))
    }
}

extension Controller {
    func armComputer() {
        guard liveMode, !locked, remote.exclusive, lastSource == "实体" else { return }
        let wasArmed = live.computerArmed
        live.disarmComputer()
        live.cancelPrompt()
        live.dismissPicker()
        if wasArmed { endLive("已回到普通听写"); return }
        guard (!nativeMic || remote.ready), (systemReady || senseInstalled) else { endLive("请等待语音通道和中文识别就绪",error:true); return }
        guard AXIsProcessTrusted() else { endLive("请允许辅助功能",error:true); return }
        live.computerDeadline = Date().addingTimeInterval(20)
        status = "当前窗口操作  ·  按住话筒说需求，返回取消"
        live.hud.show(status,icon:"desktopcomputer",seconds:20)
        live.computerTimer = Task { [weak self] in
            do { try await Task.sleep(for:.seconds(20)) } catch { return }
            guard let self else { return }
            self.live.disarmComputer()
            self.status = "已回到普通听写"
        }
    }

    func operateWindow(_ words:String) {
        let origin = live.capture
        let pid = live.origin
        let switched = live.switched
        live.computerRecording = false; live.capture = nil; live.origin = nil
        liveResult = words; originalSpeech = ""
        if ["取消","取消操作","算了"].contains(words.normalized) { endLive("已取消电脑操作"); return }
        guard !switched, let origin, let pid, pid == origin.app.processIdentifier,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
              remote.exclusive, liveMode else { endLive("没有稳定的前台窗口，已取消",error:true); return }
        do { try origin.checkWindow() } catch { endLive("窗口已切换，已取消",error:true); return }
        let parsed = WindowCommand.parse(words)
        var command = parsed
        if case .press(let candidate) = parsed,
           ["打开","切换到","切到"].contains(where:WindowCommand.name(words).hasPrefix),
           !WindowCommand.name(words).contains("按钮"),
           let app = try? AppNames.resolve(candidate,choices:destinations) {
            command = .open(app.name)
        }
        switch command {
        case .cancel: endLive("已取消窗口操作")
        case .unknown: endLive("说「显示按钮」「打开应用」或「下一页」",error:true)
        case .list: showRemotePicker()
        case .focus:
            performLive {
                let focused = try await origin.focusInput()
                return self.prepareCenterSend(focused,source:"输入框已聚焦") ? "" : "已定位输入框"
            }
        case .page(let direction):
            do { try origin.page(direction); endLive(direction > 0 ? "已向下翻页" : "已向上翻页") }
            catch { endLive(error.localizedDescription,error:true) }
        case .open(let label):
            live.capture = origin
            receiveLive(words,action:.open(label))
        case .press(let label):
            status = "正在查找「" + label + "」"
            performLive {
                let button = try await origin.findButton(label)
                try origin.checkWindow()
                guard self.liveMode && self.remote.exclusive else { throw LiveFocus.changed }
                if WindowCommand.immediate(button.name) {
                    try await origin.click(button)
                    return "已点击「" + button.name + "」"
                }
                self.require(.button(origin,button),origin.name + "  ·  点击「" + button.name + "」")
                return ""
            }
        }
    }
}
