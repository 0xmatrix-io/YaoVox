import AppKit
import ApplicationServices

extension LiveFocus {
    /// Check the actual AX selection before issuing a single Delete. No global Cmd+A.
    func clearVerifiedDraft() async throws -> LiveFocus {
        let c = try checkCaret()
        let count = c.text.utf16.count
        guard count > 0, count <= 4096, isComposer,
              CGEventSource.flagsState(.combinedSessionState).intersection([.maskCommand,.maskAlternate,.maskControl,.maskShift]).isEmpty
        else { throw Notice("当前输入框不支持安全清空") }
        guard selectRange(c.field,0,count) else { throw Notice("当前输入框不支持选中草稿") }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        for delay in [25,45,80,150] {
            try await Task.sleep(for:.milliseconds(delay))
            try checkWindow()
            guard let field = Self.focusedField(root), CFEqual(field,c.field),
                  let value = Desktop.get(field,kAXValueAttribute) as? String, value.utf16.elementsEqual(c.text.utf16)
            else { throw Self.changed }
            var r = CFRange()
            guard let attr = Desktop.get(field,kAXSelectedTextRangeAttribute), CFGetTypeID(attr) == AXValueGetTypeID(),
                  AXValueGetValue(attr as! AXValue,.cfRange,&r), r.location == 0, r.length == count else { continue }
            if let selected = Desktop.get(field,kAXSelectedTextAttribute) as? String,
               !selected.utf16.elementsEqual(c.text.utf16) { throw Self.changed }
            try checkWindow()
            guard Self.focusedField(root) == field else { throw Self.changed }
            try Desktop.sendKey(51,app:app)
            for wait in [30,60,100,200,350] {
                try await Task.sleep(for:.milliseconds(wait))
                try checkWindow()
                if let view = Self.capture(), sameWindow(view), let after = view.caret,
                   CFEqual(after.field,c.field), after.offset == 0, after.text.isEmpty { return view }
            }
            throw Notice("未核对到空白输入框，请检查。不会重复删除")
        }
        throw Notice("无法核对选区，未删除")
    }
}

extension Controller {
    func backInEditor() {
        guard liveMode, remote.exclusive, lastSource == "实体", let focus = LiveFocus.capture(),
              let caret = focus.caret else { endLive("已取消"); return }
        if let saved = live.cleared, saved.blank.sameWindow(focus),
           saved.blank.caret?.same(caret) == true, caret.text.isEmpty, Date() < saved.until {
            live.forgetClear()
            performLive {
                let edit = try await focus.insert(saved.text,assistant:self.canSubmit(focus))
                self.live.remember(edit)
                if self.prepareCenterSend(edit.after,source:"已恢复输入") { return "" }
                return "已恢复输入"
            }
            return
        }
        live.forgetClear()
        guard !caret.text.isEmpty else { endLive("输入框为空"); return }
        let edit = live.lastEdit
        let own = edit?.after.sameWindow(focus) == true && edit?.after.caret?.same(caret) == true
        let assistant = focus.isComposer && basicTargets.contains { destinations[$0].appID != nil && destinations[$0].appID == focus.app.bundleIdentifier }
        guard assistant || own else { endLive("请在助手输入框或刚听写的位置使用返回键"); return }
        if !assistant, let edit, edit.before.caret?.text.isEmpty == false {
            performLive {
                try await LiveFocus.undo(edit)
                self.live.forgetEdit()
                return "已撤销本次听写，保留原文"
            }
            return
        }
        performLive { [self] in
            let blank = try await focus.clearVerifiedDraft()
            self.live.forgetEdit()
            self.live.cleared = (blank,caret.text,Date().addingTimeInterval(15))
            self.live.clearTimer = Task { [weak self] in
                do { try await Task.sleep(for:.seconds(15)) } catch { return }
                self?.live.forgetClear()
            }
            return "已清空输入框，15 秒内再按返回可恢复"
        }
    }
}
