import SwiftUI
import AppKit

@main @MainActor final class YaoVoxApp: NSObject, NSApplicationDelegate {
    private var eventMonitor: Any?
    private var quitting = false
    private var finished = false
    private var window:NSWindow!
    private var model:Controller!
    static func main() {
        if CommandLine.arguments.dropFirst().first == "--mcp" {
            MCPStdio.serve()
            return
        }
        let app = NSApplication.shared
        let delegate = YaoVoxApp()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
    func applicationDidFinishLaunching(_ notification:Notification) {
        let args = ProcessInfo.processInfo.arguments
        let preview = args.contains("--preview")
        NSApp.setActivationPolicy(preview ? .prohibited : .regular)
        let menu = NSMenu()
        let main = menu.addItem(withTitle:"YaoVox",action:nil,keyEquivalent:"")
        let file = NSMenu(title:"YaoVox")
        main.submenu = file
        file.addItem(withTitle:"显示控制器",action:#selector(showPanel),keyEquivalent:"1").target = self
        file.addItem(withTitle:"隐藏控制器",action:#selector(NSApplication.hide(_:)),keyEquivalent:"h")
        file.addItem(withTitle:"退出 YaoVox",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        let edit = menu.addItem(withTitle:"编辑",action:nil,keyEquivalent:"")
        let e = NSMenu(title:"编辑")
        edit.submenu = e
        for (label,action,key) in [("撤销","undo:","z"),("重做","redo:","Z"),("剪切","cut:","x"),("复制","copy:","c"),("粘贴","paste:","v"),("全选","selectAll:","a")] {
            e.addItem(withTitle:label,action:Selector(action),keyEquivalent:key)
        }
        NSApp.mainMenu = menu
        model = Controller(saved:!preview)
        if !preview && model.setup.mcpEnabled == true { model.setMCP(true) }
        model.bringForward = { [weak self] in self?.showPanel() }
        model.simpleStart()
        if args.contains("--compare") { model.changeMode(3) }
        else if args.contains("--live") || (!preview && UserDefaults.standard.bool(forKey:"reconnect")) { model.changeMode(1) }
        let view = NSHostingView(rootView:RemoteHome(c:model,remote:model.remote))
        view.sizingOptions = [.minSize]
        window = NSWindow(contentRect:NSRect(x:0,y:0,width:740,height:676),styleMask:[.titled,.closable,.miniaturizable,.resizable],backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false
        window.identifier = .init("remote.controller")
        window.title = "YaoVox"
        window.contentView = view
        window.level = .normal
        window.collectionBehavior = [.moveToActiveSpace,.fullScreenAuxiliary]
        window.center()
        if preview {
            window.setFrameOrigin(NSPoint(x:-5000,y:-5000))
            window.orderBack(nil)
            Task {
                try? await Task.sleep(for:.milliseconds(600))
                view.layoutSubtreeIfNeeded()
                if let rep = view.bitmapImageRepForCachingDisplay(in:view.bounds) {
                    view.cacheDisplay(in:view.bounds,to:rep)
                    try? rep.representation(using:.png,properties:[:])?.write(to:URL(fileURLWithPath:args.last ?? ""))
                }
                finished = true
                NSApp.terminate(nil)
            }
        } else {
            showPanel()
            window.makeFirstResponder(nil)
            eventMonitor = NSEvent.addLocalMonitorForEvents(matching:[.keyDown,.keyUp]) { [weak self] e in
                guard let self, self.model.testOnly, !self.model.sheet, !self.model.remote.exclusive,
                      e.window === self.window, NSApp.modalWindow == nil, e.modifierFlags.intersection([.command,.option,.control]).isEmpty else { return e }
                let editable = self.window.firstResponder is NSTextView
                let keys:[UInt16:ButtonCode] = [123:.left,124:.right,125:.down,126:.up,36:.center,53:.back,115:.home,96:.mic,34:.mic,51:.back,50:.tv]
                guard let code = keys[e.keyCode], !editable || e.keyCode == 96 else { return e }
                if !e.isARepeat { self.model.localPreview(code,down:e.type == .keyDown) }
                return nil
            }
            if args.contains("--pair") || UserDefaults.standard.bool(forKey:"reconnect") { model.remote.enable() }
        }
    }
    @objc func showPanel() {
        NSApp.activate(ignoringOtherApps:true)
        window.makeKeyAndOrderFront(nil)
    }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows:Bool) -> Bool {
        showPanel(); return true
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender:NSApplication) -> NSApplication.TerminateReply {
        guard let model, !finished else { return .terminateNow }
        if quitting { return .terminateCancel }
        if !model.launched.isEmpty || model.busy {
            let alert = NSAlert()
            alert.messageText = "结束当前操作并退出？"
            alert.informativeText = "退出会关闭由此控制器启动的命令行会话。桌面应用不受影响。"
            alert.addButton(withTitle:"取消"); alert.addButton(withTitle:"退出")
            if alert.runModal() == .alertFirstButtonReturn { return .terminateCancel }
        }
        quitting = true
        if let eventMonitor { NSEvent.removeMonitor(eventMonitor) }
        Task { await model.shutdown(); finished = true; sender.terminate(nil) }
        return .terminateCancel
    }
}
