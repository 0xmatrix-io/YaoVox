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
    var clears = true
    var receivedKeys:[UInt16] = []
    @objc func record(_ sender:NSButton) {
        tapped.append(sender.title)
        if clears { input.stringValue = "" }
    }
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
            @MainActor func submit() async throws {
                _ = try await Desktop.submitText(field:field,app:app,sendKey:.automatic) {
                    guard app.processIdentifier == getpid(),Desktop.foreground(app) else { throw LiveFocus.changed }
                }
            }
            do {
                try await submit()
                try await Task.sleep(for:.milliseconds(120))
                guard tapped == ["立即插话"] else { throw Notice("Unexpected follow-up") }
                input.stringValue = "第二次本机测试"
                buttons[1].isHidden = true; buttons[2].isHidden = true
                do { try await submit(); throw Notice("Stop not blocked") }
                catch let n as Notice where n.message.contains("保留草稿") {}
                buttons[0].title = "发送 (Enter)"
                try await submit()
                try await Task.sleep(for:.milliseconds(120))
                guard tapped == ["立即插话","发送 (Enter)"] else { throw Notice("Unexpected send") }
                print("PASS: local AX follow-up, stop refused, idle send pressed exactly once")
                buttons[0].title = "傳送"
                try await Task.sleep(for:.milliseconds(100))
                let controls = Desktop.composerControls(field)
                guard controls.count == 1, controls[0].1 == .send else { throw Notice("Missing local send button") }
                let button = controls[0].0
                try ComposerSubmission.clickOnce(button,app:app) {
                    guard app.processIdentifier == getpid(), Desktop.foreground(app) else { throw LiveFocus.changed }
                }
                try await Task.sleep(for:.milliseconds(250))
                guard tapped == ["立即插话","发送 (Enter)","傳送"] else { throw Notice("Unexpected mouse event count") }
                print("PASS: one targeted click reached the local send button")
                input.stringValue = "草稿未清空"
                clears = false
                buttons[0].title = "Send message (Ctrl+Enter)"
                do { try await submit(); throw Notice("No-op accepted as success") }
                catch let n as Notice where n.message.contains("草稿还在") {}
                guard tapped.count == 4 else { throw Notice("No-op retried") }
                buttons[0].isEnabled = false
                do { try await submit(); throw Notice("Disabled accepted") }
                catch let n as Notice where n.message.contains("保留草稿") {}
                guard tapped.count == 4 else { throw Notice("Disabled pressed") }
                print("PASS: unchanged draft, no retry and disabled control refused")
                // Observe what actually reaches the fixture. NSTextField's
                // target action also depends on the field editor ending.
                let monitor = NSEvent.addLocalMonitorForEvents(matching:.keyDown) { event in
                    self.receivedKeys.append(event.keyCode)
                    if self.clears, event.keyCode == 36 { self.input.stringValue = "" }
                    return nil
                }
                defer { if let monitor { NSEvent.removeMonitor(monitor) } }
                buttons[0].isEnabled = true
                buttons[0].title = "发送"
                window.makeFirstResponder(input)
                let chat = try ComposerSubmission.capture(field:field,app:app)
                @MainActor func pressReturn(_ controls:[ComposerAction]) throws {
                    let key = ComposerSubmission.preferredKey(appID:"com.openai.codex",configured:.automatic)!
                    _ = try chat.pressKey(key,controls:controls) {
                        guard app.processIdentifier == getpid(), Desktop.foreground(app) else { throw LiveFocus.changed }
                    }
                }
                do { try pressReturn([.interrupt]); throw Notice("Sent while stopped") }
                catch let n as Notice where n.message.contains("保留草稿") {}
                try pressReturn([.send])
                do { _ = try await chat.checkOutcome(); throw Notice("Return no-op accepted") }
                catch let n as Notice where n.message.contains("草稿还在") {}
                guard receivedKeys == [36], tapped.count == 4 else { throw Notice("Unexpected key or mouse action: \(receivedKeys)") }
                window.makeFirstResponder(input)
                clears = true
                try pressReturn([])
                _ = try await chat.checkOutcome()
                guard receivedKeys == [36,36], tapped.count == 4 else { throw Notice("Return did not clear the fixture") }
                print("PASS: confirmed Return with or without send button, no click, retry or stop action")
                exit(0)
            } catch { print(error.localizedDescription,tapped); exit(1) }
        }
    }
}
