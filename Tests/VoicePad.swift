import AppKit

/// An unsaved, memory-only target for manual voice control integration tests.
@main @MainActor final class VoicePad:NSObject, NSApplicationDelegate {
    var w:NSWindow!
    let input = NSTextField()
    let count = NSTextField(labelWithString:"已点击 0 次")
    var taps = 0
    static func main() {
        let app = NSApplication.shared
        let delegate = VoicePad()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
    func applicationDidFinishLaunching(_ n:Notification) {
        NSApp.setActivationPolicy(.regular)
        let file = NSMenu(title:"听写测试")
        file.addItem(withTitle:"退出",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        let menu = NSMenu(); menu.addItem(withTitle:"听写测试",action:nil,keyEquivalent:"").submenu = file
        NSApp.mainMenu = menu
        w = NSWindow(contentRect:NSRect(x:0,y:0,width:520,height:224),styleMask:[.titled,.closable],backing:.buffered,defer:false)
        w.isReleasedWhenClosed = false; w.title = "听写测试 · 仅在本地显示"
        let label = NSTextField(labelWithString:"按住遥控器话筒说话，松手后看这里")
        label.font = .systemFont(ofSize:18,weight:.semibold)
        input.font = .systemFont(ofSize:20); input.placeholderString = "等待听写…"; input.controlSize = .large
        let test = NSButton(title:"测试",target:self,action:#selector(tap))
        test.controlSize = .large
        let items = NSStackView(views:[test,count]); items.spacing = 18
        let stack = NSStackView(views:[label,input,items]); stack.orientation = .vertical; stack.spacing = 22; stack.alignment = .leading
        stack.translatesAutoresizingMaskIntoConstraints = false
        let root = w.contentView!
        root.addSubview(stack)
        NSLayoutConstraint.activate([stack.leftAnchor.constraint(equalTo:root.leftAnchor,constant:26),
            stack.centerYAnchor.constraint(equalTo:root.centerYAnchor),input.widthAnchor.constraint(equalToConstant:468)])
        w.center(); w.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps:true)
        w.makeFirstResponder(input)
    }
    @objc func tap() { taps += 1; count.stringValue = "已点击 \(taps) 次" }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication) -> Bool { true }
}
