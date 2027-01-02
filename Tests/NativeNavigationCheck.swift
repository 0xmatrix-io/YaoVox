// SPDX-License-Identifier: GPL-3.0-only
import AppKit
#if canImport(NavigationCore)
@testable import NavigationCore
#endif
import MacWorkAX

/// In-process AppKit integration test. Only this window can receive actions.
/// No remote connection, keyboard events or real data. An opt-in benchmark
/// sends synthetic commands only, and exercises this window exclusively.
@main @MainActor final class NativeNavigationCheck:NSObject,NSApplicationDelegate,NSTableViewDataSource,NSTableViewDelegate {
    let rows = ["原片","字幕","配音"]
    let list = NSTableView()
    let sidebar = NSTableView()
    let pane = NSScrollView()
    let search = NSSearchField()
    let tabs = NSTabView()
    var window:NSWindow!
    var previewCount = 0
    var changes = 0
    var failures = 0
    var target:SkyTarget!
    let origin = "org.example.NavigationFixture"

    static func main() {
        let app = NSApplication.shared
        let controller = NativeNavigationCheck()
        app.delegate = controller
        withExtendedLifetime(controller) {app.run()}
    }
    func numberOfRows(in tableView:NSTableView) -> Int {rows.count}
    func tableView(_ tableView:NSTableView,viewFor tableColumn:NSTableColumn?,row:Int) -> NSView? {
        NSTextField(labelWithString:rows[row])
    }
    @objc func toggle(_ sender:NSButton) {
        changes += 1
        pane.isHidden.toggle()
        sender.title = pane.isHidden ? "显示侧边栏" : "隐藏侧边栏"
    }
    @objc func preview(_ sender:NSButton) {previewCount += 1}
    func applicationDidFinishLaunching(_ notification:Notification) {
        NSApp.setActivationPolicy(.accessory)
        window = NSWindow(contentRect:NSRect(x:0,y:0,width:560,height:300),styleMask:[.titled,.closable],backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false
        window.title = "遥声 · 本机辅助功能测试"
        let body = window.contentView!
        func addTable(_ table:NSTableView,_ scroll:NSScrollView,_ x:CGFloat) {
            scroll.frame = NSRect(x:x,y:18,width:248,height:100)
            let col = NSTableColumn(identifier:.init("tracks"))
            col.width = 236
            table.addTableColumn(col)
            table.headerView = nil
            table.rowHeight = 25
            table.dataSource = self
            table.delegate = self
            scroll.documentView = table
            body.addSubview(scroll)
            table.reloadData()
        }
        addTable(sidebar,pane,18)
        pane.setAccessibilityIdentifier("sidebar")
        pane.isHidden = true
        addTable(list,NSScrollView(),284)
        tabs.frame = NSRect(x:16,y:126,width:522,height:96)
        for title in ["素材","视频","音频"] {
            let item = NSTabViewItem(identifier:title)
            item.label = title
            item.view = NSView()
            tabs.addTabViewItem(item)
        }
        body.addSubview(tabs)
        search.frame = NSRect(x:18,y:245,width:200,height:25)
        body.addSubview(search)
        let button = NSButton(title:"显示侧边栏",target:self,action:#selector(toggle))
        button.frame = NSRect(x:225,y:244,width:120,height:30)
        body.addSubview(button)
        for x in [350,445] {
            let duplicate = NSButton(title:"预览",target:self,action:#selector(preview))
            duplicate.frame = NSRect(x:x,y:244,width:90,height:30)
            body.addSubview(duplicate)
        }
        window.center()
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(nil)
        Task {
            try? await Task.sleep(for:.milliseconds(300))
            let app = NSRunningApplication.current
            let root = AXUIElementCreateApplication(app.processIdentifier)
            guard let win = SkyWindow.windows(root).first(where:{(Desktop.get($0,kAXTitleAttribute) as? String) == window.title}) else {
                print("Cannot access the fixture's own AX window")
                exit(2)
            }
            target = SkyTarget(app:app,window:win,root:root)
            await run()
            window.orderOut(nil)
            exit(failures == 0 ? 0 : 1)
        }
    }
    func execute(_ step:LiveWalk.Step,walk:LiveWalk) async throws {
        guard case .navigation(let id,let goal) = step,id == origin else {throw Notice("unexpected target")}
        _ = try await InterfaceNavigator.run(.init(steps:[goal]),in:target,bound:nil,service:nil,progress:{_,_ in}) {
            guard self.target.app.processIdentifier == getpid(),self.window.isVisible else {throw LiveFocus.changed}
        }
        walk.confirmed(step)
    }
    func issue(_ spoken:String) async throws {
        let walk = LiveWalk()
        while let step = walk.next(spoken,origin:origin,at:1,final:true) {
            try await execute(step,walk:walk)
        }
        guard !walk.verified.isEmpty,!walk.hasRemainder else {throw Notice("incomplete plan")}
    }
    func check(_ command:String,verify:()->Bool) async {
        let start = ProcessInfo.processInfo.systemUptime
        do {
            try await issue(command)
            guard verify() else {throw Notice("wrong AppKit state")}
            print("PASS: \(command) \(Int((ProcessInfo.processInfo.systemUptime-start)*1000)) ms")
        } catch {
            failures += 1
            print("FAIL: \(command) \(error.localizedDescription)")
        }
    }
    func stream() async throws {
        let walk = LiveWalk()
        let partials = ["先展开侧边栏","把左边打开，然后选第二项","刚才那一栏，再选第二项，再选下一项"]
        let count = changes
        for (i,text) in partials.enumerated() {
            let clock = ProcessInfo.processInfo
            guard walk.next(text,origin:origin,at:clock.systemUptime,final:false) == nil else {throw Notice("unstable")}
            try await Task.sleep(for:.milliseconds(510))
            guard let step = walk.next(text,origin:origin,at:clock.systemUptime,final:false) else {throw Notice("missed \(i)")}
            try await execute(step,walk:walk)
            guard !pane.isHidden,changes == count+1,i == 0 || sidebar.selectedRow == i else {throw Notice("wrong control")}
        }
        guard walk.next("展开侧边栏，选第二项，再选下一项。",origin:origin,at:0,final:true) == nil,
              !walk.hasRemainder,walk.verified.count == 3 else {throw Notice("replayed at release")}
        print("PASS: revised streaming commands, 3 AppKit state changes before final transcript, 0 replays")
    }
    func benchmark() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let address = env["YAO_MODEL_URL"],let id = env["YAO_MODEL_ID"],
              let api = CommandService.API(rawValue:env["YAO_MODEL_API"] ?? "responses") else {throw Notice("Missing test settings")}
        let client = CommandClient(service:.init(address:address,api:api,model:id,noReasoning:true))
        let clock = ProcessInfo.processInfo
        func measure(_ words:String,_ allowed:[ComputerTool.Op],verify:()->Bool) async throws {
            let start = clock.systemUptime
            let (calls,tokens) = try await client.computerUse(words,app:"测试剪辑器",toolbar:[],completed:[],final:true)
            let received = clock.systemUptime
            guard calls.map(\.op) == allowed else {throw Notice("unexpected test tools \(calls)")}
            for call in calls {
                let step = try call.step(words:words,bundle:origin)
                _ = try await InterfaceNavigator.run(.init(steps:[step]),in:target,bound:nil,service:nil,progress:{_,_ in}) {
                    guard self.target.app.processIdentifier == getpid(),self.window.isVisible else {throw LiveFocus.changed}
                }
            }
            guard verify() else {throw Notice("unexpected AppKit state")}
            let end = clock.systemUptime
            print("PASS: \(words) model=\(Int((received-start)*1000))ms ui=\(Int((end-received)*1000))ms total=\(Int((end-start)*1000))ms tokens=\(tokens ?? -1)")
        }
        try await measure("光标放到能搜东西的地方",[.search]) {search.currentEditor() != nil}
        try await measure("给我换到第二个标签页",[.tab]) {tabs.selectedTabViewItem?.label == "视频"}
        try await measure("先切到第一个标签页，然后选列表第二项，再选列表最后一项",[.tab,.list,.list]) {
            tabs.selectedTabViewItem?.label == "素材" && list.selectedRow == 2
        }
        let start = clock.systemUptime
        let (calls,tokens) = try await client.computerUse("当前窗口选择个表情帮我发送",app:ToolSession.context("微信",chatVerified:true),toolbar:[],completed:[],final:true)
        guard calls.count == 1,calls[0].op == .send,calls[0].allowedBody(in:"") else {throw Notice("unexpected message proposal \(calls)")}
        print("PASS: message proposal only \(calls[0].value) model=\(Int((clock.systemUptime-start)*1000))ms tokens=\(tokens ?? -1)")
    }
    func run() async {
        if ProcessInfo.processInfo.environment["YAO_TEST_COMPUTER_TOOLS"] == "1" {
            do {try await benchmark()} catch {failures += 1;print("FAIL: \(error.localizedDescription)")}
            return
        }
        await check("聚焦搜索框") {search.currentEditor() != nil}
        await check("切到第二个标签页") {tabs.selectedTabViewItem?.label == "视频"}
        await check("切到下一个标签页") {tabs.selectedTabViewItem?.label == "音频"}
        await check("选列表第二项") {list.selectedRow == 1}
        await check("先展开侧边栏，然后选第二项") {!pane.isHidden && sidebar.selectedRow == 1 && changes == 1}
        await check("侧栏选配音") {sidebar.selectedRow == 2 && list.selectedRow == 1}
        await check("侧栏选原片，再选下一项") {sidebar.selectedRow == 1 && list.selectedRow == 1}
        list.selectRowIndexes(IndexSet(integer:1),byExtendingSelection:false)
        await check("切到第一个标签页，再选下一项") {tabs.selectedTabViewItem?.label == "视频" && list.selectedRow == 1}
        await check("切到第二个标签页，再选列表第三项") {tabs.selectedTabViewItem?.label == "视频" && list.selectedRow == 2}
        await check("选列表第一项，然后选下一项，再选最后一项") {list.selectedRow == 2}
        await check("收起侧边栏") {pane.isHidden && changes == 2}
        await check("收起侧边栏") {pane.isHidden && changes == 2}
        do {
            let start = ProcessInfo.processInfo.systemUptime
            let input = AgentMCP.parse(AgentMCP.navigate,["bundle":origin,
                "steps":[["op":"tab","value":"#2"],["op":"list","value":"#2"],["op":"list","value":"last"]]])!
            let plan = try AgentMCP.plan(input)
            var count = 0
            let cursor = NativeCursor()
            var points:[Int] = []
            _ = try await InterfaceNavigator.run(plan,in:target,bound:nil,service:nil,point:{frame,index in
                guard !frame.isEmpty else {return}
                points.append(index)
                cursor.point(frame,step:index,total:3)
            },progress:{i,_ in count = i},
                                                 validate:{guard self.target.app.processIdentifier == getpid() else {throw LiveFocus.changed}})
            cursor.hide()
            guard count == 3,points == [1,2,3],tabs.selectedTabViewItem?.label == "视频",list.selectedRow == 2 else {throw LiveFocus.changed}
            print("PASS: MCP native three-step batch \(Int((ProcessInfo.processInfo.systemUptime-start)*1000)) ms")
            var aborted = false
            do {
                _ = try await InterfaceNavigator.run(.init(steps:[plan.steps[1]]),in:target,bound:nil,service:nil,
                    progress:{_,_ in},validate:{throw CancellationError()})
            } catch is CancellationError {aborted = true}
            guard aborted,list.selectedRow == 2 else {throw LiveFocus.changed}
            print("PASS: MCP cancelled before mutation")
        } catch {failures += 1;print("FAIL: MCP batch \(error.localizedDescription)")}
        do {try await stream()} catch {failures += 1;print("FAIL: stream \(error.localizedDescription)")}
        do {
            try await issue("点击预览按钮")
            failures += 1
            print("FAIL: ambiguity accepted")
        } catch {
            if previewCount == 0 && error.localizedDescription == InterfaceState.ambiguous.localizedDescription {
                print("PASS: identical controls rejected before pressing")
            } else {failures += 1;print("FAIL: \(error.localizedDescription)")}
        }
        if failures > 0, let data = try? MacWork.snapshot(window:target.window),let frame = Desktop.composerBounds(target.window) {
            let controls = InterfaceState(data,window:frame).controls
            for c in controls {print("fixture:",c.role,c.zone,c.label,c.selected)}
        }
    }
}
