import AppKit

/// A private, in-memory window. No message, account, network, or external application.
@main @MainActor final class ComposerCheck:NSObject,NSApplicationDelegate {
    var window:NSWindow!
    let input = NSTextField(string:"仅用于本机按键测试")
    var tapped:[String] = []
    static func main() {
        let app = NSApplication.shared
        let controller = ComposerCheck()
        app.delegate = controller
        withExtendedLifetime(controller) { app.run() }
    }
    @objc func record(_ sender:NSButton) { tapped.append(sender.title) }
    func applicationDidFinishLaunching(_ notification:Notification) {
        NSApp.setActivationPolicy(.regular)
        window = NSWindow(contentRect:NSRect(x:0,y:0,width:500,height:150),styleMask:[.titled,.closable],backing:.buffered,defer:false)
        window.title = "YaoVox · 仅本机按钮测试"
        input.frame = NSRect(x:20,y:94,width:446,height:28)
        window.contentView?.addSubview(input)
        let names = ["停止本轮","立即插话","加入待发队列"]
        let buttons = names.enumerated().map { index,name in
            let b = NSButton(title:name,target:self,action:#selector(record(_:)))
            b.frame = NSRect(x:15 + 150*index,y:30,width:145,height:32)
            window.contentView?.addSubview(b)
            return b
        }
        window.center(); window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps:true); window.makeFirstResponder(input)
        Task {
            try? await Task.sleep(for:.milliseconds(400))
            let app = NSRunningApplication.current
            let root = AXUIElementCreateApplication(app.processIdentifier)
            guard Desktop.foreground(app),let field = Desktop.element(root,kAXFocusedUIElementAttribute) else {
                print("No local AX focus"); exit(2)
            }
            @MainActor func submit() throws {
                _ = try Desktop.submitText(field:field,app:app,sendKey:.automatic) {
                    guard app.processIdentifier == getpid(),Desktop.foreground(app) else { throw LiveFocus.changed }
                }
            }
            do {
                try submit()
                try await Task.sleep(for:.milliseconds(120))
                guard tapped == ["立即插话"] else { throw Notice("Unexpected follow-up") }
                buttons[1].isHidden = true; buttons[2].isHidden = true
                do { try submit(); throw Notice("Stop not blocked") }
                catch let n as Notice where n.message.contains("保留草稿") {}
                buttons[0].title = "发送 (Enter)"
                try submit()
                try await Task.sleep(for:.milliseconds(120))
                guard tapped == ["立即插话","发送 (Enter)"] else { throw Notice("Unexpected send") }
                print("PASS: local AX follow-up, stop refused, idle send pressed exactly once")
                exit(0)
            } catch { print(error.localizedDescription,tapped); exit(1) }
        }
    }
}
