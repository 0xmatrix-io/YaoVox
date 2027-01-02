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
        precondition(ListNavigation.best([]) == nil && ListNavigation.best([0,0]) == nil)
        precondition(ListNavigation.best([0]) == 0 && ListNavigation.best([0,1,0]) == 1)
        precondition(ListNavigation.best([1,2]) == 1 && ListNavigation.best([2,2,0]) == nil)
        precondition(ListNavigation.fallback(role:"AXTextArea",editable:true) == .options)
        precondition(ListNavigation.fallback(role:"AXWebArea",editable:false) == .options)
        precondition(ListNavigation.fallback(role:"AXRow",editable:false) == .keyboard)
        precondition(ListNavigation.lists.contains("AXOutline") && ListNavigation.lists.contains("AXTable"))
        precondition(!ListNavigation.lists.contains("AXTextArea") && !ListNavigation.lists.contains("AXWebArea"))
        print("PASS: arrow routing, selected list, sidebar priority, ambiguous list and editor fallback")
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
        precondition(AnswerOptions.submitLabel("提交答案") && AnswerOptions.submitLabel("Submit Answers"))
        precondition(!AnswerOptions.submitLabel("发送") && !AnswerOptions.submitLabel("允许一次"))
        precondition(!AnswerOptions.submitLabel("继续") && !AnswerOptions.submitLabel("删除答案"))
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
    @MainActor static func testContinuousVoice() throws {
        var toggle = VoiceToggle()
        precondition(toggle.down(at:0,enabled:true) == .hold)
        precondition(toggle.down(at:0.6,enabled:true) == .hold)
        precondition(toggle.down(at:0.85,enabled:true) == .latch && toggle.latched)
        precondition(toggle.down(at:120,enabled:true) == .stop && !toggle.latched)
        precondition(toggle.down(at:121,enabled:false) == .hold && toggle.down(at:121.2,enabled:false) == .hold)
        var voice = VoiceSession()
        voice.start(at:0); voice.down(at:0);voice.stream(1,at:0.02);voice.packet(120,at:0.04)
        _ = voice.up(at:0.06)
        precondition(voice.remoteEnd(at:0.09,continuous:true) == nil)
        voice.down(at:0.26)
        precondition(voice.resumeIfHeld(at:0.3,continuous:true) == [12,0])
        voice.stream(2,at:0.36)
        for i in 1...120 {
            voice.packet(120,at:Double(i))
            precondition(voice.stopReason(at:Double(i),continuous:true) == nil)
        }
        precondition(voice.stopReason(at:126,continuous:true) == .gap)
        precondition(voice.extend(at:120,last:114) == [14,2])
        precondition(voice.extend(at:120,last:119) == nil && voice.extend(at:124,last:114) == nil)
        precondition(voice.stopReason(at:301,continuous:true) == .limit)
        precondition(LivePreview.application("打开微信，找到联系人") == "微信")
        precondition(LivePreview.application("打开微信找到联系人") == "微信")
        precondition(LivePreview.application("打开系统设置打开蓝牙打开外观调成深色") == "系统设置")
        for word in ["别打开微信","打开微信，算了","我想说打开微信","在微信里打开设置","打开微信，不对，打开邮件"] {
            precondition(LivePreview.application(word) == nil,word)
        }
        var results = DoubaoProtocol.Results()
        func read(_ id:String,_ text:String,_ final:Bool = false) throws {
            let data = ["type":"conversation.item.input_audio_transcription." + (final ? "completed" : "partial"),
                        "item_id":id,final ? "transcript" : "partial_transcript":text]
            _ = try results.read(DoubaoProtocol.Event.parse(String(decoding:JSONSerialization.data(withJSONObject:data),as:UTF8.self)))
        }
        try read("1","打");try read("1","打开");try read("1","打开微信，",true)
        try read("2","打开");try read("2","找到");try read("1","错误修订")
        precondition(results.preview == "打开微信，找到")
        try read("2","找到小明。",true)
        let final = try results.read(DoubaoProtocol.Event.parse(#"{"type":"session.closed"}"#))
        precondition(final?.original == "打开微信，找到小明。")
        print("PASS: continuous 120s audio, toggle, segment reopen, gaps, prelaunch and partial transcript revisions")
        results = DoubaoProtocol.Results(mode:.smart)
        try read("1","呃，周五开会",true)
        try read("2","明天")
        let edit = try DoubaoProtocol.Event.parse(#"{"type":"conversation.transcript_edit.completed","source_item_ids":["1"],"text":"周五开会。"}"#)
        _ = try results.read(edit); _ = try results.read(edit)
        precondition(results.preview == "周五开会。明天")
        try read("2","下午三点",true)
        let incomplete = try results.read(.parse(#"{"type":"session.closed"}"#))
        precondition(incomplete?.original == "呃，周五开会下午三点" && incomplete?.edited == nil)
        results = DoubaoProtocol.Results()
        try read("1","呃，周五开会",true)
        _ = try results.read(edit)
        precondition(results.preview == "呃，周五开会")
        let sample = CaptionRevision(original:"呃，开会然后那个讨论方案",final:"开会讨论方案。")
        precondition(sample.runs.filter { $0.kind == .removed }.map(\.text) == ["呃，","然后那个"])
        precondition(sample.runs.filter { $0.kind == .added }.map(\.text) == ["。"])
        for (a,b) in [("呃，延迟八十毫秒","延迟 80ms。"), ("a👨‍👧周一","Apple Silicon👨‍👧周二"),("","新"),("文字",""),("对","对"),("一二一二","二一二一")] {
            let review = CaptionRevision(original:a,final:b)
            precondition(review.runs.filter { $0.kind != .added }.map(\.text).joined() == a)
            precondition(review.runs.filter { $0.kind != .removed }.map(\.text).joined() == b)
            let all = review.marked(dark:false)
            precondition(String(review.marked(dark:true,limit:4).characters) == String(all.characters.suffix(4)))
        }
        print("PASS: smart subtitles revise in place, keep pending tails, mark fillers, numbers, punctuation and emoji without changing the final draft")
    }
    @MainActor static func testLocalSpeech() throws {
        try testContinuousVoice()
        let wx = ComposerSubmission.bundle, app = "org.example.Tasks"
        var setup = RemoteSetup()
        setup.computerMode = .local
        precondition(!setup.navigationTitle.contains("MacWork"))
        func route(_ text:String) -> ComputerRoute? {
            try? ComputerRoute.select(ScreenCommand(text,choices:[]),origin:app,mode:.local,setup:setup)
        }
        let samples:[(String,String?,MacWorkRequest.Kind,String)] = [
            ("微信，小王。",wx,.conversation,"小王"),
            ("嗯，微信，王小林。",wx,.conversation,"王小林"),
            ("微信，文件传输助手",wx,.conversation,"文件传输助手"),
            ("光标放到搜索框",nil,.search,"搜索框"),
            ("嗯，那个搜索框。",nil,.search,"搜索框"),
            ("侧边栏那个项目计划",nil,.row,"项目计划"),
            ("列表里的「北区展会」",nil,.row,"北区展会"),
            ("那个历史记录按钮",nil,.button,"历史记录"),
            ("工作台里面，叫「春季上新」那条会话",app,.conversation,"春季上新"),
            ("工作台，侧栏里的 OKR 2027",app,.row,"OKR 2027"),
            ("工作台，那个叫「预览」的按钮，点一下呗。",app,.button,"预览")
        ]
        for (words,bundle,kind,name) in samples {
            let expected = MacWorkRequest(bundle:bundle,kind:kind,name:name)
            let actual = SpokenTarget.shorthand(words) { $0 == "工作台" ? app : nil }
            precondition(actual == expected,"local speech \(words) \(String(describing:actual))")
            if MacWorkContact.available && bundle != app {
                let path = route(words)
                precondition(path == .direct(LocalNavigation(bundle:bundle ?? app,action:.macWork(expected)),shortcut:true),
                             "unexpected route \(words) \(String(describing:path))")
            }
        }
        for words in ["未知工具，侧栏里的收件箱","微信，那个","微信，给小王发消息","微信找那个人",
                      "微信，小王和小张","点击搜索然后删除","侧边栏那个","微信，那个叫","微信，上一页",
                      "我要点那个发送按钮","算了别点历史记录按钮","微信，我要打字","微信，取消","微信，重启电脑",
                      "我刚想说往上翻，先别翻了，就停这儿。","微信找小林算了","微信搜索联系人小张先等等"] {
            precondition(route(words) == nil,words)
        }
        if MacWorkContact.available {
            precondition(route("我想打字了") == .direct(LocalNavigation(bundle:app,action:.focus),shortcut:true))
        }
        typealias N = MacWorkContact.Node
        let search = MacWorkRequest(bundle:nil,kind:.search,name:"搜索框")
        let field = N(["ref":"q","parent":"p","role":"AXTextField","subrole":"AXSearchField"])
        let disabled = N(["ref":"p","role":"AXGroup","enabled":false])
        let cycle = N(["ref":"p","role":"AXGroup","parent":"q"])
        let conversation = N(["ref":"p","role":"AXGroup","ident":"chat_message_list"])
        for nodes in [[field],[disabled,field],[cycle,field],[conversation,field]] {
            let hit = try MacWorkNavigation.match(search,in:nodes)
            precondition(hit == nil)
        }
        let list = N(["ref":"p","role":"AXOutline"])
        let row = N(["ref":"r","role":"AXRow","parent":"p"])
        let accessory = N(["ref":"b","role":"AXButton","title":"收藏","parent":"r"])
        let control = MacWorkRequest(bundle:nil,kind:.row,name:"收藏")
        let hit = try MacWorkNavigation.match(control,in:[list,row,accessory])
        precondition(hit == nil)
        let correct = try MacWorkNavigation.match(search,in:[list,field])
        precondition(correct?.action.ref == "q")
        let request = MacWorkRequest(bundle:app,kind:.row,name:"全部设备")
        let scoped = MacWorkRequest.parse("打开 uu 远程，选择全部设备。") { $0.normalized == "uu远程" ? app : nil }
        precondition(scoped == request)
        let split = N(["ref":"split","role":"AXSplitGroup"])
        let left = N(["ref":"left","role":"AXScrollArea","parent":"split"])
        let right = N(["ref":"right","role":"AXScrollArea","parent":"split"])
        let divider = N(["ref":"bar","role":"AXSplitter","parent":"split","enabled":false])
        let pic = N(["ref":"pic","role":"AXImage","parent":"left"])
        let category = N(["ref":"cat","role":"AXStaticText","parent":"left","value":"我的设备"])
        let label = N(["ref":"target","role":"AXStaticText","parent":"left","value":"全部设备"])
        let body = N(["ref":"body","role":"AXStaticText","parent":"right","value":"全部设备"])
        let tree = [split,left,category,pic,label,divider,right,body]
        let found = try MacWorkNavigation.match(request,in:tree)
        precondition(found?.action.ref == "target" && found?.sidebar?.ref == "left")
        for missing in ["target","bar","pic","split","left"] {
            let miss = try MacWorkNavigation.match(request,in:tree.filter{$0.ref != missing})
            precondition(miss == nil)
        }
        let duplicate = [N(["ref":"icon","role":"AXImage","parent":"left"]),
                         N(["ref":"other","role":"AXStaticText","parent":"left","value":"全部设备"])]
        do {
            _ = try MacWorkNavigation.match(request,in:tree+duplicate)
            preconditionFailure("duplicate sidebar entry was not rejected")
        } catch is Notice {}
        let ordinary = MacWorkRequest(bundle:app,kind:.button,name:"全部设备")
        let sameText = try MacWorkNavigation.match(ordinary,in:tree)
        precondition(sameText == nil)
        print("PASS: native split sidebar, ignore document text, reject duplicate and incomplete entries")
        print("PASS: spoken navigation, explicit scope, incomplete names, cancellation, stale controls")
    }
    @MainActor static func testModelAndSidebars() throws {
        let app = "com.example.Projects"
        var setup = RemoteSetup()
        setup.computerMode = .local
        precondition(!setup.usesModel)
        func route(_ words:String,origin:String? = "com.example.Projects") -> ComputerRoute? {
            try? ComputerRoute.select(ScreenCommand(words,choices:[],modelFirst:setup.modelPolicy == .first),
                                      origin:origin,mode:.local,setup:setup)
        }
        let vague = "把我放到那个，能输关键词搜东西的地方。"
        precondition(route(vague) == nil)
        setup.modelPolicy = .first
        if MacWorkContact.available {
            let saved = try JSONDecoder().decode(RemoteSetup.self,from:JSONEncoder().encode(setup))
            precondition(saved.modelPolicy == .first && saved.navigationTitle == "模型优先")
            guard case .direct(let quick,_) = route("侧栏选报价"), case .macWork(let row) = quick.action,
                  row.name == "报价" else {preconditionFailure("explicit sidebar should be local")}
            for phrase in ["打开系统设置，调到蓝牙界面，打开界面之后再按到电源。你现在在选择到一般，再选择到辅助设置。",
                           "打开系统设置，调到蓝牙界面，再选电源，然后选一般，再选辅助功能。"] {
                guard case .direct(let trip,_) = route(phrase), case .interface(let path) = trip.action else {preconditionFailure(phrase)}
                precondition(trip.bundle == SidebarTrail.settings && path.named &&
                    path.steps.map { SidebarTrail.label($0.label,app:trip.bundle) } == ["蓝牙","电池","一般","辅助功能"])
            }
            precondition(SidebarTrail.label("輔助使用",app:SidebarTrail.settings) == "辅助功能")
            precondition(SidebarTrail.label("電池",app:SidebarTrail.settings) == "电池")
            guard case .direct(let ordinary,_) = route("侧栏选报价，然后选新项目"),
                  case .interface(let path) = ordinary.action else {preconditionFailure("generic sidebar")}
            precondition(!path.named && path.steps.map(\.label) == ["报价","新项目"])
            for bad in ["打开系统设置，调到蓝牙界面，再关闭蓝牙","侧栏选报价，然后选删除","打开系统设置，再按电源键关机"] {
                precondition(SidebarTrail.parse(bad,origin:app,resolve:{_ in nil}) == nil)
            }
            for text in [vague,"微信，小王","打开微信","往下翻一页"] {
                precondition(route(text) == .model,text)
            }
            for text in ["打开系统设置，找到蓝牙页面","打开系统调到蓝牙界面","帮我打开系统设置调到蓝牙界面"] {
                precondition(route(text) == .direct(LocalNavigation(bundle:"com.apple.systempreferences",action:.settings(.bluetooth)),shortcut:true),text)
            }
            for text in ["选侧栏第二项","切到下一个标签页","先展开侧边栏，然后选第二项","点一下工具栏的放大镜","点右上角的帮助按钮"] {
                guard case .direct(let plan,_) = route(text),case .interface = plan.action else {preconditionFailure(text)}
            }
            for text in ["先别翻了","算了","给他发消息","点击确认","删掉旧报价","微信找阿杰，再把刚刚那段话发给他",
                         "密码是123456","上传截图","本机看屏，给我找商品","点一下然后打开文档","把钱转账给小王"] {
                precondition(route(text) == nil,text)
            }
            precondition(route(vague,origin:nil) == nil && route(vague,origin:"com.apple.Terminal") == nil)
            setup.modelPolicy = .fallback
            precondition(route(vague) == .model)
            for text in ["左侧栏选中报价","导航栏里的报价","侧栏选报价"] {
                guard case .direct(let local,_) = route(text),case .macWork(let item) = local.action else {preconditionFailure(text)}
                precondition(item.kind == .row && item.name == "报价",text)
            }
            setup.computerMode = .display
            precondition(!setup.usesModel)
        }
        func checked(_ words:String,_ action:CommandIntent.Action,_ name:String = "",_ scope:String = "") -> LocalNavigation.Action? {
            let command = ScreenCommand(words,choices:[],modelFirst:true)
            return try? CommandIntent(action:action,app:scope,name:name).checked(command,origin:app) {
                $0 == "微信" ? ComposerSubmission.bundle : $0 == "终端" ? "com.apple.Terminal" : nil
            }.action
        }
        let direction = "往上，呃反了反了，往下翻一页。"
        precondition(checked(direction,.next) == .page(1) && checked(direction,.prev) == nil)
        precondition(checked("打开微信",.open,"","微信") == .application)
        precondition(checked("打开终端",.open,"","终端") == nil)
        precondition(checked("我想改下颜色",.next) == nil)
        precondition(checked(vague,.input) == nil && checked(vague,.search) != nil)
        precondition(checked("微信小王",.chat,"小王","微信") != nil)
        precondition(checked("微信小王同事",.chat,"小王","微信") == nil)
        precondition(checked("侧栏里的「旧报价」",.item,"报价") == nil)
        precondition(checked("侧栏往下一项",.next) == nil)
        precondition(checked("那个会话小王",.chat,"小李") == nil)
        precondition(checked("那个会话小王",.chat,"小王","微信") == nil)
        precondition(checked("侧栏那个报价",.none) == nil && checked("点击发送",.button,"发送") == nil)
        precondition(checked("那个重启按钮",.button,"重启") == nil)
        let valid = #"{"status":"completed","model":"group/test-model","output":[{"type":"message","content":[{"type":"output_text","text":"{\"action\":\"item\",\"app\":\"\",\"name\":\"报价\"}"}]}]}"#
        let client = CommandClient(service:.init(address:"https://example.org/v1",api:.responses,model:"test/model"))
        let parsed = try client.decode(Data(valid.utf8))
        precondition(parsed == CommandIntent(action:.item,app:"",name:"报价"))
        for word in ["completed","item","output_text","message","group/test-model"] {
            let bad = valid.replacingOccurrences(of:word,with:"other")
            precondition((try? client.decode(Data(bad.utf8))) == nil)
        }
        let chat = CommandClient(service:.init(address:"http://127.0.0.1:8080/v1",api:.chat,model:"test/model"))
        let reply = #"{"model":"test/model","choices":[{"message":{"role":"assistant","content":"{\"action\":\"search\",\"app\":\"\",\"name\":\"\"}"},"finish_reason":"stop"}]}"#
        let action = try chat.decode(Data(reply.utf8))
        precondition(action.action == .search)
        let args = #"{"steps":[{"op":"draft","value":"😊"},{"op":"send","value":""}]}"#
        let call = ["type":"function_call","name":"computer_use","arguments":args]
        let envelope:[String:Any] = ["model":"test/model","status":"completed","output":[call]]
        let responseSteps = try client.decodeTool(JSONSerialization.data(withJSONObject:envelope))
        precondition(responseSteps == [.init(op:.send,value:"😊")] && responseSteps[0].allowedBody(in:""))
        let batch = try ComputerTool.validated(#"{"steps":[{"op":"tab","value":"1"},{"op":"list","value":"最后一项"},{"op":"done","value":""}]}"#)
        let goals = try batch.map {try $0.step(words:"第一个标签，然后是最后一项",bundle:"example")}
        precondition(goals.map(\.position) == [.index(0),.last])
        let tool:[String:Any] = ["type":"function","function":["name":"computer_use","arguments":args]]
        let choice:[String:Any] = ["finish_reason":"tool_calls","message":["role":"assistant","tool_calls":[tool]] as [String:Any]]
        let chatSteps = try chat.decodeTool(JSONSerialization.data(withJSONObject:["model":"test/model","choices":[choice]]))
        precondition(chatSteps == responseSteps)
        for invalid in [#"{"steps":[]}"#,#"{"steps":[{"op":"send","value":""}]}"#,
                        #"{"steps":[{"op":"draft","value":"A"},{"op":"send","value":"B"}]}"#,
                        #"{"steps":[{"op":"shell","value":"date"}]}"#,
                        #"{"steps":[{"op":"list","value":"last","extra":"bad"}]}"#] {
            precondition((try? ComputerTool.validated(invalid)) == nil)
        }
        var badTool = envelope
        badTool["output"] = [call,call]
        precondition((try? client.decodeTool(JSONSerialization.data(withJSONObject:badTool))) == nil)
        precondition(!ComputerTool(op:.send,value:"自创文案").allowedBody(in:"帮我选个表情"))
        precondition(ToolSession.canShare("当前窗口选择个表情帮我发送"))
        let gmailPhrase = "打开谷歌浏览器，打开 Gmail。"
        precondition(AppNames.spokenName("Google Chrome",in:gmailPhrase) == "谷歌浏览器")
        precondition(AppNames.spokenName("微信",in:gmailPhrase) == nil)
        precondition(AppNames.spokenName("Safari",in:gmailPhrase) == nil)
        precondition(AppNames.spokenName("Mail",in:gmailPhrase) == nil)
        precondition(!BrowserSite.gmail.requested(in:"打开 gmail.example.com",browser:"com.google.Chrome"))
        precondition(BrowserSite.named("G Mail") == .gmail && BrowserSite.named("gmail.example.com") == nil)
        precondition(BrowserSite.gmail.url.host == "mail.google.com")
        precondition(BrowserSite.gmail.requested(in:gmailPhrase,browser:"com.google.Chrome"))
        precondition(!BrowserSite.gmail.requested(in:gmailPhrase,browser:"com.apple.Safari"))
        precondition(!BrowserSite.gmail.requested(in:"打开谷歌浏览器",browser:"com.google.Chrome"))
        precondition(!BrowserSite.gmail.requested(in:"不要打开 Gmail",browser:"com.google.Chrome"))
        precondition(!BrowserSite.gmail.requested(in:"打开 Gmail",browser:"com.apple.mail"))
        precondition(ToolSession.remainder("打开设置，再选蓝牙",after:"打开设置") == "再选蓝牙")
        precondition(ToolSession.remainder("打开设置。再选蓝牙",after:"打开设置。") == "再选蓝牙")
        precondition(ToolSession.remainder("打开设置页面",after:"打开设置") == "打开设置页面")
        precondition(ToolSession.remainder("换了前文，再去外观",after:"打开设置") == "换了前文，再去外观")
        precondition(ToolSession.remainder("没处理的内容",after:"") == "没处理的内容")
        let marker = NativeCursor.origin(for:CGRect(x:-100,y:100,width:80,height:40),desktopTop:800,
                                         screen:CGRect(x:-900,y:0,width:900,height:800),size:CGSize(width:80,height:42))
        precondition(marker == CGPoint(x:-80,y:642))
        precondition(!ToolSession.canShare("帮我输入验证码123456") && !ToolSession.canShare("算了"))
        let rejected = ComputerTool(op:.button,value:"发送")
        precondition((try? rejected.step(words:"发送",bundle:"example")) == nil)
        let payload = try client.toolPayload("搜点东西",app:"测试",toolbar:[.init(id:"T1",label:"PRIVATE",type:"AXButton",selected:false)],completed:[],final:true)
        precondition(!String(decoding:payload,as:UTF8.self).contains("PRIVATE"))
        print("PASS: computer function tools in both APIs, no duplicate submits, protected calls and private toolbar")
        for key in ["stop","assistant","test/model"] {
            precondition((try? chat.decode(Data(reply.replacingOccurrences(of:key,with:"other").utf8))) == nil)
        }
        for invalid in ["file:///tmp", "http://127.0.0.1.example.org","http://192.168.1.1/v1","https://key@api.test","https://example.org/v1?key=x","https://example.org/v1/responses"] {
            precondition((try? CommandService(address:invalid).baseURL()) == nil)
        }
        let message = SpokenDraft.parse("打开微信，找到小明bb，发送一句生日快乐")
        guard let message else {preconditionFailure("draft parsing failed")}
        precondition(message.body == "生日快乐" && message.recipient == "小明bb" && message.lookup == "打开微信，找到小明bb")
        let plan = LocalNavigation(bundle:ComposerSubmission.bundle,action:.macWork(.init(bundle:nil,kind:.conversation,name:"小明bb")))
        precondition(message.accepts(plan) && !message.accepts(.init(bundle:app,action:plan.action)))
        for invalid in ["微信找到小明，发送","打开微信找到小明和小李，发送一句你好","微信找到小明，不要发送一句你好","微信找到小明，发送生日快乐然后切换应用","打开微信，找到他，发送一句你好"] {
            precondition(SpokenDraft.parse(invalid) == nil,invalid)
        }
        for model in [client,chat] {
            let data = try model.payload(message.lookup,app:"访达")
            let object = try JSONSerialization.jsonObject(with:data) as! [String:Any]
            precondition((object["messages"] != nil) == (model.service.api == .chat))
            precondition(!String(decoding:data,as:UTF8.self).contains(message.body))
        }
        print("PASS: model first, local fallback, two API formats, endpoint restrictions, draft separation, single recipient and navigation guards")
        typealias N = MacWorkContact.Node
        precondition(Sidebar.requested("左侧栏的项目") && !Sidebar.requested("点显示侧边栏按钮"))
        let row = MacWorkRequest(bundle:nil,kind:.row,name:"报价")
        var only = row
        only.sidebarOnly = true
        let body = [N(["role":"AXList","ref":"main"]),N(["role":"AXRow","ref":"m","parent":"main","title":"报价"])]
        let miss = try MacWorkNavigation.match(only,in:body)
        precondition(miss == nil)
        for (role,sub,id) in [("AXGroup","AXLandmarkNavigation",""),("AXOutline","AXSourceList",""),("AXGroup","","project.sidebar")] {
            let nav = N(["ref":"nav","role":role,"subrole":sub,"ident":id])
            let wrapper = N(["ref":"wrap","role":"AXGroup","parent":"nav"])
            let link = N(["ref":"link","role":"AXLink","title":"报价","parent":"wrap"])
            for mode in [row,only] {
                let match = try MacWorkNavigation.match(mode,in:[nav,wrapper,link]+body)
                precondition(match?.action.ref == "link")
            }
            let dup = N(["ref":"dup","role":"AXButton","title":"报价","parent":"wrap"])
            do {
                _ = try MacWorkNavigation.match(row,in:[nav,wrapper,link,dup]+body)
                preconditionFailure("Ambiguous sidebar")
            } catch is Notice {}
        }
        let split = [N(["ref":"s","role":"AXSplitGroup"]),N(["ref":"left","role":"AXGroup","parent":"s"]),
                     N(["ref":"bar","role":"AXSplitter","parent":"s"]),N(["ref":"right","role":"AXGroup","parent":"s"]),
                     N(["ref":"scroll","role":"AXScrollArea","parent":"left"]),N(["ref":"row","role":"AXRow","parent":"scroll","title":"报价"])]
        let found = try MacWorkNavigation.match(only,in:split+body)
        precondition(found?.action.ref == "row")
        let extra = ["AXImage","AXStaticText","AXBusyIndicator","AXStaticText"].enumerated().map { index,role in
            N(["ref":"d\(index)","role":role,"parent":"s"])
        }
        let deviceNodes = [split[0]] + extra + [
            N(["ref":"col","role":"AXScrollArea","parent":"s"]),
            N(["ref":"head","role":"AXStaticText","value":"我的设备","parent":"col"]),
            N(["ref":"pic","role":"AXImage","parent":"col"]),
            N(["ref":"device","role":"AXStaticText","value":"Mac mini","parent":"col"]),
            split[2],split[3],
            N(["ref":"tool","role":"AXToolbar"]),N(["ref":"title","role":"AXStaticText","value":"Mac mini","parent":"tool"])]
        let device = try MacWorkNavigation.match(.init(bundle:nil,kind:.row,name:"mac mini"),in:deviceNodes)
        precondition(device?.action.ref == "device" && device?.sidebar?.ref == "col")
        print("PASS: shared sidebar rules, nested split panes, landmarks, native and custom lists, duplicate targets and body exclusions")
    }
    @MainActor static func testInterface() throws {
        let path = LiveWalk()
        let origin = "com.example.Window"
        var words = "打开系统设置，调到蓝牙界面"
        for index in 0..<24 {
            if index > 0 {words += ["，再调到蓝牙界面","，然后按到电源","，再选择到一般","，再选辅助设置"][index % 4]}
            let steps = LiveWalk.parse(words,origin:origin,partial:true)
            let clock = Double(index * 5)
            precondition(steps.count == index+1 && path.next(words,origin:origin,at:clock,final:false) == nil)
            guard let ready = path.next(words,origin:origin,at:clock+0.6,final:false) else {preconditionFailure("stable spoken step")}
            path.confirmed(ready)
            precondition(path.next(words,origin:origin,at:clock+1,final:false) == nil)
        }
        let full = LiveWalk.parse(words,origin:origin)
        precondition(path.verified == full && path.next(words,origin:origin,at:120,final:true) == nil)
        precondition(LiveWalk.parse(words + "，然后",origin:origin,partial:true) == full)
        precondition(LiveWalk.parse(words + "，算了不要点",origin:origin,partial:true).isEmpty)
        precondition(LiveWalk.parse("打开系统设置，关闭蓝牙",origin:origin).isEmpty)
        let reversed = full.reversed().map { "选择" + $0.label }.joined(separator:"，再")
        precondition(path.next(reversed,origin:origin,at:121,final:true) == nil)
        print("PASS: simulated two-minute walk with 24 steps, pauses and no replay at release")
        let revised = LiveWalk()
        let start = "打开系统设置，调到蓝牙界面，打开界面之后再按到电源"
        func take(_ text:String,_ at:Double,_ expected:String,final:Bool = false) {
            if !final {precondition(revised.next(text,origin:origin,at:at,final:false) == nil)}
            guard let step = revised.next(text,origin:origin,at:at+0.55,final:final),
                  step.bundle == SidebarTrail.settings,step.label == expected else {preconditionFailure(expected)}
            revised.confirmed(step)
        }
        take(start,0,"蓝牙")
        take(start,1,"电池")
        precondition(revised.next("打开系统设置，调到蓝牙界面",origin:origin,at:1.7,final:false) == nil)
        precondition(revised.next(start,origin:origin,at:1.8,final:false) == nil && !revised.hasRemainder)
        let changed = "打开设置那个界面，按到别的页面"
        precondition(revised.next(changed,origin:origin,at:2,final:false) == nil)
        take(changed + "。你现在在选择到一般",3,"一般")
        let shorter = "前面的我说错了，切到通用，再去辅助设置"
        take(shorter,4,"辅助功能")
        let back = shorter + "，然后调到蓝牙"
        take(back,5,"蓝牙")
        precondition(revised.next(back + "，不要再选电池",origin:origin,at:6,final:false) == nil)
        precondition(revised.next(back + "，再关闭蓝牙",origin:origin,at:7,final:false) == nil)
        let final = "刚才的设置，调到蓝牙，再选电源，切到一般"
        take(final,8,"电池",final:true)
        take(final,9,"一般",final:true)
        precondition(revised.next(final,origin:origin,at:10,final:true) == nil && revised.verified.count == 7)
        let normal = LiveWalk()
        let first = "先展开侧边栏，然后选第二项"
        guard let expand = normal.next(first,origin:origin,at:0,final:true) else {preconditionFailure("first")}
        normal.confirmed(expand)
        precondition(normal.next("这句重写了，然后选第二项",origin:origin,at:1,final:true)?.navigationGoal?.zone == .sidebar)
        let partial = LiveWalk()
        guard let fragment = partial.next("打开系统设置，调到辅助界面",origin:origin,at:0,final:true) else {preconditionFailure("fragment")}
        partial.waitForRevision(fragment)
        precondition(partial.next("打开系统设置，调到辅助界面",origin:origin,at:1,final:true) == nil)
        precondition(partial.next("打开系统设置，调到辅助功能",origin:origin,at:2,final:true)?.label == "辅助功能")
        print("PASS: revised and condensed speech, deliberate return, negation, contextual sidebar and partial target recovery")
        let spoken = "打开系统设置，打开蓝牙，打开一般。打开辅助使用，打开外观。帮我调成深色，帮我把外观调成深色。"
        let examples = [spoken,"打开系统设置打开蓝牙打开一般打开辅助使用打开外观调成深色"]
        for words in examples {
            let follow = LiveWalk()
            for (index,label) in ["蓝牙","一般","辅助功能","外观","深色"].enumerated() {
                let now = Double(index*2)
                precondition(follow.next(words,origin:origin,at:now,final:false) == nil)
                guard let step = follow.next(words,origin:origin,at:now+1,final:false),step.label == label else {
                    preconditionFailure("missing page or appearance action \(index)")
                }
                if index == 4 {precondition(step == .appearance(.dark))}
                follow.confirmed(step)
            }
            precondition(follow.next(spoken,origin:origin,at:12,final:true) == nil)
            precondition(!follow.hasRemainder && follow.verified.count == 5)
            precondition(follow.next(spoken+"再去蓝牙",origin:origin,at:13,final:true)?.label == "蓝牙")
        }
        let pane = LiveWalk()
        let opened = "打开外观"
        guard let page = pane.next(opened,origin:SidebarTrail.settings,at:0,final:true) else {preconditionFailure("pane")}
        pane.confirmed(page)
        for veto in ["不要调成深色","帮我调成深色？","怎么改成深色","把微信换成深色","帮我切换深浅色","调成深色，算了"] {
            precondition(pane.next(opened+"，"+veto,origin:origin,at:1,final:true) == nil,veto)
        }
        precondition(pane.next(opened+"调成深色",origin:origin,at:3,final:true) == .appearance(.dark))
        precondition(pane.cancelled(opened+"调成浅色"))
        precondition(pane.next(opened+"，换成浅色",origin:origin,at:4,final:true) == .appearance(.light))
        precondition(pane.next(opened+"，切换成深色",origin:origin,at:5,final:true) == .appearance(.dark))
        print("PASS: live Settings pages and explicit appearance, repeated requests, no punctuation and cancellation")
        let spaced = LiveWalk()
        let partials = ["打开系统设置 打开一般","打开系统设置 打开一般 打开外观","打开系统设置 打开一般 打开外观 帮我调成深色"]
        for (i,text) in partials.enumerated() {
            let t = Double(i*3)
            precondition(spaced.next(text,origin:origin,at:t,final:false) == nil)
            guard let step = spaced.next(text,origin:origin,at:t+1,final:false) else {preconditionFailure("spaced partial")}
            spaced.confirmed(step)
        }
        precondition(spaced.verified.map(\.label) == ["一般","外观","深色"])
        precondition(spaced.next("打开系统设置，打开一般，打开外观，帮我调成深色。",origin:origin,at:10,final:true) == nil)
        print("PASS: spaced speech executes before final ASR punctuation with no replay")
        let paced = LiveWalk()
        let quiet = Array(repeating:Int16(0),count:3520)
        let voice = Array(repeating:Int16(1120),count:1600)
        paced.pace.observe(quiet)
        precondition(!paced.pace.paused && paced.pace.breaks == 0)
        var joined = ""
        for (i,phrase) in ["展开侧边栏","选第二项","切到第二个标签页"].enumerated() {
            joined += phrase
            paced.pace.observe(voice)
            let t = Double(i)
            precondition(paced.next(joined,origin:origin,at:t,final:false) == nil)
            precondition(paced.next(joined,origin:origin,at:t+0.18,final:false) == nil)
            paced.pace.observe(quiet)
            precondition(paced.pace.paused && paced.pace.breaks == i+1)
            guard let step = paced.next(joined,origin:origin,at:t+0.25,final:false) else {preconditionFailure("pause \(i)")}
            precondition(step.navigationGoal?.zone == [InterfacePlan.Zone.button,.sidebar,.tabs][i])
            paced.confirmed(step)
            precondition(paced.next(joined,origin:origin,at:t+0.6,final:false) == nil)
            paced.pace.observe(Array(voice.prefix(320)))
            paced.pace.observe(quiet)
            precondition(paced.pace.breaks == i+1)
        }
        precondition(paced.next(joined,origin:origin,at:4,final:true) == nil && !paced.hasRemainder)
        precondition(paced.next(joined+"然后不要选下一项",origin:origin,at:5,final:true) == nil)
        precondition(paced.next("展开侧边栏，选第二项，切到第二个标签页",origin:origin,at:6,final:true) == nil)
        precondition(paced.verified.count == 3)
        print("PASS: acoustic pauses advance live navigation without replay or early commits from silence")
        let recall = ToolbarRecall()
        let provider = CommandService(address:"http://127.0.0.1:8080/v1",model:"test",shareToolbar:true)
        let phrase = "那个放大镜"
        let key = ToolbarRecall.Key(words:phrase,bundle:origin,pid:42,service:provider)
        precondition(key != nil && ToolbarRecall.Key(words:"点第一个",bundle:origin,pid:42,service:provider) == nil)
        precondition(ToolbarRecall.Key(words:"发送消息",bundle:origin,pid:42,service:provider) == nil)
        precondition(ToolbarRecall.Key(words:phrase,bundle:origin,pid:42,service:CommandService()) == nil)
        let old = ToolbarHint(id:"T1",label:"搜索",type:"AXButton",selected:false)
        let now = ToolbarHint(id:"T3",label:"搜索",type:"AXButton",selected:false)
        let changedButton = ToolbarHint(id:"T3",label:"搜索",type:"AXButton",selected:true)
        func remember() {recall.verified(key,chosen:old,among:[old],now:1)}
        remember()
        precondition(recall.take(ToolbarRecall.Key(words:phrase,bundle:"other",pid:42,service:provider),from:[now],now:2) == nil)
        precondition(recall.take(key,from:[now],now:2)?.name == "T3")
        precondition(recall.take(key,from:[now],now:3) == nil)
        remember()
        precondition(recall.take(key,from:[now,old],now:2) == nil)
        remember()
        precondition(recall.take(key,from:[changedButton],now:2) == nil)
        remember()
        precondition(recall.take(key,from:[now],now:602) == nil)
        print("PASS: verified toolbar hints use fresh IDs and reject expired, changed or ambiguous targets")
        func plan(_ words:String) -> InterfacePlan? {
            InterfacePlan.parse(ScreenCommand(words,choices:[],modelFirst:true),origin:"com.example.Window")
        }
        let sequence = plan("先展开侧边栏，然后选第二项")
        precondition(sequence?.steps.count == 2 && sequence?.steps.first?.label == "显示侧边栏")
        precondition(sequence?.steps.last?.zone == .sidebar && sequence?.steps.last?.position == .index(1))
        for words in ["点发送按钮","展开侧栏然后删除第二个","选第二个标签页再点授权按钮","点击取消","先别点工具栏","点击付款","不要点右上角","点一下然后打开文档"] {
            precondition(plan(words) == nil,words)
        }
        let window = CGRect(x:0,y:0,width:900,height:700)
        func node(_ role:String,_ id:String,_ parent:String,_ label:String,_ x:Int,_ y:Int,_ selected:Bool = false) -> [String:Any] {
            ["ref":id,"role":role,"parent":parent,"title":label,"frame":[x,y,60,25],"selected":selected,"value":"PRIVATE","selected_text":"PRIVATE"]
        }
        let rows = [
            node("AXWindow","window","","PRIVATE",0,0),
            node("AXToolbar","bar","window","",0,0),
            node("AXButton","zoomin","bar","放大",750,32),
            node("AXButton","side","bar","显示侧边栏",23,32),
            node("AXButton","send","bar","发送",179,32),
            node("AXTextField","edit","bar","PRIVATE",300,20),
            node("AXList","contacts","bar","",160,60),
            node("AXButton","friend","contacts","PRIVATE",160,70),
            node("AXTabGroup","tabs","window","",55,160),
            node("AXRadioButton","two","tabs","详情",355,164),
            node("AXRadioButton","one","tabs","首页",245,164,true),
            node("AXGroup","web","window","",0,200),
            node("AXButton","help","web","帮助",820,120),
            node("AXButton","help2","web","帮助",120,540)
        ]
        let state = InterfaceState(rows,window:window)
        let summary = AgentMCP.summary(state)
        precondition(summary.contains("tabs=2") && !summary.contains("PRIVATE") && !summary.contains("首页"))
        func choose(_ words:String) -> String? {
            guard let step = plan(words)?.steps.first else {return nil}
            return try? state.match(step,window:window)?.ref
        }
        precondition(choose("切到第二个标签页") == "two")
        precondition(choose("切到下一个标签页") == "two")
        precondition(choose("点右上角的帮助按钮") == "help" && choose("点一下帮助按钮") == nil)
        precondition(choose("点击工具栏的第二个按钮") == nil)
        let expanded = rows + [
            node("AXSourceList","list","window","",10,90),
            node("AXRow","new2","list","PRIVATE",10,160),node("AXRow","new1","list","我的项目",10,120)
        ]
        let fresh = InterfaceState(expanded,window:window)
        let selected = try fresh.match(sequence!.steps[1],window:window)
        precondition(selected?.ref == "new2")
        let hints = InterfaceState.hints(state.toolbar)
        precondition(hints.map(\.label) == ["显示侧边栏","放大"])
        for api in CommandService.API.allCases {
            var service = CommandService(address:"https://example.org/v1",api:api,model:"test")
            let disabled = String(decoding:try CommandClient(service:service).payload("看大一点",app:"编辑器",toolbar:hints),as:UTF8.self)
            precondition(!disabled.contains("工具栏数据"))
            service.shareToolbar = true
            let enabled = String(decoding:try CommandClient(service:service).payload("看大一点",app:"编辑器",toolbar:hints),as:UTF8.self)
            precondition(enabled.contains("工具栏数据") && enabled.contains("显示侧边栏") && !enabled.contains("PRIVATE"))
        }
        print("PASS: window-scoped navigation, new sidebar after a step, spatial duplicates, toolbar-only context")
        let raw = "刚刚我在设置页面，用command+shift+4截图，然后整个设置页面都变白了。"
        let corrected = "刚刚我在设置页面，用Command + Shift + S截图，然后整个设置页面都变白了。"
        for end in ["这个 4 改成 S。","这个是改成 s。这个4","把这个四改成s"] {
            precondition(DictationRoute.smart(original:raw+end,edited:raw+end) == .type(corrected),end)
        }
        precondition(SpokenRevision.apply("预算14，编号4。这个4改成S") == "预算14，编号S。")
        precondition(SpokenRevision.apply("周五开会。把刚才的周五改成周六") == "周六开会。")
        let correction = "你把我前面这个选词改动改成选词改写。"
        let draft = "这一段讲的是选词改动。"
        let expected = "这一段讲的是选词改写。"
        for sentence in [draft + correction, draft + "我要把前面那个选词改动给改了。" + correction] {
            precondition(DictationRoute.smart(original:sentence,edited:sentence) == .type(expected))
        }
        let repeated = "选词改动和选词改动。" + correction
        precondition(SpokenRevision.apply(repeated) == repeated)
        precondition(SpokenRevision.apply(correction) == nil)
        precondition(DictationRoute.smart(original:"原样输入，" + draft + correction,edited:"不应生效") == nil)
        precondition(SpokenRevision.apply("周五开会。请帮我把前面这个周五改成周六。") == "周六开会。")
        print("PASS: spoken phrase revision, repeated preamble, ambiguity and literal mode")
        let ambiguous = "4 和 4。这个4改成S"
        precondition(SpokenRevision.apply(ambiguous) == ambiguous)
        precondition(SpokenRevision.apply("把这个按钮改成蓝色") == nil)
        precondition(DictationRoute.smart(original:"听写，这个 4 改成 S",edited:"S") == nil)
        print("PASS: same-utterance revision, reversed order, unique token boundaries and literal overrides")
    }
    @MainActor static func testCommandUsage() throws {
        func sample(_ json:String) -> CommandUsage.Receipt { .init(Data(json.utf8)) }
        let chat = sample(#"{"usage":{"prompt_tokens":100,"completion_tokens":20,"total_tokens":120,"prompt_cache_hit_tokens":80}}"#)
        let responses = sample(#"{"usage":{"input_tokens":30,"output_tokens":4,"input_tokens_details":{"cached_tokens":10},"output_tokens_details":{"reasoning_tokens":3},"cost":0.001,"currency":"USD"}}"#)
        var usage = CommandUsage()
        let date = Date(timeIntervalSince1970:1_735_800_000)
        usage.add(chat,at:date)
        usage.add(responses,at:date)
        let flash = "vendor/deepseek-v4.1-flash"
        precondition(usage.today.input == 130 && usage.today.output == 24 && usage.today.total == 154)
        precondition(usage.all.cached == 90 && usage.all.priced == 1 && usage.all.fees["USD"] == Decimal(1)/1000)
        precondition(usage.all.estimate(flash) == Decimal(1378)/10_000_000...Decimal(2756)/10_000_000)
        precondition(usage.all.estimate("unpriced") == nil)
        usage.add(sample(#"{"usage":{"input_tokens":12,"output_tokens":3,"cost":1.0}}"#),at:date)
        usage.add(sample(#"{"usage":{"total_tokens":44}}"#),at:date)
        usage.add(sample(#"{"choices":[]}"#),at:date)
        usage.add(sample(#"{"usage":{"input_tokens":-1}}"#),at:date)
        precondition(usage.all.unknownCache == 12 && usage.all.priced == 1 && usage.today.total == 213)
        precondition(usage.all.calls == 6 && usage.all.incomplete == 1 && usage.today.missing == 2)
        let later = Calendar.current.date(byAdding:.day,value:1,to:date)!
        usage.add(chat,at:later)
        precondition(usage.today.calls == 1 && usage.month.calls == 7 && usage.all.total == 333)
        let next = Calendar.current.date(byAdding:.month,value:1,to:later)!
        precondition(usage.period(at:next).month.calls == 0)
        let saved = try JSONEncoder().encode(usage)
        let restored = try JSONDecoder().decode(CommandUsage.self,from:saved)
        precondition(restored.all.total == 333 && restored.all.fees == usage.all.fees)
        let a = CommandService(address:"https://example.org/v1",model:flash)
        var b = a; b.model = "other"
        precondition(CommandUsage.key(a) != CommandUsage.key(b))
        b = a; b.address += "/other"
        precondition(CommandUsage.key(a) != CommandUsage.key(b) && !CommandUsage.key(a).contains("example.org"))
        let suite = "YaoVox.usage-test." + UUID().uuidString
        let storage = UserDefaults(suiteName:suite)!
        defer {storage.removePersistentDomain(forName:suite)}
        CommandUsage.record(responses,for:a,defaults:storage)
        CommandUsage.record(chat,for:a,defaults:storage)
        let stored = try JSONDecoder().decode(CommandUsage.self,from:storage.data(forKey:CommandUsage.key(a))!)
        precondition(stored.all.total == 154 && storage.data(forKey:CommandUsage.key(b)) == nil)
        print("PASS: command model counters, cache, usage gaps, fees, daily and monthly rollover and model isolation")
    }
    @MainActor static func testComputerRoutes() throws {
        try testCommandUsage()
        try testInterface()
        var setup = RemoteSetup()
        setup.computerMode = .display
        setup.localFirst = true
        setup.useDiveSky = true
        setup.useVision = true
        let browser = "com.apple.Safari"
        func route(_ words:String,_ id:String? = "com.apple.Safari") -> ComputerRoute? {
            try? ComputerRoute.select(ScreenCommand(words,choices:[]),origin:id,mode:setup.computerMode,setup:setup)
        }
        let direct = LocalNavigation(bundle:browser,action:.button("搜索"))
        let examples:[(String,SystemAppearance.Request)] = [
            ("打开外观调成深色",.select(.dark)),("打开系统设置，打开外观，帮我调成深色",.select(.dark)),
            ("把我的系统设置里面那个深浅色改成浅色。",.select(.light)),
            ("请帮我把 Mac 换成深色模式",.select(.dark)),
            ("切换深浅色",.toggle),("切換一下深淺色模式",.toggle),
            ("把系统外观改回自动",.select(.automatic)),("将系统外观调成深色",.select(.dark)),
            ("打开系统设置，然后切到浅色模式",.select(.light)),("打开深色模式",.select(.dark)),
            ("关掉深色模式",.select(.light)),("换成浅色",.select(.light)),("深色模式",.select(.dark)),
            ("改成深色",.select(.dark)),("把我的系統設定裡面那個深淺色改成淺色。",.select(.light)),
            ("设置成浅色",.select(.light)),("打开系统设置，把外观调成深色",.select(.dark)),
            ("给我把系统设置成深色模式",.select(.dark))]
        let saved = setup
        for (line,request) in examples {
            let plan = LocalNavigation(bundle:"com.apple.systempreferences",action:.appearance(request))
            let command = ScreenCommand(line,choices:[])
            precondition(command.appearance == request && command.launchBundle == nil && command.lookup == nil,line)
            for (mode,auto) in [(ComputerMode.display,true),(.display,false),(.local,false)] {
                setup.computerMode = mode
                setup.localFirst = auto
                precondition(route(line,nil) == .direct(plan,shortcut:true),line)
            }
        }
        setup = saved
        for line in ["不要切换深浅色","我现在用的是深色模式吗","改成深色？","怎么改成浅色","能切换深浅色吗",
                     "把微信换成深色模式","把这个页面改成浅色","把这个改成浅色","给首页换成深色","把深色改成浅色再打开微信",
                     "切到深色\n打开微信","把自动亮度关掉","关闭夜间模式","切换到自动","打开系统设置找到外观"] {
            precondition(ScreenCommand(line,choices:[]).appearance == nil,line)
        }
        precondition(SystemAppearance.Request.toggle.target(selected:.light,isDark:false) == .dark)
        precondition(SystemAppearance.Request.toggle.target(selected:.automatic,isDark:true) == .light)
        precondition(SystemAppearance.Request.toggle.target(selected:.automatic,isDark:false) == .dark)
        precondition(SystemAppearance.button("為按鈕、選單和視窗使用淺色外觀。") == .light)
        precondition(SystemAppearance.button("為按鈕、選單和視窗使用深色外觀。") == .dark)
        precondition(SystemAppearance.button("全日自動調整按鈕、選單和視窗的外觀。") == .automatic)
        precondition(SystemAppearance.button("自動調整亮度") == nil)
        print("PASS: local appearance selection, original utterance, toggle, no window or cloud, excluded app themes and questions")
        for (line,name) in [("打开微信找到找到小王。","小王"),("微信找小王","小王"),
                            ("打开微信，找到文件传输助手","文件传输助手"),
                            ("在微信里帮我找到联系人小李","小李"),("打开微信，找到「陈明」的聊天窗口","陈明"),
                            ("请帮我在 WeChat 搜索 Alex Li","Alex Li")] {
            let command = ScreenCommand(line,choices:[])
            precondition(command.lookup == ConversationLookup(bundle:ComposerSubmission.bundle,name:name),line)
            precondition(command.launchBundle == nil && !command.needsDisplay && command.words == line)
            let directLookup = LocalNavigation(bundle:ComposerSubmission.bundle,action:.macWork(command.macWork!))
            precondition(command.preferredBundle == ComposerSubmission.bundle)
            precondition(route(line) == (MacWorkContact.available ? .direct(directLookup,shortcut:true) : .codex))
            setup.localFirst = false
            precondition(route(line) == .codex)
            setup = saved
        }
        typealias N = MacWorkContact.Node
        let list = N(["ref":"s","role":"AXList","ident":"session_list"])
        let message = N(["ref":"body","role":"AXStaticText","parent":"chat","title":"小王"])
        let row = N(["ref":"r","role":"AXStaticText","parent":"s","title":"小王\n日期"])
        let otherRow = N(["ref":"o","role":"AXStaticText","parent":"s","title":"王老师\n小王"])
        let matched = try MacWorkContact.match(in:[list,message,otherRow,row],name:"小王",results:false)
        precondition(matched?.ref == "r")
        precondition(!MacWorkContact.hasName("小王同事","小王"))
        precondition(!MacWorkContact.hasName("小王，财务","小王"))
        precondition(!N(["role":"AXTextArea","ident":"chat_input_field","title":"搜索"]).search)
        precondition(N(["role":"AXTextArea","placeholder":"搜索"]).search)
        do {
            _ = try MacWorkContact.match(in:[list,row,row],name:"小王",results:false)
            preconditionFailure("duplicate contacts must not trigger a press")
        } catch is Notice {}
        print("PASS: MacWork routing, explicit Codex selection, no message or partial matches, duplicate stop")
        let appID = "test.navigation"
        let sidebar = N(["ref":"s","role":"AXOutline","subrole":"AXSourceList"])
        let item = N(["ref":"r","parent":"s","role":"AXRow"])
        let cell = N(["ref":"c","parent":"r","role":"AXCell"])
        let label = N(["ref":"l","parent":"c","role":"AXStaticText","value":"项目计划"])
        let sample = [sidebar,item,cell,label]
        let nav = MacWorkRequest(bundle:appID,kind:.row,name:"项目计划")
        let resolved = MacWorkRequest.parse("在 YVNavLab 里选中侧边栏里的项目计划"){ $0 == "YVNavLab" ? appID : nil }
        precondition(resolved == nav)
        let resolvedItem = try MacWorkNavigation.match(nav,in:sample)
        precondition(resolvedItem?.action.ref == "r" && resolvedItem?.label.ref == "l")
        let ignored = try MacWorkNavigation.match(nav,in:[N(["ref":"s","role":"AXList","ident":"chat_message_list"]),item,cell,label])
        precondition(ignored == nil)
        do {
            let extra = N(["ref":"z","role":"AXRow","parent":"s","title":"项目计划"])
            _ = try MacWorkNavigation.match(nav,in:sample+[extra])
            preconditionFailure("duplicate row selected")
        } catch is Notice {}
        for (line,kind,name) in [("点击查看详情按钮",MacWorkRequest.Kind.button,"查看详情"),
                                ("聚焦搜索框",.search,"搜索框"),("选中侧边栏里的项目计划",.row,"项目计划"),
                                ("打开会话设计记录",.conversation,"设计记录")] {
            let goal = MacWorkRequest(bundle:nil,kind:kind,name:name)
            precondition(ScreenCommand(line,choices:[]).macWork == goal,line)
            if MacWorkContact.available {
                for mode in [ComputerMode.local,.display] {
                    setup.computerMode = mode
                    precondition(route(line,appID) == .direct(LocalNavigation(bundle:appID,action:.macWork(goal)),shortcut:true),line)
                    precondition(route(line,nil) == nil && route(line,"com.apple.Terminal") == nil)
                }
                setup = saved
            }
        }
        for line in ["点击发送按钮","点击删除","选中我的项目然后导出","点击付款","选中第一项并发给他",
                     "点击允许","点击登录按钮","点击保存按钮","选中充值再支付","点击下载然后打开"] {
            precondition(MacWorkRequest.parse(line,resolve:{ _ in appID }) == nil,line)
        }
        precondition(SearchNavigation.isSearch(role:"AXTextArea",subrole:"",id:"",hints:["搜尋"]))
        precondition(!SearchNavigation.isSearch(role:"AXTextArea",subrole:"",id:"chat_input_field",hints:["搜尋"]))
        precondition(!SearchNavigation.isSearch(role:"AXTextField",subrole:"AXSecureTextField",id:"",hints:["搜索"]))
        precondition(!SearchNavigation.isSearch(role:"AXTextArea",subrole:"",id:"",hints:["搜索小王的聊天内容"]))
        precondition(SearchNavigation.code(.center,query:"张三") == 36 && SearchNavigation.code(.center,query:" ") == nil)
        precondition(SearchNavigation.code(.center,query:"张三\n消息") == nil && SearchNavigation.code(.back,query:"张三") == 53)
        precondition(SearchNavigation.code(.up,query:"小王") == 126 && SearchNavigation.code(.down,query:"小王") == 125)
        print("PASS: cross-app AX selection, target and duplicate checks, search focus before composer, search-only keys")
        try testLocalSpeech()
        if MacWorkContact.available {
            setup.computerMode = .local
            precondition(setup.useMacWork && !setup.computerMode.flexible)
            precondition(route("打开系统设置，找到蓝牙页面",nil) == .direct(LocalNavigation(bundle:"com.apple.systempreferences",action:.settings(.bluetooth)),shortcut:true))
            precondition(route("当前窗口下一页") == .direct(LocalNavigation(bundle:browser,action:.page(1)),shortcut:true))
            for words in ["本机看屏，这个窗口有什么","找价格最低的商品并预览","用 Keynote 弄个 GIF","把所有内容整理到 Excel"] {
                precondition(route(words) == nil,words)
            }
            setup = saved
            print("PASS: local-only MacWork never falls through to vision or a Codex turn")
        }
        let other = ConversationLookup.parse("打开聊天软件，查找会话小明"){ $0 == "聊天软件" ? "test.demo" : nil }
        precondition(other == ConversationLookup(bundle:"test.demo",name:"小明"))
        for line in ["打开系统设置找到蓝牙页面","微信搜索聊天记录","微信查找联系人","微信找不到小王",
                     "打开微信找到小王给他发消息","微信找小王和小李","不要打开微信找小王","微信找小王然后打电话",
                     "微信搜小王，发送你好","看看屏幕在微信找小王","在后台打开微信找到小王","在微信搜索公众号"] {
            precondition(ScreenCommand(line,choices:[]).lookup == nil,line)
        }
        let searchButton = LocalNavigation(bundle:browser,action:.macWork(.init(bundle:nil,kind:.button,name:"搜索")))
        precondition(route("这个窗口点击搜索") == (MacWorkContact.available ? .direct(searchButton,shortcut:true) : .direct(direct)))
        precondition(route("当前窗口下一页") == .direct(LocalNavigation(bundle:browser,action:.page(1))))
        precondition(route("定位输入框", "com.apple.Keynote") == .direct(LocalNavigation(bundle:"com.apple.Keynote",action:.focus)))
        precondition(route("打开系统设置，找到蓝牙页面",nil) == .direct(LocalNavigation(bundle:"com.apple.systempreferences",action:.settings(.bluetooth))))
        #if canImport(DiveSkyCore)
        guard case .direct(let plan,_) = route("向下两次，再向右，最后点击预览"), case .diveSky = plan.action else {
            preconditionFailure("ordered navigation must remain local")
        }
        #endif
        for goal in ["找价格最低的商品并预览","帮我在这个窗口里找最便宜的商品并预览",
                     "这个窗口里有哪些商品？","请读一下屏幕上的文字","這個頁面上有幾個按鈕",
                     "屏幕上哪个商品最便宜","这个窗口的搜索按钮在哪里","帮我看看这张图里有什么",
                     "当前列表里价格最高的商品是哪个","识别一下这张图片的内容","看看这个窗口有哪些按钮",
                     "find the cheapest item","describe this image"] {
            precondition(route(goal) == .vision(goal),goal)
        }
        for goal in ["用 Keynote 弄个 GIF","将当前窗口导出为 GIF","在当前窗口里给标题加动画并导出",
                     "把这个页面的内容整理到 Excel","看看屏幕，把价格最低的商品复制到表格",
                     "帮我在 Excel 里算出最大值","找价格最低的商品并预览，然后截图",
                     "找出最便宜的商品并发给微信好友","在后台找价格最低的商品并预览",
                     "这个窗口里有哪些商品，帮我整理成文档","把当前窗口的数据复制到另一个窗口",
                     "打开浏览器，找到价格最低的商品并预览","在这个页面找到最低价，加到购物车",
                     "在 Keynote 裡把這個頁面輸出成動畫式 GIF","把屏幕上的文字翻译成英文",
                     "当前窗口","现在打开邮件再切到备忘录","当前窗口的最大值是多少，然后新建报表",
                     "find the cheapest item and send it to Excel","帮我把这张图片做成动画并且保存到下载文件夹"] {
            precondition(route(goal,"com.apple.Keynote") == .codex,goal)
        }
        precondition(route("本机看屏，这个窗口里有什么") == .vision("这个窗口里有什么"))
        precondition(route("本机连按，导出 GIF") == nil)
        setup.useVision = false
        precondition(route("本机看屏，读一下屏幕") == nil)
        precondition(route("找价格最低的商品并预览") == .codex)
        setup.useVision = true
        setup.localFirst = false
        precondition(route("这个窗口点击搜索") == .codex && route("当前窗口有什么") == .codex)
        precondition(route("本机看屏，找商品") == nil && route("本机连按，向下两次") == nil)
        print("PASS: direct navigation, bounded visual tasks, complex requests routed straight to Codex")
    }

    // The test binary doubles as an isolated stdio App Server. No account,
    // remote desktop or real tool is used by these regression cases.
    @MainActor static func computerFixture() throws {
        typealias Object = CodexComputer.Object
        func send(_ obj:Object) throws {
            var line = try JSONSerialization.data(withJSONObject:obj)
            line.append(10)
            try FileHandle.standardOutput.write(contentsOf:line)
        }
        var scenario = ""
        while let line = readLine() {
            let msg = try JSONSerialization.jsonObject(with:Data(line.utf8)) as! Object
            guard let id = msg["id"] as? Int else { continue }
            let params = msg["params"] as? Object ?? [:]
            var result = Object()
            switch msg["method"] as? String {
            case "initialize": break
            case "account/read": result = ["account":["type":"chatgpt"]]
            case "config/read": result = ["config":["mcp_servers":["unrelated":["enabled":true]]]]
            case "thread/start":
                precondition(params["ephemeral"] as? Bool == true && params["sandbox"] as? String == "read-only")
                let servers = (params["config"] as? Object)?["mcp_servers"] as? [String:[String:Bool]]
                precondition(servers?["unrelated"]?["enabled"] == false)
                result = ["thread":["ephemeral":true,"id":"t"] as Object,"modelProvider":"openai","sandbox":["type":"readOnly"]]
            case "mcpServerStatus/list":
                let tool:Object = ["name":"cua_repl","pluginId":CodexComputer.plugin,"runtimeStatus":"connected","tools":["js":Object()]]
                result = ["data":[tool]]
            case "turn/start":
                precondition(scenario.isEmpty)
                scenario = (params["input"] as! [Object])[0]["text"] as! String
                try send(["id":id,"result":["turn":["id":"v"]]])
                if scenario.hasPrefix("lookup-") || scenario == "ordinary" {
                    let inputs = params["input"] as! [Object]
                    if scenario != "ordinary" {
                        let hint = inputs.last?["text"] as? String ?? ""
                        precondition(inputs.count == 2 && hint.contains("test.demo") && hint.contains("小王"))
                    }
                    func item(_ method:String,_ object:Object) throws {
                        try send(["method":method,"params":["threadId":"t","turnId":"v","item":object] as Object])
                    }
                    try item("item/completed",["type":"agentMessage","text":"正在查找"])
                    let count = scenario == "ordinary" || scenario == "lookup-limit" ? 6 : 3
                    for n in 1...count {
                        let call:Object = ["type":"mcpToolCall","server":"cua_repl","tool":"js","id":"call\(n)","status":"completed"]
                        try item("item/started",call)
                        if scenario == "lookup-limit" && n == 6 { break }
                        try item("item/completed",call)
                    }
                    if scenario != "lookup-empty" { try item("item/completed",["type":"agentMessage","text":"已核对"]) }
                    try send(["method":"turn/completed","params":["threadId":"t","turn":["id":"v","status":"completed"]] as Object])
                    continue
                }
                let meta:Object = ["codex_approval_kind":"mcp_tool_call","connector_id":"computer-use","riskLevel":"low",
                                   "tool_name":"get_app_state","tool_params":["app":"test.demo"]]
                let request:Object = ["threadId":"t","turnId":"v","serverName":"cua_repl","mode":"form",
                                      "requestedSchema":["properties":Object()],"_meta":meta]
                try send(["id":90,"method":"mcpServer/elicitation/request","params":request])
                continue
            case nil:
                precondition(id == 90 && (msg["result"] as? Object)?["action"] as? String == "accept")
                let code = "let demo = await cua.getApp('test.demo')" + (scenario == "click" ? "; await demo.click(1)" : "")
                var item:Object = ["type":"mcpToolCall","server":"cua_repl","tool":"js","arguments":["code":code],"status":"failed",
                                   "error":["message":scenario == "denied" ? "Accessibility permission denied" : "AccessibilitySupport.UIElementError Code=2"]]
                func report() throws {
                    try send(["method":"item/completed","params":["threadId":"t","turnId":"v","item":item] as Object])
                }
                try report()
                if scenario == "twice" { try report() }
                item["status"] = "completed"; item["error"] = nil
                try report()
                try send(["method":"turn/completed","params":["threadId":"t","turn":["id":"v","status":"completed"]] as Object])
                continue
            case "turn/interrupt": return
            default: preconditionFailure("unexpected server request")
            }
            try send(["id":id,"result":result])
        }
    }

    @MainActor static func testComputerPreparation() async throws {
        typealias Failure = CodexComputer.ToolFailure
        precondition(Failure.classify(["error":["message":"sourceUnavailable"]]) == .window)
        precondition(Failure.classify(["result":["content":[["type":"text","text":"Screen recording permission required"]]]]) == .screenCapture)
        precondition(Failure.classify(["error":["message":"unknown error"]]) == .unknown)
        precondition(Failure.classify(["error":["message":"permission denied"]]) == .denied)
        let fixture = URL(fileURLWithPath:CommandLine.arguments[0])
        let live = LiveSession()
        live.prepareComputer(.display,cli:fixture)
        let first = live.prepared
        live.disarmComputer()
        live.prepareComputer(.display,cli:fixture)
        precondition(first != nil && first === live.prepared)
        precondition(live.takePreparation(for:.codex) == nil && live.prepared == nil)
        await live.discardPreparation()?.value
        live.prepareComputer(.display,idle:.milliseconds(10),cli:fixture)
        try await Task.sleep(for:.milliseconds(100))
        precondition(live.prepared == nil)
        await live.discardPreparation()?.value
        for (scenario,expected) in [("refresh",nil),("denied",Failure.accessibility),("click",.element),("twice",.element)] {
            live.prepareComputer(.display,cli:fixture)
            let client = live.takePreparation(for:.display)!
            precondition(live.takePreparation(for:.display) == nil)
            client.bind(bundle:"test.demo",launch:nil,preferred:nil,check:{},permission:{ $0 == .application("test.demo") })
            do {
                _ = try await client.run(target:scenario)
                precondition(expected == nil && client.completedCalls == 1)
            } catch let failure as Failure {
                precondition(failure == expected && client.completedCalls == 0)
            }
            precondition(!client.canServe(.display) && client.timingSummary.contains("预热"))
        }
        print("PASS: isolated Codex prewarm, expiry, single use, read recovery, denied access and no click replay")
        for scenario in ["lookup-fast","lookup-limit","lookup-empty","ordinary"] {
            let lookup = scenario == "ordinary" ? nil : ConversationLookup(bundle:"test.demo",name:"小王")
            let client = CodexComputer(screen:true,cli:fixture)
            if scenario == "lookup-fast" { client.prewarm() }
            client.bind(bundle:"test.origin",launch:nil,preferred:lookup?.bundle,check:{},permission:{ _ in false })
            do {
                let result = try await client.run(target:scenario,lookup:lookup)
                precondition(scenario == "lookup-fast" || scenario == "ordinary")
                precondition(result == "已核对" && client.completedCalls == (lookup == nil ? 6 : 3))
            } catch let error as Notice {
                if scenario == "lookup-limit" {
                    precondition(error.message.contains("已达上限") && client.completedCalls == 5)
                } else {
                    precondition(scenario == "lookup-empty" && error.message.contains("没有核实"))
                }
            }
        }
        print("PASS: native conversation lookup, tool budget, missing result and ordinary multi-step request")
    }

    @MainActor static func testComputerUse() async throws {
        try await testComputerPreparation()
        try testComputerRoutes()
        try testModelAndSidebars()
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
            precondition(SkySettingsPane.request(command.navigationWords,bundle:systemID) == .bluetooth)
            precondition(screen.userMessage(command.words) == line)
        }
        for line in ["不要打开系统设置，找到蓝牙页面","打开系统设置，关闭蓝牙","打开系统设置，找到蓝牙设备",
                     "打开备忘录，打开系统设置，找到蓝牙页面","打开系统设置，找到蓝牙页面并关闭"] {
            let command = ScreenCommand(line,choices:[])
            precondition(command.navigationWords == line && SkySettingsPane.request(command.navigationWords,bundle:systemID) == nil)
        }
        precondition(SkySettingsPane.request(bluetooth.words,bundle:"another.app") == nil)
        let namedTest = Destination(name:"测试",kind:.application,path:"/Applications/Test.app")
        let twoApps = "打开测试，打开系统设置"
        precondition(ScreenCommand(twoApps,choices:[namedTest]).navigationWords == twoApps)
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
        let spoken = "帮我打开系统设置调到蓝牙界面。"
        let native = CodexComputer(screen:true,preferredBundle:systemID)
        precondition(native.paneHint(spoken)?.contains("蓝牙") == true && native.userMessage(spoken) == spoken)
        precondition(native.paneHint("打开系统设置调到蓝牙界面并关闭蓝牙") == nil)
        precondition(LocalNavigation.shortcut(spoken) == nil)
        precondition(LocalNavigation.shortcut("直达蓝牙。") == LocalNavigation(bundle:systemID,action:.settings(.bluetooth)))
        precondition(LocalNavigation.shortcut("直達 Wi-Fi 頁面")?.action == .settings(.wifi))
        precondition(LocalNavigation.shortcut("直达通用")?.action == .settings(.general))
        for line in ["不要直达蓝牙","直达蓝牙并关闭","直达蓝牙设备","直达设置","直达蓝牙\n关闭","直达蓝牙和通用"] {
            precondition(LocalNavigation.shortcut(line) == nil,line)
        }
        for line in ["帮我打开系统设置调到蓝牙界面。","帮我打开系统设置，跳到蓝牙界面",
                     "请把系统设置切换至蓝牙的页面","调到蓝牙界面","打開系統設定，跳轉到藍牙介面"] {
            precondition(local(line,nil) == .settings(.bluetooth),line)
        }
        precondition(local("打开系统设置，然后转到 Wi-Fi 界面") == .settings(.wifi))
        for line in ["帮我打开系统设置调到蓝牙界面后关闭蓝牙","请不要调到蓝牙界面","打开系统设置看看蓝牙连了什么",
                     "调到蓝牙设备","开启蓝牙","调到蓝牙界面并取消配对","打开蓝牙界面和 Wi-Fi 页面"] {
            precondition(local(line) == nil,line)
        }
        precondition(local("打开系统设置。",nil) == .application)
        precondition(local("打开下载文件夹") == .folder(.downloadsDirectory))
        precondition(local("打开系统设置，找到 Wi-Fi 页面") == .settings(.wifi))
        precondition(local("打開系統設定，進入一般") == .settings(.general))
        precondition(local("請點擊搜尋按鈕") == .button("搜索"))
        precondition(local("点一下搜索") == .button("搜索"))
        precondition(local("点击搜索",nil) == nil && local("点击搜索","com.apple.Terminal") == nil)
        precondition(local("请在这个窗口往下翻一页") == .page(1))
        precondition(local("麻烦你帮我向上滚动") == .page(-1))
        precondition(local("定位输入框") == .focus && local("請幫我聚焦對話框") == .focus)
        precondition(local("点击历史记录") == .button("历史记录") && local("点击 Home") == .button("首页"))
        precondition(local("向下滚动","com.apple.Terminal") == nil && local("定位输入框",nil) == nil)
        for words in ["不要翻到下一页","往下翻三页","往下翻一页并打开设置","帮我找到输入框然后发送","在后台定位输入框","点右侧的首页按钮","把这个窗口向下翻一页后关闭"] {
            precondition(local(words) == nil,words)
        }
        print("PASS: automatic local navigation, multilingual focus, bounded paging, rejected extra actions")
        let catalog = "向下两次，向右一次，向下一次，最后点击预览。"
        precondition(local(catalog) == nil)
        precondition(DiveSkyNavigation.explicit("本機連按，向下兩次") == "向下兩次")
        precondition(DiveSkyNavigation.explicit("本机连按，帮我选最便宜的样品") != nil)
        precondition(DiveSkyNavigation.explicit(catalog) == nil)
        precondition(LocalVision.explicit("本機看屏，找最低价") == "找最低价")
        precondition(LocalVision.explicit("请帮我写一段 DiveSky 介绍") == nil)
        precondition(LocalVision.automatic("找价格最低的商品并预览"))
        precondition(!LocalVision.automatic("打开系统设置，找到蓝牙"))
        precondition(VisionPrice.order("找价格最低的商品并预览") == .orderedAscending)
        precondition(VisionPrice.order("预览最贵的商品") == .orderedDescending)
        precondition(VisionPrice.order("找价格最低的商品并预览然后购买") == nil)
        precondition(!LocalVision.permitsButton("删除",goal:"预览"))
        typealias Row = VisionPrice.Line
        let a = [Row(text:"甲",x:0.15,y:0.5), Row(text:"¥ 30.90",x:0.4,y:0.5), Row(text:"预览 甲",x:0.8,y:0.49)]
        let b = [Row(text:"乙",x:0.15,y:0.6), Row(text:"￥30.50",x:0.4,y:0.6), Row(text:"预览 乙",x:0.8,y:0.6)]
        let match = VisionPrice.selected(a+b,order:.orderedAscending)
        precondition(match?.cents == 3050 && match?.product == "乙")
        precondition(VisionPrice.selected(b+a,order:.orderedDescending)?.product == "甲")
        precondition(VisionPrice.selected(a+b.dropLast(),order:.orderedAscending) == nil)
        precondition(VisionPrice.selected(a + [b[0],Row(text:"¥30.90",x:0.4,y:0.6),b[2]],order:.orderedAscending) == nil)
        precondition(VisionPrice.selected(a+b+[Row(text:"¥6",x:0.6,y:0.7)],order:.orderedAscending) == nil)
        precondition(match?.confirmed([Row(text:"正在预览",x:0.1,y:0.6),b[0],b[1]]) == true)
        precondition(match?.confirmed([Row(text:"正在预览",x:0.1,y:0.5),a[0],a[1]]) == false)
        print("PASS: local screen route, independent price and preview checks")
        var experimental = RemoteSetup()
        precondition(!experimental.useDiveSky && !experimental.useVision)
        experimental.useVision = true
        experimental.useDiveSky = true
        let persisted = try JSONDecoder().decode(RemoteSetup.self,from:JSONEncoder().encode(experimental))
        precondition(persisted.useVision)
        precondition(persisted.useDiveSky == DiveSkyNavigation.available)
        #if canImport(DiveSkyCore)
        let expected:[DiveSkyNavigation.Step] = [.arrow(.down),.arrow(.down),.arrow(.right),.arrow(.down),.press("预览")]
        for sample in [catalog,"向下两次向右一次向下一次最后点击预览","先向下兩格，再往右，再向下，點擊預覽",
                       "down twice then right then down then click preview"] {
            precondition(DiveSkyNavigation.parse(sample)?.steps == expected,sample)
        }
        precondition(DiveSkyNavigation.parse("向下八次")?.steps.count == 8)
        for unsupported in ["预览第二列里价格最低的样品","向下两次，再发送","不要向下两次","向下两次然后点击删除",
                            "向下九次","向下八次再往右","向下两次\n点预览","点击预览再向下","up then press enter",
                            "down then type hello","down then click send","down then click delete","向下","上一页"] {
            precondition(DiveSkyNavigation.parse(unsupported) == nil,unsupported)
        }
        print("PASS: DiveSky local five-step routing, grammar boundaries, no partial execution")
        #else
        precondition(DiveSkyNavigation.parse(catalog) == nil && !persisted.useDiveSky)
        #endif
        precondition(CodexComputer.Usage(["inputTokens":20,"outputTokens":5,"totalTokens":25,"cachedInputTokens":16])?.total == 25)
        precondition(CodexComputer.Usage(["totalTokens":0]) == nil)
        for line in ["点击右上角的搜索按钮","帮我看看哪个设备连上了","打开系统设置，看看已连接的蓝牙设备",
                     "打开系统设置，再点搜索","不要打开系统设置","打开蓝牙","关闭蓝牙","删除文件",
                     "点击发送","点击搜索，然后删除","点第二个搜索","打开系统设置，找到蓝牙页面并关闭蓝牙"] {
            precondition(local(line) == nil,line)
        }
        precondition(!WindowCommand.safeComputerTarget("帮助",spoken:"点击帮助然后点击发送",multipleSteps:true))
        var auto = try JSONDecoder().decode(RemoteSetup.self,from:Data(#"{"selected":{"name":"a","transport":"b","vendor":0,"product":0,"identifier":"x"},"profiles":{},"dictionary":"","computerChoice":"skydive"}"#.utf8))
        precondition(!auto.prefersLocal && auto.computerMode == .local)
        auto.localFirst = false
        auto = try JSONDecoder().decode(RemoteSetup.self,from:JSONEncoder().encode(auto))
        precondition(!auto.prefersLocal && auto.computerMode == .local)
        auto.localFirst = true
        auto.computerMode = .display
        precondition(auto.prefersLocal && auto.navigationTitle.contains("自动"))
        auto.computerMode = .codex
        precondition(!auto.prefersLocal)
        precondition(auto.prewarmCodex)
        auto.prewarmCodex = false
        auto = try JSONDecoder().decode(RemoteSetup.self,from:JSONEncoder().encode(auto))
        precondition(!auto.prewarmCodex)
        print("PASS: local navigation, app and pane targets, complex fallback, prewarm preferences and profile migration")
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
        precondition(permissions.allowsNavigation(settingsID,mode:.local) == MacWorkContact.available)
        permissions.navigationPolicy = .ask
        precondition(!permissions.allowsNavigation(settingsID,mode:.local))
        permissions.navigationPolicy = .always
        for mode in [ComputerMode.display,.codex] {
            permissions.computerMode = mode
            permissions = try JSONDecoder().decode(RemoteSetup.self,from:JSONEncoder().encode(permissions))
            precondition(permissions.allowsNavigation(settingsID,mode:mode))
            precondition(permissions.allowsNavigation("com.apple.finder",mode:mode))
            precondition(!permissions.allowsNavigation("com.apple.Terminal",mode:mode))
            precondition(!permissions.allowsNavigation("invalid",mode:mode))
        }
        let older = try JSONDecoder().decode(RemoteSetup.self,from:Data(#"{"selected":{"name":"a","transport":"b","vendor":0,"product":0,"identifier":"x"},"profiles":{},"dictionary":"","computerChoice":"display"}"#.utf8))
        var legacy = try JSONSerialization.jsonObject(with:JSONEncoder().encode(older)) as! [String:Any]
        let granted = try JSONSerialization.jsonObject(with:JSONEncoder().encode([settings]))
        legacy["navigationChoice"] = "custom"
        for all in [false,true] {
            legacy["navigationGrants"] = ["display":granted,"codex":granted,"skydive":all ? granted : []]
            let restored = try JSONDecoder().decode(RemoteSetup.self,from:JSONSerialization.data(withJSONObject:legacy))
            precondition(restored.allowsNavigation(settingsID,mode:.display) == all)
        }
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
        print("PASS: global default for native modes and old profiles, cross-app navigation, one-off prompts preserved")
        permissions.computerMode = .display
        permissions.navigationPolicy = .custom
        permissions.setNavigation(settings,enabled:true)
        permissions = try JSONDecoder().decode(RemoteSetup.self,from:JSONEncoder().encode(permissions))
        precondition(permissions.allowsNavigation(settingsID,mode:.display))
        precondition(!permissions.allowsNavigation("com.apple.finder",mode:.display))
        precondition(NavigationConsent.App.installed("com.apple.Terminal") == nil)
        precondition(!permissions.allowsNavigation(settingsID,mode:.codex))
        permissions.computerMode = .codex
        precondition(permissions.allowsNavigation(settingsID,mode:.codex))
        permissions.navigationPolicy = .ask
        permissions = try JSONDecoder().decode(RemoteSetup.self,from:JSONEncoder().encode(permissions))
        precondition(!permissions.allowsNavigation(settingsID,mode:.codex))
        permissions.computerMode = .display
        precondition(!permissions.allowsNavigation(settingsID,mode:.display))
        permissions.navigationPolicy = .custom
        precondition(permissions.allowsNavigation(settingsID,mode:.display))
        permissions.computerMode = .codex
        permissions.setNavigation(settings,enabled:false)
        precondition(!permissions.allowsNavigation(settingsID,mode:.codex))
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
        let switching = Controller(saved:false)
        switching.simpleStart(); switching.changeMode(1)
        switching.setup.computerMode = .display
        switching.live.origin = -1; switching.live.codexActive = true
        switching.busy = true; switching.updateForeground()
        precondition(!switching.live.switched && switching.live.codexActive && switching.busy)
        switching.setup.computerMode = .codex
        switching.updateForeground()
        precondition(!switching.live.codexActive && !switching.busy)
        print("PASS: native screen continuity and single window isolation")
        precondition(!ComputerMode.local.flexible && !ComputerMode.codex.flexible && ComputerMode.display.flexible)
        let session = LiveSession()
        session.prepareComputer(.local)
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
        c.setup.cloudStyle = .smart
        precondition(c.liveSpeechMode == .transcribe)
        c.interpret("取消。")
        precondition(!c.live.computerRecording && !c.busy && c.live.confirm == nil)
        precondition(c.liveSpeechMode == .smart)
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
    @MainActor static func testDraftRevisions() throws {
        let pin = NSRange(location:0,length:0)
        let phrase = DraftRevision.parse("你把我前面这个选词改动改成选词改写。",selected:false)!
        let result = try phrase.resolve(in:"🍎 试试选词改动。",selection:pin)
        precondition(result.result == "🍎 试试选词改写。" && result.range.location == 5)
        for words in ["把输入框里的周五改成周六。","把前面这个周六吧。把这段话输入框里的周六。"] {
            let edit = DraftRevision.parse(words,selected:false)!
            let target = try edit.resolve(in:"周五我们约个会议。",selection:pin)
            precondition(target.result == "周六我们约个会议。")
            precondition((try? edit.resolve(in:"周五或周五",selection:pin)) == nil)
        }
        let sel = DraftRevision.parse("改成周六",selected:true)!
        let only = try sel.resolve(in:"周五和周五",selection:NSRange(location:3,length:2))
        precondition(only.result == "周五和周六")
        precondition((try? sel.resolve(in:"周五",selection:pin)) == nil)
        for words in ["改成周六","听写，把前面这个周五改成周六","原样输入，把输入框里的周五改成周六",
                      "周五开会。把前面这个周五改成周六","把前面这个周六吧。把前面这个周日吧。","把按钮改成蓝色"] {
            precondition(DraftRevision.parse(words,selected:false) == nil)
        }
        print("PASS: draft scope, selected duplicate, weekday shorthand and literal dictation")
    }
    @MainActor static func main() async throws {
        if CommandLine.arguments.dropFirst().first == "app-server" { try computerFixture(); return }
        try testDraftRevisions()
        if CommandLine.arguments.contains("--writing") {
            try checkExample()
            try testSpeechEditing()
            return
        }
        let ab = Controller(saved:false)
        precondition(ab.setup.mcpEnabled != true)
        precondition(Controller.sessionAction("打开系统设置",edited:nil,polish:false) == .type("打开系统设置"))
        precondition(Controller.sessionAction("发送",edited:nil,polish:false) == .type("发送"))
        precondition(Controller.sessionAction("控制电脑，打开微信",edited:nil,polish:false) == .type("控制电脑，打开微信"))
        precondition(LiveFocus.sessionEditor(appID:"app.telior.agent",role:"AXTextArea",details:"",classes:["bbs-chat-tray__field"]))
        precondition(LiveFocus.sessionEditor(appID:"com.openai.codex",role:"AXTextArea",details:"",classes:["ProseMirror"]))
        precondition(!LiveFocus.sessionEditor(appID:"com.other",role:"AXTextArea",details:"",classes:["ProseMirror"]))
        precondition(!LiveFocus.sessionEditor(appID:"app.telior.agent",role:"AXTextField",details:"搜索",classes:[]))
        precondition(SendKey.hints("描述任务，@ 引用文件，/ 选择技能或命令 (⌘ Enter 发送)...") == [.commandReturn])
        let action = AgentMCP.navigate
        let testBundle = "com.apple.systempreferences"
        precondition(AgentMCP.catalog.compactMap{$0["name"] as? String} == ["yaovox_status","yaovox_inspect","yaovox_navigate"])
        precondition(AgentMCP.parse(AgentMCP.inspect,["bundle":testBundle])?.activate == false)
        precondition(AgentMCP.parse(AgentMCP.inspect,["bundle":testBundle,"activate":true]) == nil)
        precondition(AgentMCP.parse(AgentMCP.inspect,["bundle":testBundle,"steps":[]]) == nil)
        precondition(AgentMCP.parse(AgentMCP.inspect,["bundle":"../file"]) == nil)
        let focusStep = ["op":"focus","value":""]
        let listStep = ["op":"list","value":"#1"]
        let composer = AgentMCP.parse(action,["bundle":LiveFocus.teliorAgent,"steps":[listStep,focusStep]])!
        let composerPlan = try AgentMCP.plan(composer)
        precondition(composerPlan.steps.map(\.zone) == [.list] && composer.steps.last?.op == .focus)
        precondition(AgentMCP.parse(action,["bundle":testBundle,"steps":[focusStep,listStep]]) == nil)
        precondition(AgentMCP.parse(action,["bundle":testBundle,"steps":[["op":"focus","value":"send"]]]) == nil)
        precondition(AgentMCP.parse(action,["bundle":testBundle,"steps":Array(repeating:listStep,count:11)]) == nil)
        let statusRequest = AgentMCP.parse(AgentMCP.status,[:])!
        let disabled = await ab.runMCP(statusRequest,alive:{true})
        precondition(disabled.failed)
        precondition(AgentMCP.parse(AgentMCP.status,["body":"ignored"]) == nil)
        let arguments:[String:Any] = ["bundle":testBundle,"activate":true,"steps":[["op":"sidebar","value":"蓝牙"]]]
        let request = AgentMCP.parse(action,arguments)!
        let plan = try AgentMCP.plan(request)
        precondition(plan.steps.count == 1 && plan.steps[0].zone == .sidebar && !plan.steps[0].label.isEmpty)
        for name in ["send","draft","script","press","run","appearance","open"] {
            precondition(AgentMCP.parse(action,["bundle":testBundle,"steps":[["op":name,"value":"test"]]]) == nil)
        }
        for bad in [["bundle":"../file"],["activate":1],["unexpected":true],["steps":[["op":"search","value":"x"]]]] as [[String:Any]] {
            precondition(AgentMCP.parse(action,arguments.merging(bad){_,new in new}) == nil)
        }
        let danger = AgentMCP.parse(action,["bundle":testBundle,"steps":[["op":"button","value":"删除"]]])!
        precondition((try? AgentMCP.plan(danger)) == nil)
        print("PASS: session routing, MCP grants, schemas and restricted actions")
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
        let chat = try JSONDecoder().decode(KeyApp.self,from:Data(#"{"name":"ChatGPT","id":"com.openai.codex","path":"/fake.app"}"#.utf8))
        var gestures = RemoteProfile()
        gestures.suggestHolds(app:nil)
        gestures.suggestNavigation([chat,app])
        let preset = gestures
        gestures.suggestNavigation([chat])
        precondition(gestures == preset && gestures.keyLayers.apps[app.id] == nil)
        for direction in [ButtonCode.up,.down] {
            let map = gestures.mapping(slot:direction.slot,key:direction,app:chat.id)
            precondition(map.tap == .action(direction) && map.hold == .repeatArrow(direction))
            precondition(map.double == .shortcut(Shortcut(key:48,control:true,shift:direction == .up)))
            precondition(gestures.mapping(slot:direction.slot,key:direction,app:nil).double == nil)
        }
        gestures.setBinding(.disabled,slot:ButtonCode.up.slot,trigger:.double,app:chat.id)
        gestures.setBinding(.action(.back),slot:ButtonCode.down.slot,trigger:.double,app:nil)
        gestures.setBinding(nil,slot:ButtonCode.down.slot,trigger:.double,app:chat.id)
        gestures.suggestNavigation([chat])
        precondition(gestures.mapping(slot:ButtonCode.up.slot,key:.up,app:chat.id).double == nil)
        precondition(gestures.mapping(slot:ButtonCode.down.slot,key:.down,app:chat.id).double == .action(.back))
        precondition(RemoteProfile.adjacentShortcut("com.google.Chrome",key:.down) == Shortcut(key:124,command:true,option:true))
        precondition(RemoteProfile.adjacentShortcut("com.tinyspeck.slackmacgap",key:.up) == Shortcut(key:126,option:true))
        precondition(RemoteProfile.adjacentShortcut(chat.id,key:.center) == nil)
        print("PASS: application double taps, stable holds, user overrides and disabled actions")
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
        let enter = Shortcut.recorded(keyCode:36,flags:[.command])
        precondition(enter.safe && enter.flags == .maskCommand && enter.title == "⌘回车")
        precondition(Shortcut.recorded(keyCode:76,flags:[.command,.numericPad]) == enter)
        precondition(!Shortcut(key:36).safe && !KeyStep.valid([.wait,.shortcut(enter)]))
        profile.setBinding(.shortcut(enter),slot:center,trigger:.double,app:app.id)
        let roundTrip = try JSONDecoder().decode(RemoteProfile.self,from:JSONEncoder().encode(profile))
        precondition(roundTrip.mapping(slot:center,key:.center,app:app.id).double == .shortcut(enter))
        let rows = ShortcutLayout.rows
        let keys = rows.flatMap { $0.flatMap(\.codes) } + ShortcutLayout.extra.map(\.0)
        precondition(rows.count == 5 && rows.allSatisfy { $0.reduce(CGFloat.zero) { $0+$1.width } == 15 })
        precondition(keys.sorted() == Shortcut.choices.map(\.0).sorted() && Set(keys).count == keys.count)
        print("PASS: five keyboard rows, all primary keys, scoped Command-Return persistence and sequence guards")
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
