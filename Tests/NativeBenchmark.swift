// SPDX-License-Identifier: GPL-3.0-only
// A test-only AppKit window. Its stdio interface resets and observes its
// own controls. It never sends input to, or inspects, another process.
import AppKit

@main @MainActor final class NativeBenchmark:NSObject,NSApplicationDelegate,NSTableViewDelegate,NSTableViewDataSource {
    let mail = CommandLine.arguments.contains("--mail")
    let contacts = ["测试联系人甲","林小遥","测试联系人乙"]
    let inbox = NSTableView()
    let reply = NSTextField()
    let subject = NSTextField(labelWithString:"选择收件箱中的联系人")
    func numberOfRows(in tableView:NSTableView) -> Int {contacts.count}
    func tableView(_ tableView:NSTableView,viewFor tableColumn:NSTableColumn?,row:Int) -> NSView? {
        NSTextField(labelWithString:contacts[row])
    }
    func tableViewSelectionDidChange(_ note:Notification) {
        let selected = inbox.selectedRow
        reply.isEnabled = selected >= 0
        reply.stringValue = ""
        subject.stringValue = selected == 1 ? "林小遥 · 请确认演示时间和会议室" : "请选择待回复的邮件"
    }
    func setupMail(_ content:NSView) {
        window.title = "YaoVox Lab · 模拟收件箱 · 无发送功能"
        let scroll = NSScrollView(frame:NSRect(x:16,y:25,width:150,height:160))
        let column = NSTableColumn(identifier:.init("contacts"))
        column.width = 146
        inbox.addTableColumn(column)
        inbox.headerView = nil
        inbox.rowHeight = 36
        inbox.dataSource = self
        inbox.delegate = self
        scroll.documentView = inbox
        content.addSubview(scroll)
        inbox.reloadData()
        subject.frame = NSRect(x:180,y:140,width:290,height:30)
        content.addSubview(subject)
        reply.frame = NSRect(x:180,y:60,width:280,height:64)
        reply.placeholderString = "回复草稿"
        reply.setAccessibilityLabel("回复草稿")
        reply.isEnabled = false
        content.addSubview(reply)
    }
    let tabs = NSTabView()
    let search = NSSearchField()
    let toggle = NSButton()
    let side = NSTextField(labelWithString:"侧边栏已展开")
    let window = NSWindow(contentRect:NSRect(x:0,y:0,width:480,height:210),
                          styleMask:[.titled,.closable],backing:.buffered,defer:false)
    static func main() {
        let app = NSApplication.shared
        let lab = NativeBenchmark()
        app.delegate = lab
        withExtendedLifetime(lab) { app.run() }
    }
    func applicationDidFinishLaunching(_ note:Notification) {
        NSApp.setActivationPolicy(.regular)
        window.title = "YaoVox Lab"
        window.isReleasedWhenClosed = false
        window.center()
        guard let content = window.contentView else {exit(1)}
        if mail {setupMail(content)} else {
            setupControls(content)
        }
        reset()
        report()
        Task.detached { [weak self] in
            while let line = readLine() {
                await self?.handle(line)
            }
            await self?.stop()
        }
    }
    func setupControls(_ content:NSView) {
        search.frame = NSRect(x:22,y:153,width:245,height:28)
        search.placeholderString = "搜索"
        search.setAccessibilityLabel("搜索")
        content.addSubview(search)
        toggle.frame = NSRect(x:280,y:150,width:170,height:33)
        toggle.bezelStyle = .rounded
        toggle.target = self
        toggle.action = #selector(expandPanel)
        content.addSubview(toggle)
        tabs.frame = NSRect(x:20,y:20,width:440,height:112)
        for name in ["素材","视频","音频"] {
            let tab = NSTabViewItem(identifier:name)
            tab.label = name
            tab.view = NSView()
            tabs.addTabViewItem(tab)
        }
        content.addSubview(tabs)
        side.frame = NSRect(x:43,y:52,width:225,height:24)
        content.addSubview(side)
    }
    func reset() {
        side.isHidden = true
        toggle.title = "显示侧边栏"
        if mail {inbox.deselectAll(nil)} else {tabs.selectTabViewItem(at:0)}
        search.stringValue = ""
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps:true)
        window.makeFirstResponder(nil)
    }
    @objc func expandPanel() {
        side.isHidden.toggle()
        toggle.title = side.isHidden ? "显示侧边栏" : "隐藏侧边栏"
    }
    func report() {
        var json:[String:Any] = ["focus":search.currentEditor() != nil,"panel":!side.isHidden,
            "tab":tabs.selectedTabViewItem.map{tabs.indexOfTabViewItem($0)} ?? 0,"active":NSApp.isActive,
            "window":window.windowNumber,"pid":getpid()]
        if mail {
            json["contact"] = inbox.selectedRow
            json["replyFocused"] = reply.currentEditor() != nil
            json["draftMatches"] = reply.stringValue == "收到，周四 15:30 在松林会议室见。"
        }
        var data = try! JSONSerialization.data(withJSONObject:json)
        data.append(10)
        FileHandle.standardOutput.write(data)
    }
    func handle(_ line:String) {
        if line == "reset" {reset()}
        if line == "quit" {stop();return}
        report()
    }
    func stop() {NSApp.terminate(nil)}
    func applicationShouldTerminateAfterLastWindowClosed(_ app:NSApplication) -> Bool {true}
}
