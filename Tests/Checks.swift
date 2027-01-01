import AppKit
import Foundation
@main struct Checks {
    @MainActor private static func testWindows() {
        precondition(ButtonCode.left.windowStep == -1 && ButtonCode.right.windowStep == 1)
        precondition(ButtonCode.allCases.filter { $0.windowStep != nil }.count == 2)
        precondition(ButtonCode.plus.liveEffect == "下一个助手" && ButtonCode.minus.liveEffect == "上一个助手")
        precondition(ButtonCode.left.liveEffect == "上一个窗口" && ButtonCode.right.liveEffect == "下一个窗口")
        var windows = WindowCycle<String>()
        let a1 = "A#1", a2 = "A#2", b = "B#1", c = "C#1"
        precondition(windows.target(in:[a1,a2,b],current:a1,step:1) == a2)
        precondition(windows.target(in:[a2,a1,b],current:a2,step:1) == b)
        precondition(windows.target(in:[b,a2,a1],current:b,step:1) == a1)
        precondition(windows.target(in:[a1,b,a2],current:a1,step:-1) == b)
        precondition(windows.target(in:[b,a1],current:b,step:-1) == a1)
        precondition(windows.target(in:[c,a1,b],current:b,step:1) == c)
        precondition(windows.target(in:[c,c],current:c,step:1) == nil)
        precondition(windows.target(in:[],current:nil,step:1) == nil)
        precondition(windows.target(in:[a1,b],current:nil,step:1) == a1)
        precondition(windows.target(in:[a1,b],current:nil,step:-1) == b)
        let frame = CGRect(x:-926,y:44,width:800,height:640)
        precondition(WindowSwitch.matches(frame,frame.offsetBy(dx:1,dy:-1)))
        precondition(!WindowSwitch.matches(frame,frame.offsetBy(dx:200,dy:0)))
        func rank(_ label:String,role:String = "AXTextArea",kind:String = "",id:String = "editor") -> Int? {
            LiveFocus.inputRank(role:role,subrole:kind,details:label,appID:id)
        }
        precondition(rank("搜尋對話") == nil && rank("地址栏") == nil && rank("Search messages") == nil)
        precondition(rank("Prompt",kind:"AXSecureTextField") == nil && rank("",kind:"AXSearchField") == nil)
        precondition(rank("Prompt",id:"com.apple.Terminal") == nil)
        precondition(LiveFocus.bestInput([rank("")!,rank("與 Codex 協作")!,rank("",role:"AXTextField")!]) == 1)
        precondition(LiveFocus.bestInput([rank("Message")!,rank("Prompt")!]) == nil)
        precondition(LiveFocus.bestInput([]) == nil)
        print("PASS: focus ranking, ambiguous fields, search, address, secure and terminal exclusions")
        let normal = Controller(saved:false)
        normal.simpleStart()
        for mode in [1,2] {
            normal.changeMode(mode)
            let initial = normal.selected
            normal.draft = "保留现有草稿"
            for button in [ButtonCode.left,.right] {
                normal.remote.button(button,true)
                normal.remote.button(button,false)
                precondition(normal.selected == initial && !normal.busy && normal.status.contains("切换窗口"))
                precondition(normal.draft == "保留现有草稿" && normal.activity == button.liveEffect)
            }
        }
        print("PASS: window key routing, stable order, reverse, same app, open, close, wrap, preserve drafts")
    }

    @MainActor static func testDelayedFocus() {
        let session = LiveSession()
        let app = NSRunningApplication.current
        let window = AXUIElementCreateApplication(getpid())
        let other = AXUIElementCreateSystemWide()
        let empty = LiveFocus(app:app,window:window,caret:nil,field:nil)
        let pending = LiveFocus(app:app,window:window,caret:nil,field:window)
        let ready = LiveFocus(app:app,window:window,caret:.init(field:window,text:"",offset:0),field:window)
        session.origin = app.processIdentifier
        session.observeFocus(nil)
        session.observeFocus(empty)
        session.observeFocus(pending)
        session.observeFocus(nil)
        session.observeFocus(empty)
        precondition(!session.switched && session.capture?.field == window)
        session.observeFocus(ready)
        precondition(session.capture?.caret != nil)
        session.capture = pending
        session.observeFocus(LiveFocus(app:app,window:window,caret:nil,field:other))
        session.observeFocus(ready)
        precondition(session.switched && session.capture?.caret == nil)
        session.switched = false
        session.observeFocus(LiveFocus(app:app,window:other,caret:nil,field:nil))
        precondition(session.switched)
        session.switched = false
        session.origin = app.processIdentifier &+ 1
        session.observeFocus(ready)
        precondition(session.switched)
        print("PASS: transient AX misses, delayed caret, switched field, window and app")
    }

    @MainActor static func testSpeechEditing() throws {
        testDelayedFocus()
        func placeholder(_ text:String,_ offset:Int,_ web:Bool = true) -> String? {
            LiveFocus.missingSuffix(original:"\n",offset:0,words:"你好",current:text,caret:offset,webEditor:web)
        }
        precondition(placeholder("你好",2) == "" && placeholder("你好\n",2) == "")
        precondition(placeholder("你好",2,false) == nil && placeholder("你好",1) == nil)
        precondition(placeholder("你",1) == nil && placeholder("你坏",2) == nil)
        precondition(LiveFocus.missingSuffix(original:"",offset:0,words:"你好",current:"你好\n",caret:2,webEditor:true) == "")
        precondition(LiveFocus.missingSuffix(original:"",offset:0,words:"你好",current:"你\n",caret:1,webEditor:true) == nil)
        precondition(LiveFocus.missingSuffix(original:"\n",offset:0,words:"你 好",current:"你\u{a0}好",caret:3,webEditor:true) == "")
        precondition(LiveFocus.missingSuffix(original:"草稿\n",offset:0,words:"你好",current:"你好",caret:2,webEditor:true) == nil)
        let short = "嗯，然后然后，语音输入有点卡座，先不要改。"
        precondition(SpokenText.format(short).contains("有点卡住"))
        let long = "语音课的演示是关于角色配音的，播放速度有点卡座了，另外，长距的话，可以先检查朗读停顿然后再看一遍字幕，最后请保留 Demo 3.14 和 12 张图，以便对照"
        let final = SpokenText.format(long)
        precondition(final.contains("有点卡住了。\n\n另外") && final.contains("长句的话"))
        precondition(final.hasSuffix("。\n\n最后请保留 Demo 3.14 和 12 张图，以便对照。"))
        precondition(DictationRoute.classify(long,editing:true) == .type(final))
        precondition(DictationRoute.classify("听写，"+long,editing:true) == .type(long))
        precondition(SpokenText.format(long+"，请给餐厅订个卡座").contains("订个卡座"))
        let verbatim = long+"，地址 https://example.com/32.1"
        precondition(SpokenText.format(verbatim) == verbatim)
        precondition(!SpokenText.isLong(String(repeating:"字",count:59)))
        precondition(SpokenText.isLong(String(repeating:"字",count:60)))
        let old = "A🌼B"
        func confirmed(_ after:String,_ caret:Int) -> Bool {
            LiveFocus.matchesInsertion(before:old,offset:3,words:"12 元\n\n好",after:after,caret:caret)
        }
        precondition(confirmed("A🌼12\u{a0}元\u{2028}\u{2028}好B",10))
        precondition(confirmed("A🌼12 元\r\n\r\n好B",12))
        precondition(!confirmed("A🌼12 元B",7) && !confirmed("A🌼13 元\n\n好B",10))
        precondition(!confirmed("A🌼12 元\n\n好C",10) && !confirmed("C🌼12 元\n\n好B",10))
        precondition(!confirmed("A🌼12 元\n\n好B",9))
        let choices = ["1 允许，使用标准格式","2 使用精简格式"]
        precondition(AnswerOptions.canChoose(0,labels:choices,appID:"com.openai.codex"))
        precondition(!AnswerOptions.canChoose(0,labels:choices,appID:"com.apple.systempreferences"))
        for label in ["允许，长段优先","1 允许访问","1 允许，永久删除","1 允许，付款"] {
            precondition(!AnswerOptions.canChoose(0,labels:[label,choices[1]],appID:"com.openai.codex"))
        }
        print("PASS: long speech, raw override, protected names/numbers/negation, normalized readback, restricted numbered answer")
        let b = NSPasteboard.withUniqueName()
        defer { b.releaseGlobally() }
        let first = NSPasteboardItem()
        first.setString("before",forType:.string)
        first.setString("<b>before</b>",forType:.html)
        let second = NSPasteboardItem()
        second.setString("other",forType:.string)
        b.clearContents()
        precondition(b.writeObjects([first,second]))
        let paste = try TemporaryPaste.prepare(final,on:b) {}
        precondition(paste?.ownsContents == true && b.string(forType:.string) == final)
        precondition(b.types?.contains(TemporaryPaste.concealed) == true)
        try paste?.restore()
        precondition(b.pasteboardItems?.count == 2 && b.string(forType:.html) == "<b>before</b>")
        precondition(b.pasteboardItems?.last?.string(forType:.string) == "other")
        let other = try TemporaryPaste.prepare(long,on:b) {}
        b.clearContents(); b.setString("new copy",forType:.string)
        try other?.restore()
        precondition(b.string(forType:.string) == "new copy")
        let sensitive = NSPasteboardItem()
        sensitive.setString("unread",forType:.string)
        sensitive.setData(Data(),forType:TemporaryPaste.concealed)
        b.clearContents(); b.writeObjects([sensitive])
        let revision = b.changeCount
        let skipped = try TemporaryPaste.prepare(long,on:b) { preconditionFailure() }
        precondition(skipped == nil && revision == b.changeCount)
        b.clearContents(); b.setString("original",forType:.string)
        do {
            _ = try TemporaryPaste.prepare(long,on:b) { throw LiveFocus.changed }
            preconditionFailure()
        } catch is Notice { precondition(b.string(forType:.string) == "original") }
        let raced = try TemporaryPaste.prepare(long,on:b) {
            b.clearContents(); b.setString("simultaneous copy",forType:.string)
        }
        precondition(raced == nil && b.string(forType:.string) == "simultaneous copy")
        print("PASS: private board restore with HTML and multiple items, new copy preserved, sensitive data skipped, changed focus refused")
    }
    @MainActor static func testComputerUse() async throws {
        var setup = RemoteSetup()
        precondition(setup.computerMode == .local)
        for mode in ComputerMode.allCases {
            setup.computerMode = mode
            let restored = try JSONDecoder().decode(RemoteSetup.self,from:JSONEncoder().encode(setup))
            precondition(restored.computerMode == mode && restored.current == setup.current)
        }
        var unknown = try JSONSerialization.jsonObject(with:JSONEncoder().encode(setup)) as! [String:Any]
        unknown["computerChoice"] = "removed"
        let fallback = try JSONDecoder().decode(RemoteSetup.self,from:JSONSerialization.data(withJSONObject:unknown))
        precondition(fallback.computerMode == .local)
        precondition(WindowCommand.safeComputerTarget("搜索",spoken:"点一下右上角的搜索按钮"))
        for label in ["删除","允许","支付","发送","暂停","停止任务","搜索然后点确定","send","Install"] {
            precondition(!WindowCommand.safeComputerTarget(label,spoken:"点击" + label))
        }
        let request:CodexComputer.Object = ["threadId":"t","turnId":"v","serverName":"cua_repl","mode":"form",
            "requestedSchema":["type":"object","properties":CodexComputer.Object()]]
        func prompt(_ tool:String,_ risk:String = "low",app:String = "demo",turn:String = "v",server:String = "cua_repl") -> Bool {
            var params = request
            params["serverName"] = server
            params["_meta"] = ["codex_approval_kind":"mcp_tool_call","connector_id":"computer-use",
                               "riskLevel":risk,"tool_name":tool,"tool_params":["app":app]] as CodexComputer.Object
            return CodexComputer.access(params,thread:"t",turn:turn,bundle:"demo",screen:false) == .window
        }
        precondition(prompt("get_app_state") && prompt("click"))
        precondition(!prompt("get_app_state",turn:"stale") && !prompt("click",app:"other"))
        precondition(!prompt("click","high") && !prompt("click",server:"external") && !prompt("type"))
        let screen = CodexComputer(bundle:"demo",screen:true)
        let window = CodexComputer(bundle:"demo")
        precondition(screen.threadConfig.isEmpty && !window.threadConfig.isEmpty)
        precondition(!screen.instructions.contains("Never list or switch apps") && window.instructions.contains("Never list or switch apps"))
        for raw in ["打开系统设置。","打开系统设置，再找到蓝牙页面","切到微信看看左边有什么","请把这个页面向下滚动两次","下一页","聚焦输入框","显示按钮","概括两个窗口的区别"] {
            let task = ScreenCommand(raw,choices:[])
            precondition(task.words == raw && screen.userMessage(task.words) == raw)
            if raw == "打开系统设置。" { precondition(task.launchBundle == "com.apple.systempreferences") }
            else { precondition(task.launchBundle == nil) }
        }
        for action in ["get_app_state","click","scroll","click","press_key"] {
            var params = request
            params["_meta"] = ["codex_approval_kind":"mcp_tool_call","connector_id":"computer-use",
                               "riskLevel":"low","tool_name":action,"tool_params":["app":"another.app"]] as CodexComputer.Object
            precondition(CodexComputer.access(params,thread:"t",turn:"v",bundle:"demo",screen:true) == .application("another.app"))
            precondition(CodexComputer.access(params,thread:"t",turn:"stale",bundle:"demo",screen:true) == nil)
            precondition(CodexComputer.access(params,thread:"t",turn:"v",bundle:"demo",screen:false) == nil)
        }
        print("PASS: unmodified screen requests, native app hints, compound tasks, cross-app approvals, isolated window policy")
        let multi = ScreenCommand("打开系统设置找到蓝牙页面。",choices:[])
        precondition(multi.launchBundle == nil && multi.preferredBundle == "com.apple.systempreferences")
        precondition(multi.foregroundTarget(lastUsed:nil) == "com.apple.systempreferences")
        precondition(multi.foregroundTarget(lastUsed:"another.app") == "another.app")
        precondition(!multi.needsDisplay && !ScreenCommand("打开系统设置，再找到蓝牙页面。",choices:[]).needsDisplay)
        precondition(ScreenCommand("看看整个屏幕，有几个窗口？",choices:[]).needsDisplay)
        precondition(ScreenCommand("点击右上角的放大镜",choices:[]).needsDisplay)
        let stayBehind = ScreenCommand("请在后台打开备忘录",choices:[])
        precondition(stayBehind.preferredBundle == "com.apple.Notes" && stayBehind.foregroundTarget(lastUsed:"com.apple.Notes") == nil)
        let bluetooth = ScreenCommand("打开系统设置看到蓝牙页面。",choices:[])
        precondition(bluetooth.preferredBundle == "com.apple.systempreferences" && !bluetooth.keepBackground)
        let systemID = "com.apple.systempreferences"
        for line in ["打开测试 ，打开系统设置 ，找到蓝牙页面。","打开打开系统设置找到蓝牙页面",
                     "測試，打開系統設定，找到藍牙頁面。","请帮我打开系统设置，进入 Bluetooth 页面"] {
            let command = ScreenCommand(line,choices:[])
            precondition(command.words == line && command.preferredBundle == systemID && command.launchBundle == nil)
            precondition(SkySettingsPane.request(command.skyWords,bundle:systemID) == .bluetooth)
            precondition(screen.userMessage(command.words) == line)
        }
        for line in ["不要打开系统设置，找到蓝牙页面","打开系统设置，关闭蓝牙","打开系统设置，找到蓝牙设备",
                     "打开备忘录，打开系统设置，找到蓝牙页面","打开系统设置，找到蓝牙页面并关闭"] {
            let command = ScreenCommand(line,choices:[])
            precondition(command.skyWords == line && SkySettingsPane.request(command.skyWords,bundle:systemID) == nil)
        }
        precondition(SkySettingsPane.request(bluetooth.words,bundle:"another.app") == nil)
        let namedTest = Destination(name:"测试",kind:.application,path:"/Applications/Test.app")
        let twoApps = "打开测试，打开系统设置"
        precondition(ScreenCommand(twoApps,choices:[namedTest]).skyWords == twoApps)
        precondition(SkySettingsPane.request("打开系统设置，找到 Wi-Fi 页面",bundle:systemID) == .wifi)
        precondition(SkySettingsPane.request("打开系统设置，进入一般",bundle:systemID) == .general)
        precondition(SkySettingsPane.bluetooth.matches("藍牙") && !SkySettingsPane.bluetooth.matches("小米蓝牙语音遥控器"))
        print("PASS: speech restart, untouched original, multilingual Settings navigation, exclusions for device names, toggles and other apps")
        func local(_ line:String,_ origin:String? = "demo.app") -> LocalNavigation.Action? {
            LocalNavigation.plan(ScreenCommand(line,choices:[]),origin:origin)?.action
        }
        precondition(local("打开系统设置 ，打开蓝牙页面。",nil) == .settings(.bluetooth))
        precondition(local("打开测试 ，打开系统设置 ，找到蓝牙页面。") == .settings(.bluetooth))
        precondition(local("请你帮我打开系统设置，然后找到蓝牙页面。") == .settings(.bluetooth))
        precondition(local("打开蓝牙设置") == .settings(.bluetooth))
        precondition(local("打开系统设置。",nil) == .application)
        precondition(local("打开下载文件夹") == .folder(.downloadsDirectory))
        precondition(local("打开系统设置，找到 Wi-Fi 页面") == .settings(.wifi))
        precondition(local("打開系統設定，進入一般") == .settings(.general))
        precondition(local("請點擊搜尋按鈕") == .button("搜索"))
        precondition(local("点一下搜索") == .button("搜索"))
        precondition(local("点击搜索",nil) == nil && local("点击搜索","com.apple.Terminal") == nil)
        for line in ["点击右上角的搜索按钮","帮我看看哪个设备连上了","打开系统设置，看看已连接的蓝牙设备",
                     "打开系统设置，再点搜索","不要打开系统设置","打开蓝牙","关闭蓝牙","删除文件",
                     "点击发送","点击搜索，然后删除","点第二个搜索","打开系统设置，找到蓝牙页面并关闭蓝牙"] {
            precondition(local(line) == nil,line)
        }
        precondition(!WindowCommand.safeComputerTarget("帮助",spoken:"点击帮助然后点击发送",multipleSteps:true))
        var auto = try JSONDecoder().decode(RemoteSetup.self,from:Data(#"{"selected":{"name":"a","transport":"b","vendor":0,"product":0,"identifier":"x"},"profiles":{},"dictionary":"","computerChoice":"skydive"}"#.utf8))
        precondition(auto.prefersLocal)
        auto.localFirst = false
        auto = try JSONDecoder().decode(RemoteSetup.self,from:JSONEncoder().encode(auto))
        precondition(!auto.prefersLocal && auto.computerMode == .skydive)
        auto.localFirst = true
        auto.computerMode = .codex
        precondition(!auto.prefersLocal)
        let arming = LiveSession()
        arming.prepareComputer(.skydive,localFirst:true)
        precondition(arming.prepared == nil)
        print("PASS: local navigation, app and pane targets, complex fallback, no eager Codex, permissions and profile migration")
        func scope(_ tool:String, app:String = "demo.app", risk:String = "low", persist:[String] = ["session","always"]) -> CodexComputer.Access? {
            var params = request
            params["_meta"] = ["codex_approval_kind":"mcp_tool_call","connector_id":"computer-use","persist":persist,
                               "riskLevel":risk,"tool_name":tool,"tool_params":["app":app]] as CodexComputer.Object
            return CodexComputer.access(params,thread:"t",turn:"v",bundle:"demo",screen:true)
        }
        precondition(scope("click") == .navigation("demo.app") && scope("scroll") == .navigation("demo.app"))
        precondition(scope("get_app_state") == .navigation("demo.app"))
        precondition(scope("get_app_state",persist:["session"]) == .application("demo.app"))
        precondition(scope("type") == .application("demo.app") && scope("click",risk:"high") == nil)
        precondition(scope("paste") == .application("demo.app") && scope("click",app:"Notes") == .application("Notes"))
        let app = NavigationConsent.App(bundle:"demo.app",path:"/Applications/Demo.app")
        let now = ContinuousClock.now
        var consent = NavigationConsent()
        consent.offered = app
        consent.begin("enter",now:now)
        precondition(!consent.release("different",now:now.advanced(by:.seconds(1))))
        precondition(consent.release("enter",now:now.advanced(by:.milliseconds(950))))
        precondition(!consent.permits(app,now:now.advanced(by:.seconds(2))))
        consent.begin("enter",now:now)
        precondition(consent.release("enter",now:now.advanced(by:.seconds(1))))
        consent.endPrompt()
        precondition(consent.permits(app,now:now.advanced(by:.seconds(600))))
        precondition(!consent.permits(app,now:now.advanced(by:.seconds(601))))
        precondition(!consent.permits(.init(bundle:"other",path:app.path)) && !consent.permits(.init(bundle:app.bundle,path:"/copy")))
        let testRemote = Controller(saved:false)
        testRemote.simpleStart(); testRemote.changeMode(1); testRemote.remote.exclusive = true
        testRemote.live.codexActive = true; testRemote.live.codexWaiting = true
        testRemote.live.navigationConsent.offered = app
        testRemote.physical(.center,slot:ButtonCode.center.slot,name:"中键",down:true)
        precondition(testRemote.live.codexWaiting && !testRemote.live.codexAllowed)
        testRemote.physical(.center,slot:ButtonCode.center.slot,name:"中键",down:false)
        precondition(testRemote.live.codexAllowed && !testRemote.live.codexWaiting && !testRemote.live.navigationConsent.permits(app))
        testRemote.live.navigationConsent = consent; testRemote.live.stop()
        precondition(!testRemote.live.navigationConsent.permits(app))
        print("PASS: no Bluetooth screenshot, full compound instruction, foreground target, press/release, temporary navigation scope and expiry")
        var asks = [CodexComputer.Access]()
        let fresh = CodexComputer(screen:true,permission:{ access in asks.append(access);return true })
        for access:CodexComputer.Access in [.navigation("a"),.application("a"),.navigation("a"),.application("b")] {
            let allowed = try await fresh.handle(access,click:false)
            precondition(allowed)
        }
        precondition(asks == [.navigation("a"),.application("b")])
        asks.removeAll()
        let remembered = CodexComputer(screen:true,permission:{ access in asks.append(access);return true })
        remembered.reuseNavigation = { $0 == "a" }
        for access:CodexComputer.Access in [.navigation("a"),.navigation("a"),.application("a"),.navigation("b"),.screenshot] {
            let allowed = try await remembered.handle(access,click:false)
            precondition(allowed)
        }
        precondition(asks == [.application("a"),.navigation("b"),.screenshot])
        print("PASS: one prompt per app per task, remembered navigation cannot authorize typing, screenshots or other apps")
        let settingsID = "com.apple.systempreferences"
        guard let settings = NavigationConsent.App.installed(settingsID) else { throw Notice("未找到系统设置") }
        var permissions = RemoteSetup()
        precondition(permissions.allowedApps.isEmpty && permissions.navigationPolicy == .always)
        precondition(!permissions.allowsNavigation(settingsID,mode:.local))
        for mode in [ComputerMode.display,.codex,.skydive] {
            permissions.computerMode = mode
            permissions = try JSONDecoder().decode(RemoteSetup.self,from:JSONEncoder().encode(permissions))
            precondition(permissions.allowsNavigation(settingsID,mode:mode))
            precondition(permissions.allowsNavigation("com.apple.finder",mode:mode))
            precondition(!permissions.allowsNavigation("com.apple.Terminal",mode:mode))
            precondition(!permissions.allowsNavigation("invalid",mode:mode))
        }
        let older = try JSONDecoder().decode(RemoteSetup.self,from:Data(#"{"selected":{"name":"a","transport":"b","vendor":0,"product":0,"identifier":"x"},"profiles":{},"dictionary":"","computerChoice":"display"}"#.utf8))
        precondition(older.navigationPolicy == .always && older.allowsNavigation(settingsID,mode:.display))
        var malformed = try JSONSerialization.jsonObject(with:JSONEncoder().encode(older)) as! [String:Any]
        malformed["navigationChoice"] = "unsupported"
        let failClosed = try JSONDecoder().decode(RemoteSetup.self,from:JSONSerialization.data(withJSONObject:malformed))
        precondition(failClosed.navigationPolicy == .ask && !failClosed.allowsNavigation(settingsID,mode:.display))
        let global = CodexComputer(screen:true,permission:{ asks.append($0); return false })
        global.reuseNavigation = { older.allowsNavigation($0,mode:.display) }
        asks.removeAll()
        for id in [settingsID,"com.apple.finder",settingsID] {
            let ok = try await global.handle(.navigation(id),click:true)
            precondition(ok && asks.isEmpty)
        }
        for access in [CodexComputer.Access.application(settingsID),.screenshot,.nativePrompt("one-off"),.navigation("com.apple.Terminal")] {
            let ok = try await global.handle(access,click:false)
            precondition(!ok && asks.last == access)
        }
        print("PASS: global default for both engines and old profiles, cross-app navigation, one-off prompts preserved")
        permissions.computerMode = .display
        permissions.navigationPolicy = .custom
        permissions.setNavigation(settings,enabled:true)
        permissions = try JSONDecoder().decode(RemoteSetup.self,from:JSONEncoder().encode(permissions))
        precondition(permissions.allowsNavigation(settingsID,mode:.display))
        precondition(!permissions.allowsNavigation("com.apple.finder",mode:.display))
        precondition(NavigationConsent.App.installed("com.apple.Terminal") == nil)
        precondition(!permissions.allowsNavigation(settingsID,mode:.skydive))
        permissions.computerMode = .skydive
        precondition(permissions.allowsNavigation(settingsID,mode:.skydive))
        permissions.navigationPolicy = .ask
        permissions = try JSONDecoder().decode(RemoteSetup.self,from:JSONEncoder().encode(permissions))
        precondition(!permissions.allowsNavigation(settingsID,mode:.skydive))
        permissions.computerMode = .display
        precondition(!permissions.allowsNavigation(settingsID,mode:.display))
        permissions.navigationPolicy = .custom
        precondition(permissions.allowsNavigation(settingsID,mode:.display))
        permissions.computerMode = .skydive
        permissions.setNavigation(settings,enabled:false)
        precondition(!permissions.allowsNavigation(settingsID,mode:.skydive))
        permissions.computerMode = .display
        precondition(!permissions.allowsNavigation(settingsID,mode:.display))
        permissions.setNavigation(.init(bundle:settingsID,path:"/copy.app"),enabled:true)
        precondition(!permissions.allowsNavigation(settingsID,mode:.display))
        permissions.setNavigation(settings,enabled:true)
        permissions.setNavigation(settings,enabled:false)
        let revoked = try JSONDecoder().decode(RemoteSetup.self,from:JSONEncoder().encode(permissions))
        precondition(revoked.allowedApps.isEmpty)
        asks.removeAll()
        let single = CodexComputer(bundle:settingsID,permission:{ asks.append($0); return true })
        single.reuseNavigation = { $0 == settingsID }
        let automatic = try await single.handle(.window,click:false,rememberableWindow:true)
        precondition(automatic && asks.isEmpty)
        let oneTime = try await single.handle(.window,click:true)
        precondition(oneTime && asks == [.window])
        do { _ = try await single.handle(.window,click:true,rememberableWindow:true); preconditionFailure() }
        catch is Notice {}
        let pending = LiveSession()
        pending.codexActive = true
        let firstPrompt = pending.beginApproval()
        pending.answerApproval(firstPrompt,allow:false)
        precondition(!pending.codexAllowed && !pending.codexWaiting)
        let secondPrompt = pending.beginApproval()
        pending.answerApproval(firstPrompt,allow:true)
        precondition(!pending.codexAllowed && pending.codexWaiting)
        pending.answerApproval(secondPrompt,allow:true)
        precondition(pending.codexAllowed && !pending.codexWaiting)
        let lastPrompt = pending.beginApproval()
        pending.stop()
        pending.answerApproval(lastPrompt,allow:true)
        precondition(!pending.codexAllowed)
        print("PASS: shared custom list, revocation, ask mode, path validation, and isolation of stale prompts")
        var skyParams = request
        skyParams["serverName"] = CodexComputer.skyServer
        skyParams["_meta"] = ["codex_approval_kind":"mcp_tool_call","tool_name":"click"]
        precondition(CodexComputer.skyRequest(skyParams,thread:"t",turn:"v"))
        precondition(!CodexComputer.skyRequest(skyParams,thread:"t",turn:"stale"))
        skyParams["_meta"] = ["codex_approval_kind":"mcp_tool_call","tool_name":"type"]
        precondition(!CodexComputer.skyRequest(skyParams,thread:"t",turn:"v"))
        precondition(CodexComputer(screen:true,sky:true).instructions.contains("OpenSkydive"))
        let binding = SkyWindow(bundle:"test.app",pid:57,launch:Date(timeIntervalSince1970:67890),
                                frame:CGRect(x:25,y:75,width:600,height:450),identifier:"original",title:nil)
        let restored = try JSONDecoder().decode(SkyWindow.self,from:JSONEncoder().encode(binding))
        precondition(restored == binding && restored.resolve(in:[]) == nil)
        precondition((try? JSONDecoder().decode(SkyWindow.self,from:Data("test.app".utf8))) == nil)
        precondition(CodexComputer(screen:true,sky:true).instructions.contains("pinned target window"))
        let switching = Controller(saved:false)
        switching.simpleStart(); switching.changeMode(1)
        switching.setup.computerMode = .skydive
        switching.live.origin = -1; switching.live.codexActive = true
        switching.busy = true; switching.updateForeground()
        precondition(!switching.live.switched && switching.live.codexActive && switching.busy)
        switching.setup.computerMode = .codex
        switching.updateForeground()
        precondition(!switching.live.codexActive && !switching.busy)
        print("PASS: OpenSkydive background continuity, explicit stay-behind, closed targets, and native window isolation")
        precondition(!ComputerMode.local.flexible && !ComputerMode.codex.flexible && ComputerMode.display.flexible && ComputerMode.skydive.flexible)
        let session = LiveSession()
        session.prepareComputer(.local,localFirst:false)
        precondition(session.prepared == nil)
        session.codexActive = true; session.codexWaiting = true; session.codexAllowed = true
        session.stop()
        precondition(!session.codexActive && !session.codexWaiting && !session.codexAllowed)
        print("PASS: opt-in native Computer Use, saved scopes, app and turn approval checks, sensitive targets, cancellation")
        precondition(WindowCommand.parse("请帮我点击当前窗口右上角的导出按钮。") == .press("导出"))
        precondition(WindowCommand.parse("點擊這個窗口的搜尋按鈕") == .press("搜寻"))
        precondition(WindowCommand.parse("打开访达的下载文件夹") == .open("下载文件夹"))
        precondition(WindowCommand.parse("打开这个窗口的设置") == .press("设置"))
        precondition(WindowCommand.parse("帮我整理客户资料") == .unknown)
        precondition(WindowCommand.parse("显示按钮") == .list)
        precondition(WindowCommand.parse("向下滚动") == .page(1))
        precondition(WindowCommand.immediate("搜索") && !WindowCommand.immediate("发送") && !WindowCommand.immediate("删除"))
        precondition(Proofreader.candidate("听写，今天我们需要完整保留全部语音输入，包含模型名称。",editing:true) == nil)
        precondition(SpokenText.format("错别字没有改，也没有论色").contains("润色"))
        precondition(DictationRoute.classify("错别字没有改，也没有论色",editing:true,polish:false) == .type("错别字没有改，也没有论色"))
        let assistant = Proofreader.Context(assistant:true)
        let dictation = Proofreader.Context(assistant:true,previous:"前一句语音输入没有纠错。")
        let art = Proofreader.Context(assistant:true,previous:"我们在练习水彩画和油画。")
        precondition(Proofreader.candidate("新建测试绘画。",editing:true,context:assistant) == "新建测试会话。")
        precondition(Proofreader.candidate("这个绘画的记录里有语音。",editing:true,context:assistant) == "这个会话的记录里有语音。")
        precondition(Proofreader.candidate("它的认识呢 ？",editing:true,context:dictation) == "它的语音识别呢？")
        precondition(Proofreader.candidate("它的认识呢 ？",editing:true,context:assistant) == "它的认识呢？")
        precondition(Proofreader.candidate("需要润色吗 ？",editing:true) == "需要润色吗？")
        precondition(Proofreader.candidate("新建测试绘画。",editing:true,context:art) == "新建测试绘画。")
        precondition(Proofreader.candidate("我要测试绘画功能。",editing:true,context:assistant) == "我要测试绘画功能。")
        precondition(Proofreader.candidate("听写，测试绘画。",editing:true,context:assistant) == nil)
        precondition(Proofreader.candidate("你好",editing:true) == "你好")
        precondition(Proofreader.candidate("口令，点击搜索",editing:true) == nil)
        precondition(Proofreader.candidate("测试绘画",editing:false,context:assistant) == nil)
        precondition(Proofreader.candidate("撤销听写",editing:true) == nil)
        print("PASS: short speech, prior dictation, homophones, art context, commands, literal overrides")
        precondition(FinderPlace.resolve("下载文件夹。") == .downloadsDirectory)
        precondition(FinderPlace.resolve("文件夹/../") == nil)
        precondition(DictationRoute.classify("打开下载文件夹",editing:true) == .type("打开下载文件夹"))
        precondition(DictationRoute.classify("口令，打开下载文件夹",editing:true) == .open("下载文件夹"))
        let c = Controller(saved:false)
        c.simpleStart()
        c.changeMode(1)
        c.onScreen(.power)
        precondition(!c.live.computerArmed && !c.live.computerRecording)
        c.live.computerDeadline = Date().addingTimeInterval(10)
        precondition(c.live.computerArmed)
        c.liveKey(.back)
        precondition(!c.live.computerArmed && c.live.confirm == nil)
        c.live.computerRecording = true
        c.interpret("取消。")
        precondition(!c.live.computerRecording && !c.busy && c.live.confirm == nil)
        print("PASS: local active-window only, no chat fallback, literal bypass, guarded proofreading, cancellation")
        let words = "开头：12 元、C++ 和 👩🏻‍💻。\\n\\n第二段是 小林 的说明，其他页面不要改。"
            .replacingOccurrences(of:"\\n",with:"\n")
        func tail(_ s:String, _ caret:Int? = nil,_ suffix:String = "尾") -> String? {
            LiveFocus.missingSuffix(original:"a🌼尾",offset:3,words:words,current:"a🌼"+s+suffix,
                                    caret:caret ?? (3+s.utf16.count))
        }
        for offset in 0...words.count {
            let start = String(words.prefix(offset))
            let rest = String(words.dropFirst(offset))
            precondition(tail(start) == rest)
            precondition(tail(start.replacingOccurrences(of:"\n",with:"\r\n")) == rest)
            precondition(tail(start.replacingOccurrences(of:" ",with:"\u{a0}")) == rest)
            precondition(tail(start + "错") == nil && tail(start,nil,"变") == nil)
            precondition(tail(start,2) == nil)
        }
        precondition(tail("开头：13 元") == nil)
        precondition(tail(words + words) == nil)
        print("PASS: resume at all",words.count+1,"boundaries, emoji, spaces and line endings, reject mismatching text, caret and suffix")
    }

    @MainActor static func testRemoteSettings() throws {
        let test = Controller(saved:false)
        let other = RemoteDevice(name:"BLE Remote",transport:"Bluetooth",vendor:2,product:7,identifier:"test-device")
        precondition(RemoteDevice.eligible(name:other.name,transport:other.transport,builtIn:false,page:12,usage:1))
        precondition(!RemoteDevice.eligible(name:"Magic Keyboard",transport:"Bluetooth",builtIn:false,page:1,usage:6))
        precondition(!RemoteDevice.eligible(name:"keyboard",transport:"USB",builtIn:true,page:1,usage:6))
        precondition(!RemoteDevice.eligible(name:"BT mouse",transport:"Bluetooth",builtIn:false,page:1,usage:2))
        var hid = GenericButtons()
        precondition(hid.update(page:7,usage:0x51,value:1).first?.0.standard == .down)
        precondition(hid.update(page:7,usage:0x51,value:1).isEmpty)
        precondition(hid.update(page:7,usage:0x51,value:0).first?.1 == false)
        precondition(hid.update(page:12,usage:0xcf,value:1).first?.0.standard == .mic)
        precondition(hid.update(page:12,usage:0xcf,value:0).first?.1 == false)
        precondition(hid.update(page:1,usage:0x39,value:0,maximum:7).first?.0.standard == .up)
        let turn = hid.update(page:1,usage:0x39,value:2,maximum:7)
        precondition(turn.count == 2 && !turn[0].1 && turn[1].0.standard == .right)
        precondition(hid.update(page:1,usage:0x39,value:8,maximum:7).first?.1 == false)
        precondition(hid.update(page:1,usage:0x30,value:1,maximum:255).isEmpty)
        precondition(Set(Shortcut.choices.map(\.0)).count == Shortcut.choices.count)
        let learned = RemoteUsage(page:9,usage:12)
        test.simpleStart()
        test.configure()
        precondition(!test.remote.acceptsNativeVoice())
        test.remote.button(.center,true)
        test.remote.button(.center,false)
        precondition(test.learningSlot == ButtonCode.center.slot && !test.pending && test.received == 0)
        test.setup.current.bindings[ButtonCode.left.slot] = .action(.home)
        test.useDevice(other)
        precondition(!test.nativeMic && test.assignment(.left) == .action(.left))
        test.remote.extraButton(learned,true); test.remote.extraButton(learned,false)
        precondition(test.learningSlot == learned.slot && test.observedExtras[learned.slot] != nil)
        precondition(RemoteDevice.eligible(name:"Air Mouse Remote",transport:"Bluetooth Low Energy",builtIn:false,page:1,usage:2))
        precondition(RemoteDevice.eligible(name:"Remote",transport:"Bluetooth",builtIn:false,page:11,usage:1))
        precondition(!RemoteDevice.eligible(name:"Trackpad",transport:"Bluetooth",builtIn:false,page:12,usage:1))
        precondition(hid.update(page:0xff02,usage:3,value:1).first?.0.slot != nil)
        precondition(hid.update(page:0xff02,usage:4,value:1,maximum:200).isEmpty)
        let original = test.profile
        test.learning = ButtonLearning()
        test.remote.extraButton(learned,true); test.remote.extraButton(learned,false)
        test.remote.extraButton(learned,true); test.remote.extraButton(learned,false)
        precondition(test.learning?.index == 1 && test.learning?.warning.isEmpty == false)
        test.learning?.back()
        precondition(test.learning?.matches.isEmpty == true)
        test.learning?.skip()
        test.remote.extraButton(learned,true); test.remote.extraButton(learned,false)
        precondition(test.learning?.matches.first?.action == .down && test.profile == original)
        test.learning = nil
        precondition(test.profile == original)
        test.learning = ButtonLearning()
        for i in 0..<ButtonLearning.order.count {
            test.remote.extraButton(.init(page:9,usage:20+i),true)
            test.remote.extraButton(.init(page:9,usage:20+i),false)
        }
        precondition(test.learning?.next == nil && test.received == 0 && test.recording.isEmpty)
        test.applyLearning()
        for (i,code) in ButtonLearning.order.enumerated() {
            precondition(test.profile.bindings[RemoteUsage(page:9,usage:20+i).slot] == .action(code))
        }
        test.useDevice(.mi)
        precondition(test.profile.extras.isEmpty)
        test.useDevice(other)
        precondition(test.profile.extras.count == 13 && !test.nativeMic)
        test.setup.current.bindings[learned.slot] = .action(.home)
        test.setup.current.skin = .ivory
        test.setup.current.bindings[ButtonCode.right.slot] = .shortcut(Shortcut(key:3,command:true))
        test.setup.current.bindings[ButtonCode.center.slot] = .disabled
        test.configuring = false
        var actionCount = 0
        test.bringForward = { actionCount += 1 }
        test.remote.extraButton(learned,true); test.remote.extraButton(learned,false)
        precondition(actionCount == 0)
        precondition(test.testedSlots == [learned.slot:1] && test.latestSlot == learned.slot)
        precondition(test.lastButton == .home)
        test.resetTest()
        precondition(test.testedSlots.isEmpty && test.latestSlot.isEmpty)
        test.changeMode(1)
        test.remote.extraButton(learned,true); test.remote.extraButton(learned,true); test.remote.extraButton(learned,false)
        precondition(actionCount == 1)
        test.remote.button(.center,true); test.remote.button(.center,false)
        precondition(!test.pending && test.live.confirm == nil)
        var config = try JSONDecoder().decode(RemoteSetup.self,from:JSONEncoder().encode(test.setup))
        precondition(config.current.skin == .ivory && config.current.assignment(.right).title == "⌘F")
        config.selected = .mi
        precondition(config.current.nativeVoice && config.current.assignment(.left) == .action(.home))
        config.current.systemMic = true
        precondition(!config.current.nativeVoice)
        config.current.systemMic = false; config.current.bindings[ButtonCode.mic.slot] = .disabled
        precondition(!config.current.nativeVoice)
        print("PASS: Bluetooth filters, d-pad, keyboard, media and extra keys, remap isolation, profiles, shortcuts and voice routing")
    }
    @MainActor static func checkExample() throws {
        let dictated = "1234567890abcd smart。"
        let received = "1234567890abcd s"
        let missing = LiveFocus.missingSuffix(original:"",offset:0,words:dictated,current:received,caret:16)
        precondition(LiveFocus.preferPaste(dictated) && LiveFocus.inputChunks(dictated) == [received,"mart。"])
        precondition(missing == "mart。" && received + (missing ?? "") == dictated)
        precondition(LiveFocus.missingSuffix(original:"",offset:0,words:dictated,current:dictated,caret:21) == "")
        precondition(LiveFocus.missingSuffix(original:"",offset:0,words:dictated,current:received,caret:15) == nil)
        precondition(LiveFocus.missingSuffix(original:"",offset:0,words:dictated,current:received+"x",caret:17) == nil)
        let full = "1234567890abcdef1234567890大写英文小写字母"
        let prefix = "1234567890abcdef"
        precondition(full.utf16.count == 34 && prefix.utf16.count == 16)
        precondition(LiveFocus.preferPaste(full) && !LiveFocus.preferPaste(prefix) && LiveFocus.preferPaste(prefix + "一"))
        precondition(LiveFocus.preferPaste("一\n二") && LiveFocus.preferPaste(String(repeating:"🌼",count:9)))
        let tail = LiveFocus.missingSuffix(original:"前后",offset:1,words:full,current:"前"+prefix+"后",caret:17)
        precondition(tail == "1234567890大写英文小写字母")
        precondition(LiveFocus.missingSuffix(original:"前后",offset:1,words:full,current:"前"+prefix+"后改",caret:17) == nil)
        let lexicon = PersonalWords("扣得=短\n扣得克斯=Codex\nCodex=别的词\n不规范\n=空")
        precondition(lexicon.entries.count == 3 && lexicon.apply("打开扣得克斯。") == "打开Codex。")
        let dict = Proofreader.Context(assistant:true,lexicon:lexicon)
        precondition(Proofreader.candidate("听写，扣得克斯",editing:true,context:dict) == nil)
        precondition(dict.prepare("语音段字，纠错有错用。") == "语音断字，纠错有作用。")
        precondition(dict.prepare("是的, 还要再试吗?") == "是的，还要再试吗？")
        precondition(dict.prepare("用语音讲段子，纠错时有些词会错用。") == "用语音讲段子，纠错时有些词会错用。")
        print("PASS: 16/21 and 16/34 cuts, exact tail only, emoji, personal vocabulary and homophones")
    }
    @MainActor static func main() async throws {
        if CommandLine.arguments.contains("--writing") {
            try checkExample()
            try testSpeechEditing()
            return
        }
        let ab = Controller(saved:false)
        ab.changeMode(3)
        precondition(ab.comparisonActive && ab.testOnly && !ab.liveMode)
        ab.interpret("发送")
        ab.remote.button(.center,true);ab.remote.button(.center,false)
        precondition(!ab.pending && ab.live.confirm == nil && ab.live.capture == nil && ab.draft.isEmpty)
        precondition(SpeechComparison.distance("你好，Mac！","你好 mac") == 0)
        precondition(SpeechComparison.distance("字全错了","字权错了") == 1)
        precondition(SpeechComparison.distance("今天测试中文","今天中文") == 2)
        precondition(SpeechComparison.distance("","没有原文") == nil)
        let corrections = Proofreader.Context(assistant:true)
        precondition(corrections.prepare("这个字权错的。") == "这个字全错的。")
        precondition(corrections.prepare("时别很久，语音有点慢。") == "识别很久，语音有点慢。")
        precondition(corrections.prepare("不能随时别离。") == "不能随时别离。")
        var legacy = RemoteSetup()
        legacy.dictionary = "扣得克斯=Codex"
        var fields = try JSONSerialization.jsonObject(with:JSONEncoder().encode(legacy)) as! [String:Any]
        fields["chosenEngine"] = "Whisper Small"
        let migrated = try JSONDecoder().decode(RemoteSetup.self,from:JSONSerialization.data(withJSONObject:fields))
        precondition(migrated.recognizer == .sense && migrated.dictionary == legacy.dictionary)
        ab.comparison[.sense] = SpeechReading(engine:.sense,text:"完成",elapsed:0.5)
        ab.adopt(.sense)
        let restored = try JSONDecoder().decode(RemoteSetup.self,from:JSONEncoder().encode(ab.setup))
        precondition(ab.liveMode && restored.recognizer == .sense)
        print("PASS: no send in comparison, reference scoring, literal Chinese, preference migration, switching")
        try testRemoteSettings()
        try await testKeyLayers()
        try checkExample()
        let controller = Controller(saved:false)
        controller.basic = false
        precondition(controller.destinations.isEmpty && !controller.hasTarget)
        controller.step(1); controller.confirm(); controller.removeSelected()
        precondition(!controller.pending && !controller.hasTarget)
        let first = Destination(name:"小林",kind:.application,path:"/System/Applications/TextEdit.app")
        controller.add(first)
        controller.add(.init(name:"小林",kind:.application,path:"/System/Applications/Notes.app"))
        precondition(controller.target.name == "小林 2")
        var renamed = controller.target
        renamed.name = "笔记"
        controller.changeTarget(editing:true)
        precondition(controller.editingID == renamed.id)
        controller.add(renamed)
        precondition(controller.destinations.count == 2 && controller.target.name == "笔记")
        controller.add(.init(name:"交互程序",kind:.cli,path:"/usr/bin/true",directory:"/tmp",args:["--test"]))
        let entries = controller.destinations
        precondition(controller.basicTargets == [0,1])
        var json = try JSONSerialization.jsonObject(with:JSONEncoder().encode(entries)) as! [[String:Any]]
        json.insert(["kind":"removed"],at:0)
        let stored = try JSONSerialization.data(withJSONObject:json)
        precondition(Catalog.savedTargets(stored) == entries)
        let empty = Controller(saved:false)
        empty.basic = false
        empty.add(first); empty.draft = "清理样例"; empty.removeSelected()
        precondition(empty.destinations.isEmpty && empty.draft.isEmpty && !empty.hasTarget)
        empty.simpleStart(); empty.changeMode(1)
        precondition(empty.liveMode)
        controller.select(0)
        controller.draft = "保留给 小林"
        controller.interpret("切换到笔记。")
        precondition(controller.target.name == "笔记" && controller.draft == "")
        controller.interpret("这段不要发送。")
        controller.press(.center)
        precondition(controller.testOnly && !controller.pending && controller.draft == "这段不要发送。")
        controller.interpret("切换到一号")
        precondition(controller.draft == "保留给 小林")
        controller.press(.back)
        precondition(controller.draft == "")
        controller.interpret("下一个助手。")
        precondition(controller.selected == 1)
        precondition(Intent.parse("现在发送",choices:entries) == .draft("现在发送"))
        controller.remote.button(.right, true)
        precondition(controller.received == 1 && controller.selected == 2 && controller.feedback.contains("实体"))
        controller.remote.button(.right, false)
        precondition(controller.lastButton == .right)
        try await Task.sleep(for:.milliseconds(930))
        precondition(controller.lastButton == nil && controller.latestCode == .right)
        controller.localPreview(.left,down:true)
        controller.localPreview(.left,down:false)
        precondition(controller.selected == 1 && controller.received == 1 && controller.feedback.contains("前台键盘"))
        controller.onScreen(.right)
        precondition(controller.selected == 2 && controller.feedback.contains("屏幕") && controller.received == 1)
        controller.simpleStart()
        let oldIndex = controller.selected
        controller.resetTest()
        for key in ButtonCode.allCases where key != .alternateMic {
            controller.remote.button(key,true);controller.remote.button(key,false)
        }
        precondition(controller.counts.count == 13 && controller.received == 13 && controller.selected == oldIndex && controller.testOnly)
        controller.onScreen(.left)
        precondition(controller.received == 13 && controller.selected == oldIndex)
        controller.interpret("下一个助手")
        precondition(controller.heard == "下一个助手" && controller.selected == oldIndex)
        controller.resetTest()
        precondition(controller.counts.isEmpty && controller.lastButton == nil)
        print("PASS: 13 synthetic key pairs / neutral testing / screen events excluded")
        testWindows()
        try testSpeechEditing()
        try await testComputerUse()
        precondition(MacAction.parse("打开备忘录。") == .open("备忘录。"))
        precondition(MacAction.parse("听写，打开备忘录。") == .type("打开备忘录。"))
        precondition(MacAction.parse("请告诉我怎么打开备忘录。") == .type("请告诉我怎么打开备忘录。"))
        precondition(MacAction.parse("向下滚动！") == .page(1))
        precondition(MacAction.parse("點擊「完成」。") == .press("完成"))
        precondition(MacAction.parse("切換到 Codex。") == .open("Codex。"))
        precondition(MacAction.parse("让小林整理思路。",targets:["小","小林"]) == .handoff("小林","整理思路。"))
        precondition(MacAction.parse("电脑操作，帮我查看这个表格") == .handoff("","帮我查看这个表格"))
        precondition(MacAction.parse("发送") == .send && MacAction.parse("听写发送") == .type("发送"))
        precondition(MacAction.parse("撤销听写") == .undo && MacAction.parse("换行。") == .type("\n"))
        func route(_ words:String,_ editing:Bool = true) -> MacAction {
            DictationRoute.classify(words,editing:editing)
        }
        for words in ["发送","点击提交","打开首页，把按钮改成蓝色。","让 小林 整理一下思路","下一页",
                      "帮我润色，明天见。","翻成英文，明天见。","整理成指令，先不要改。","就是那个那个我想说一下，啊，12 张图。"] {
            precondition(route(words) == .type(words))
        }
        precondition(route("听写，发送。") == .type("发送。"))
        precondition(route("口令，打开备忘录") == .open("备忘录"))
        precondition(route("打开备忘录",false) == .open("备忘录"))
        precondition(route("撤销听写") == .undo)
        precondition(route("另起一段。") == .type("\n\n"))
        precondition(route("口令，发送") == .send)
        print("PASS: literal voice transcription, repetition, spoken translation requests, command separation")
        precondition(CenterSubmission.decide(initial:"",current:"  \n ") == .empty)
        precondition(CenterSubmission.decide(initial:"",current:"手动输入") == .send)
        precondition(CenterSubmission.decide(initial:"原话",current:"原话") == .send)
        precondition(CenterSubmission.decide(initial:"原话",current:"修改了") == .review)
        precondition(CenterSubmission.decide(initial:"原话",current:"") == .empty)
        print("PASS: center sends verified dictation or manual entry, changed and empty drafts rejected")
        typealias WX = ComposerSubmission
        precondition(WX.preferredKey(appID:"com.openai.codex",configured:.automatic) == .enter)
        precondition(WX.preferredKey(appID:"com.openai.codex",configured:.controlReturn) == .controlReturn)
        precondition(WX.preferredKey(appID:"com.openai.codex",configured:.commandReturn) == .commandReturn)
        precondition(WX.preferredKey(appID:WX.bundle,configured:.automatic) == nil)
        precondition(WX.preferredKey(appID:"com.example.codex",configured:.enter) == nil)
        precondition(WX.observe(original:"草稿",value:"\n",count:1,codexEditor:true) == .empty)
        precondition(WX.observe(original:"草稿",value:"\n",count:1) == .changed)
        precondition(WX.observe(original:"草稿",value:"草稿\n",count:3,codexEditor:true) == .changed)
        print("PASS: Codex defaults to Return, per-app shortcuts and web empty line handling")
        for label in ["傳送","发送信息","傳送訊息","Send message (Ctrl + Return)","chat-send-button","composer-submit-button","Send prompt","发送 (↵)"] {
            precondition(ComposerAction.classify(label) == .send)
        }
        for label in ["Send (later)","发送（定时）","Send files","Send feedback","Submit","Send (Shift+Enter)"] {
            precondition(ComposerAction.classify(label) == .other)
        }
        precondition(SendKey.hints("按 Enter 键发送 / Shift + Enter 换行") == [.enter])
        precondition(SendKey.hints("按 Ctrl+Return 鍵傳送 ｜ Shift + Return 換行") == [.controlReturn])
        for name in ["傳送貼圖(⌥⌘E)","傳送收藏","傳送檔案","傳送語音","发送文件"] {
            precondition(ComposerAction.classify(name) == .other)
        }
        precondition(WX.observe(original:"草稿",value:nil,count:nil) == .unknown)
        precondition(WX.observe(original:"草稿",value:"",count:2) == .unknown)
        precondition(WX.observe(original:"草稿",value:"草稿",count:2) == .unchanged)
        precondition(WX.observe(original:"草稿",value:"草稿\n",count:3) == .changed)
        precondition(WX.observe(original:"草稿",value:"",count:0) == .empty)
        var signals:[WX.Observation] = [.unchanged,.empty,.unknown,.empty,.empty]
        let checked = try await WX.waitForClear { signals.removeFirst() }
        precondition(checked.contains("输入框已清空") && !checked.contains("已发送") && signals.isEmpty)
        do {
            _ = try await WX.waitForClear { .unchanged }
            preconditionFailure("Should refuse a false success")
        } catch let n as Notice { precondition(n.message.contains("草稿还在")) }
        do {
            _ = try await WX.waitForClear { .changed }
            preconditionFailure("Must not use the next draft or another chat as proof")
        } catch let n as Notice { precondition(n.message.contains("无法核实")) }
        print("PASS: WeChat send labels, stable empty composer, unchanged and changed drafts, missing reads")
        for label in ["暂停","暫停生成","停止任务","停止回應","Stop generating","Interrupt turn","Pause"] {
            precondition(!LiveFocus.safeButton(label) && ComposerAction.classify(label) == .interrupt)
        }
        precondition(SendKey.hints("按 Enter 发送，Shift+Enter 换行") == [.enter])
        precondition(SendKey.hints("任务（⌘ Enter 发送）") == [.commandReturn])
        precondition(SendKey.hints("Press Ctrl+Enter to send") == [.controlReturn])
        precondition(SendKey.hints("发送 (⌘ Return)") == [.commandReturn])
        precondition(SendKey.hints("Shift + Enter 换行").isEmpty)
        precondition(SendKey.hints("发送 (Enter)，按⌘ Enter 发送").count == 2)
        precondition(SendKey.menu(virtualKey:36,modifiers:12) == .controlReturn)
        precondition(SendKey.menu(virtualKey:36,modifiers:1) == nil)
        let active = ["停止本轮 (⌘. / Esc)","立即插话","加入待发队列"].map(ComposerAction.classify)
        precondition(ComposerAction.choose(active) == 1)
        precondition(ComposerAction.classify("发送 (Enter)") == .send)
        precondition(ComposerAction.classify("发送 (⌘ Enter)") == .send)
        precondition(ComposerAction.choose([.interrupt,.send]) == nil)
        precondition(ComposerAction.choose([.interrupt,.followUp]) == 1)
        precondition(ComposerAction.choose([.send]) == 0 && ComposerAction.choose([.send,.send]) == nil)
        precondition(ComposerAction.choose([.other]) == nil)
        let mid = try LiveFocus.inserted("中文",at:3,in:"A🌼B")
        let long = String(repeating:"中文和英文 Team 🌼👩🏻‍💻",count:20)
        let pieces = LiveFocus.inputChunks(long)!
        precondition(pieces.joined() == long && pieces.allSatisfy { !$0.isEmpty && $0.utf16.count <= 16 })
        precondition(LiveFocus.inputChunks("不要按回车\n") == nil)
        precondition(mid == "A🌼中文B")
        precondition((try? LiveFocus.inserted("x",at:2,in:"A🌼B")) == nil)
        precondition(LiveFocus.allowed("AXTextArea",subrole:"",details:"",appID:"com.apple.TextEdit"))
        precondition(!LiveFocus.allowed("AXTextField",subrole:"AXSecureTextField",details:"",appID:""))
        precondition(!LiveFocus.allowed("AXTextArea",subrole:"",details:"",appID:"com.apple.Terminal"))
        precondition(!LiveFocus.safeButton("允许访问") && LiveFocus.safeButton("新建"))
        let memo = try AppNames.resolve("备忘录。",choices:entries)
        let chosen = try AppNames.resolve("小林",choices:entries)
        precondition(memo.appID == "com.apple.Notes" && chosen.id == first.id)
        precondition((try? AppNames.resolve("不存在的应用://123",choices:entries)) == nil)
        let voiceController = Controller(saved:false)
        voiceController.add(first)
        voiceController.simpleStart()
        voiceController.interpret("打开备忘录")
        precondition(voiceController.basicMode == 0 && voiceController.heard == "打开备忘录")
        voiceController.changeMode(1)
        precondition(voiceController.liveMode)
        voiceController.interpret("让 小林 整理测试内容。")
        precondition(voiceController.basicMode == 2 && voiceController.target.id == first.id)
        precondition(voiceController.draft == "整理测试内容。" && !voiceController.pending && !voiceController.busy)
        print("PASS: live voice routing / app aliases / literal mode / caret offsets / secure fields / handoff draft")
        var picker = PickerPosition(count:9)
        picker.move(-1)
        precondition(picker.index == 8 && picker.rows == 4..<9)
        picker.move(1)
        precondition(picker.index == 0 && picker.rows == 0..<5)
        picker.move(4)
        precondition(picker.index == 4 && picker.rows == 2..<7)
        precondition(LiveFocus.moveKey(.up)?.0 == 126 && LiveFocus.moveKey(.down)?.0 == 125)
        let answers = ["1 红色","2 黄色","3 蓝色","4 绿色"]
        precondition(AnswerOptions.valid(answers,radio:false))
        precondition(!AnswerOptions.valid(["1 测试","3 其它"],radio:false))
        precondition(!AnswerOptions.valid(["1 继续","1 继续"],radio:true))
        precondition(AnswerOptions.valid(["保留","重试"],radio:true))
        precondition(AnswerOptions.firstIndex(.up,count:4,selected:nil) == 3)
        precondition(AnswerOptions.firstIndex(.down,count:4,selected:nil) == 0)
        precondition(AnswerOptions.firstIndex(.up,count:4,selected:0) == 3)
        precondition(AnswerOptions.firstIndex(.down,count:4,selected:3) == 0)
        print("PASS: numbered answers, radio groups, missing choices, up/down wrap")
        precondition(LiveFocus.moveKey(.plus)?.0 == 48 && LiveFocus.moveKey(.minus)?.1 == .maskShift)
        precondition(LiveFocus.moveKey(.center) == nil && LiveFocus.moveKey(.back) == nil)
        precondition(LiveFocus.navigable("AXRadioButton") && !LiveFocus.navigable("AXTextArea") && !LiveFocus.navigable("AXTextField"))
        print("PASS: remote options wrap / paging")
        precondition(RemotePointer.delta(.up,held:0).y == -4 && RemotePointer.delta(.down,held:0).y == 4)
        precondition(RemotePointer.delta(.left,held:1.5).x == -22 && RemotePointer.delta(.right,held:0.5).x == 8)
        precondition(RemotePointer.delta(.center,held:0.5) == .zero)
        let pointer = RemotePointer()
        pointer.start()
        precondition(pointer.active && !pointer.moved)
        do { try pointer.click(); preconditionFailure("click before aiming") } catch is Notice {}
        pointer.stop()
        precondition(!pointer.active)
        print("PASS: cursor direction / hold acceleration / click before movement rejected")
        var report = Receiver()
        precondition(report.update(id:1,data:[1,0,0,0x50,0,0,0]).first?.0 == .left)
        precondition(report.update(id:1,data:[0,0,0x50,0,0,0]).isEmpty)
        precondition(report.update(id:1,data:[0,0,0,0,0,0]).first?.1 == false)
        precondition(report.update(id:1,data:[1,0,0,0x3e,0,0,0,0,0]).first?.0 == .mic)
        precondition(report.update(id:1,data:[0x28,0,0x3e,0]).isEmpty)
        precondition(report.update(id:4,data:[0x28,0]).isEmpty)
        // Reproduce a 5 ms HID pulse followed by an ATVV start at 48 ms.
        var voice = VoiceSession()
        voice.start(at:10); voice.down(at:10)
        precondition(!voice.up(at:10.005) && voice.hidLength == 5 && voice.opening)
        voice.stream(4,at:10.048)
        for i in 0..<195 {
            let t = 10.063 + 0.015 * Double(i)
            precondition(!voice.expired(at:t))
            voice.packet(120,at:t)
        }
        precondition(voice.sessionID == 4 && voice.byteCount == 23400 && !voice.expired(at:14.3))
        precondition(voice.stopReason(at:18) == .gap)
        voice.end()
        voice.packet(120,at:14.4)
        precondition(!voice.running && voice.packets == 195)
        voice.start(at:18); voice.down(at:18)
        precondition(voice.up(at:20.4) && voice.expired(at:21) && voice.packets == 0)
        voice.end()
        // A stream can arrive before HID. The later key must not reopen it.
        voice.start(at:25); voice.stream(6,at:25); voice.down(at:25.004)
        precondition(voice.sessionID == 6 && voice.request(at:25.005) == nil && !voice.requested)
        voice.packet(120,at:25.019)
        precondition(voice.up(at:29.173) && voice.hidLength == 4169 && voice.packets == 1)
        voice.end()
        voice.start(at:30); voice.down(at:30)
        precondition(!voice.requested && voice.request(at:30.002) == [12,0])
        precondition(voice.request(at:30.004) == nil)
        voice.end()
        print("PASS: stream before key / 4169 ms button / no duplicate open")
        var held = VoiceSession()
        held.start(at:0); held.down(at:0); held.stream(1,at:0.05)
        for second in 1...72 {
            held.packet(120,at:Double(second))
            precondition(!held.expired(at:Double(second)))
        }
        precondition(!held.expired(at:76.9))
        held.packet(120,at:76.95)
        precondition(held.remoteEnd(at:77) == nil && held.stopReason(at:77.25) == nil)
        held.stream(2,at:77.3); held.packet(120,at:77.35)
        precondition(held.segments == 2 && held.sessionID == 2 && !held.expired(at:78.4))
        precondition(held.remoteEnd(at:78.5) == nil && held.stopReason(at:79.4) == .remoteEarly)
        precondition(held.up(at:79.5) && held.stopReason(at:79.5) == .released)
        held.start(at:0); held.down(at:0); held.stream(1,at:0.02); held.packet(120,at:30)
        precondition(held.remoteEnd(at:30.01) == nil && held.resumeIfHeld(at:30.1) == nil)
        precondition(held.resumeIfHeld(at:30.5) == [12,0] && held.resumeIfHeld(at:30.9) == nil)
        precondition(held.stopReason(at:31) == nil && held.stopReason(at:32) == .remoteEarly)
        held.stream(2,at:31); held.packet(120,at:31.01)
        precondition(held.segments == 2 && held.stopReason(at:31.5) == nil)
        precondition(held.remoteEnd(at:32) == nil && held.resumeIfHeld(at:32.6) == nil)
        held.start(at:0); held.down(at:0); held.stream(1,at:0.02); held.packet(120,at:30)
        precondition(held.remoteEnd(at:30.1) == nil && held.resumeIfHeld(at:30.6) == [12,0])
        held.stream(2,at:31); held.packet(120,at:60)
        precondition(held.remoteEnd(at:60.1) == nil && held.resumeIfHeld(at:60.6) == [12,0])
        precondition(held.resumes == 2 && held.resumeIfHeld(at:60.8) == nil)
        held.start(at:0); held.down(at:0); held.stream(1,at:0.02); held.packet(120,at:6)
        precondition(held.remoteEnd(at:6) == nil && held.up(at:6.1) && held.resumeIfHeld(at:6.6) == nil)
        print("PASS: bounded per-segment resume, release prevention and no repeated reopening")
        held.start(at:0); held.stream(3,at:0); held.packet(120,at:299.96)
        precondition(held.stopReason(at:300) == .limit)
        precondition(held.remoteEnd(at:300.1) == .remote)
        print("PASS: 72s held / 4.9s gap / continued segments / early remote end / release / 5min limit")
        controller.systemReady = true
        precondition(controller.begin("遥控器"))
        controller.remote.voiceEnd(true)
        precondition(!controller.busy && controller.recording.isEmpty && controller.status.contains("没有传回音频"))
        print("PASS: 5 ms pulse / delayed ATVV / stop / sustained press / empty audio / timeout")
        precondition(AudioDecoder.frameLength([11,1,0,2,3,0,120]) == 120)
        precondition(AudioDecoder.frameLength([11,1,0,1,3,0,120]) == nil)
        var decoder = AudioDecoder(frame:2)
        precondition(decoder.push(Data([0x17])).isEmpty)
        precondition(decoder.push(Data([0x80])) == [1,12,10,11])
        decoder.sync([10,0,0,0,127,255,88])
        precondition(decoder.push(Data([0x77,0x77])) == Array(repeating:32767,count:4))
        print("PASS: routing / isolation / dry run / HID / ATVV + IMA / custom destinations")
        let text = "C++ 1+2 & send=0 #中文%？"
        guard Catalog.which("tmux") != nil else { print("SKIP: tmux not installed"); return }
        let cli = Shells()
        let a = Destination(name:"A",kind:.cli,path:"/bin/cat", directory:FileManager.default.currentDirectoryPath)
        let b = Destination(name:"B",kind:.cli,path:"/bin/cat", directory:a.directory)
        do {
            try await cli.start(a); try await cli.start(b)
            let pane = try await cli.fill(a.id,text:text)
            try await Task.sleep(for:.milliseconds(200))
            let before = try await cli.screen(a.id)
            let other = try await cli.screen(b.id)
            guard before.contains(text), !other.contains(text) else { throw Notice("CLI isolation failed") }
            do { try await cli.confirm(b.id,pane:pane,text:text); throw Notice("Wrong pane") }
            catch let n as Notice where n.message != "Wrong pane" {}
            try await cli.confirm(a.id,pane:pane,text:text)
            try await Task.sleep(for:.milliseconds(200))
            let after = try await cli.screen(a.id)
            guard after.components(separatedBy:text).count == 3 else { throw Notice("cat echo missing: "+after) }
            print("PASS: two isolated tmux processes / Chinese text / Enter / wrong pane rejected")
            await cli.close(b.id)
            await cli.shutdown()
        } catch {
            await cli.shutdown(); print("FAILED:",error.localizedDescription); exit(1)
        }
    }
}

extension Checks {
    @MainActor static func testKeyLayers() async throws {
        let plus = ButtonCode.plus.slot, center = ButtonCode.center.slot
        var old = RemoteProfile()
        old.bindings[plus] = .shortcut(Shortcut())
        let bytes = try JSONEncoder().encode(old)
        precondition(!String(decoding:bytes,as:UTF8.self).contains("layers"))
        var profile = try JSONDecoder().decode(RemoteProfile.self,from:bytes)
        let app = try JSONDecoder().decode(KeyApp.self,from:Data(#"{"name":"Test","id":"fixture.app","path":"/fixture.app"}"#.utf8))
        profile.keyLayers.apps[app.id] = AppBindings(app:app)
        profile.setBinding(.sound(.louder),slot:plus,trigger:.tap,app:app.id)
        profile.setBinding(.sequence([.open(app),.wait,.focus]),slot:center,trigger:.double,app:app.id)
        profile.setBinding(.action(.home),slot:center,trigger:.hold,app:nil)
        profile.suggestHolds(app:nil)
        profile.setBinding(.disabled,slot:center,trigger:.hold,app:app.id)
        let loaded = try JSONDecoder().decode(RemoteProfile.self,from:JSONEncoder().encode(profile))
        precondition(loaded == profile && loaded.nativeVoice)
        precondition(loaded.mapping(slot:plus,key:.plus,app:"unknown").tap == .shortcut(Shortcut()))
        precondition(loaded.mapping(slot:plus,key:.plus,app:app.id).tap == .sound(.louder))
        precondition(loaded.mapping(slot:center,key:.center,app:app.id).hold == nil)
        precondition(loaded.mapping(slot:center,key:.center,app:nil).hold == .action(.home))
        precondition(loaded.mapping(slot:center,key:.center,app:app.id).double == .sequence([.open(app),.wait,.focus]))
        profile.setBinding(nil,slot:plus,trigger:.tap,app:app.id)
        precondition(profile.mapping(slot:plus,key:.plus,app:app.id).tap == .shortcut(Shortcut()))
        profile.setBinding(.action(.back),slot:ButtonCode.mic.slot,trigger:.hold,app:app.id)
        precondition(profile.mapping(slot:ButtonCode.mic.slot,key:.mic,app:app.id).immediate)
        precondition(KeyStep.valid([.open(app),.wait,.focus]) && !KeyStep.valid([.focus,.open(app)]))
        precondition(!KeyStep.valid([.shortcut(Shortcut(key:36))]) && !KeyStep.valid(Array(repeating:.focus,count:6)))
        print("PASS: old bindings, scoped overrides, inherited actions, microphone and sequence safeguards")
        let router = KeyGestureRouter()
        var events:[KeyTrigger] = []
        let full = KeyMap(tap:.action(.up),double:.action(.down),hold:.action(.home))
        @MainActor func input(_ map:KeyMap,_ context:String = "a") { router.down(plus,map:map,context:context) { trigger,value in
            precondition(value == map[trigger]); events.append(trigger)
        } }
        input(.init(tap:.disabled,double:nil,hold:nil)); precondition(events == [.tap])
        router.up(plus); events.removeAll()
        input(full); input(full); router.up(plus); precondition(events.isEmpty)
        input(full); router.up(plus)
        try await Task.sleep(for:.milliseconds(315)); precondition(events == [.double])
        input(full); try await Task.sleep(for:.milliseconds(540)); router.up(plus)
        precondition(events == [.double,.hold])
        input(full); router.up(plus); try await Task.sleep(for:.milliseconds(315))
        precondition(events == [.double,.hold,.tap])
        input(full); router.up(plus); input(full,"b"); router.up(plus); router.reset()
        try await Task.sleep(for:.milliseconds(315)); precondition(events.count == 3)
        let controller = Controller(saved:false)
        controller.configure();controller.trialMode = true
        for _ in 0..<2 { controller.remote.button(.center,true);controller.remote.button(.center,false) }
        precondition(controller.trialSerial == 1 && controller.lastTrial == .double && controller.recording.isEmpty && controller.live.confirm == nil)
        print("PASS: instant tap, delayed tap, repeated down, hold, double, cancellation and isolated physical preview")
    }
}
