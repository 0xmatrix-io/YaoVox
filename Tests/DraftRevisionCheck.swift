// SPDX-License-Identifier: GPL-3.0-only
import AppKit

/// Exercise the same scoped AX reads and writes as dictation, only in this test process.
@main @MainActor final class DraftRevisionCheck:NSObject,NSApplicationDelegate {
    let input = NSTextField(string:"🍎 周五我们约个会议。")
    let window = NSWindow(contentRect:NSRect(x:0,y:0,width:450,height:105),
                          styleMask:[.titled,.closable],backing:.buffered,defer:false)
    static func main() {
        let app = NSApplication.shared
        let test = DraftRevisionCheck()
        app.delegate = test
        withExtendedLifetime(test) {app.run()}
    }
    func snapshot() throws -> LiveFocus {
        let app = NSRunningApplication.current
        let root = AXUIElementCreateApplication(getpid())
        guard let w = Desktop.element(root,kAXFocusedWindowAttribute),
              let field = LiveFocus.focusedField(root),
              let state = LiveFocus.readCaret(field,app,includingSelection:true) else {throw LiveFocus.unavailable}
        return LiveFocus(app:app,window:w,caret:state.length == 0 ? state : nil,field:field,
                         marked:state.length == 0 ? nil : state)
    }
    func applicationDidFinishLaunching(_ notification:Notification) {
        NSApp.setActivationPolicy(.regular)
        window.title = "遥声 · 草稿改词测试"
        input.frame = NSRect(x:20,y:35,width:410,height:32)
        window.contentView?.addSubview(input)
        window.center();window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps:true)
        window.makeFirstResponder(input)
        Task {
            do {
                try await Task.sleep(for:.milliseconds(400))
                guard let editor = input.currentEditor() as? NSTextView else {throw LiveFocus.unavailable}
                editor.setSelectedRange(NSRange(location:0,length:0))
                let change = DraftRevision.parse("把输入框里的周五改成周六。",selected:false)!
                let first = try snapshot()
                _ = try await first.revise(change)
                guard input.stringValue == "🍎 周六我们约个会议。" else {throw LiveFocus.changed}
                print("PASS: replace only a named draft term following an emoji")
                input.stringValue = "周五和周五"
                editor.setSelectedRange(NSRange(location:3,length:2))
                let second = try snapshot()
                guard second.caret == nil,second.marked != nil else {throw LiveFocus.changed}
                _ = try await second.revise(DraftRevision.parse("改成周六",selected:true)!)
                guard input.stringValue == "周五和周六" else {throw LiveFocus.changed}
                print("PASS: only the selected occurrence changed")
                let third = try snapshot()
                input.stringValue = "手动修改后的周五"
                do {
                    _ = try await third.revise(change)
                    throw Notice("changed draft accepted")
                } catch let n as Notice where n.message == LiveFocus.changed.message {}
                guard input.stringValue == "手动修改后的周五" else {throw LiveFocus.changed}
                print("PASS: manual change blocked the pending revision")
                exit(0)
            } catch {
                print("Draft revision failure",error.localizedDescription)
                exit(1)
            }
        }
    }
}
