import SwiftUI
import ScreenCaptureKit
import UniformTypeIdentifiers

enum ComputerMode:String,CaseIterable {
    case local, codex, display
    var flexible:Bool { self == .display }
    var title:String {
        switch self {
        case .local: "仅本机"
        case .codex: "Codex · 当前窗口"
        case .display: "Codex · 当前屏幕"
        }
    }
}

struct ComputerSettings:View {
    @ObservedObject var c:Controller
    @State private var connection = ""
    @State private var checking = false
    @State private var probe:Task<Void,Never>?
    @State private var captureReady = false
    @State private var managing = false
    @Environment(\.openURL) private var openURL
    private var mode:ComputerMode { c.setup.computerMode }
    private func test() {
        guard !checking else { return }
        checking = true
        connection = "正在检测登录和插件…"
        probe = Task {
            defer { checking = false }
            do { connection = try await CodexComputer(screen:mode.flexible).run() }
            catch { if !Task.isCancelled { connection = error.localizedDescription } }
        }
    }

    private enum Choice:CaseIterable {
        case tools, model, fallback, local, automatic, window, screen
        var title:String {
            switch self {
            case .automatic: "自动 · 可用 Codex"
            case .tools: "模型直接操作"
            case .model: "模型优先"
            case .fallback: "本机优先 · 模型"
            case .local: "仅本机"
            case .window: "Codex · 当前窗口"
            case .screen: "Codex · 当前屏幕"
            }
        }
    }
    private var choice:Binding<Choice> {
        Binding(get:{
            switch mode {
            case .display: c.setup.localFirst ? .automatic : .screen
            case .local: c.setup.modelPolicy == .tools ? .tools : c.setup.modelPolicy == .first ? .model : c.setup.usesModel ? .fallback : .local
            case .codex: .window
            }
        },set:{ new in
            probe?.cancel()
            connection = ""
            c.setup.modelPolicy = new == .tools ? .tools : new == .model ? .first : new == .fallback ? .fallback : .off
            switch new {
            case .automatic,.screen:
                c.setup.localFirst = new == .automatic
                c.setup.computerMode = .display
            case .window: c.setup.computerMode = .codex
            case .local,.model,.fallback,.tools: c.setup.computerMode = .local
            }
            c.saveSetup()
        })
    }
    private var explanation:String {
        let local = c.setup.useMacWork ? "优先在本机找会话、选列表项和点按钮。" : "常用操作优先在本机完成。"
        switch choice.wrappedValue {
        case .tools: return "模型听取分段口令，直接调用本机工具。每步核对当前窗口，发消息前按中键确认。无需 Codex。"
        case .model: return "明确的系统页面和界面操作在本机直达。其余口令由模型结合应用名理解，本机核对后执行。"
        case .fallback: return "本机无法解析时，才向模型服务发送口令文字和应用名。未找到目标或重名时停止。"
        case .automatic: return local + "复杂任务交给 Codex，发送整屏截图前会询问。"
        case .local: return c.setup.useMacWork ? "说出应用和目标，或直接说当前窗口里的选项。本机核对后执行，不调用 Codex。" : "电脑操作只在本机执行。"
        case .window: return "让 Codex 查看当前窗口并点击一个按钮。"
        case .screen: return "让 Codex 跨应用操作，发送整屏截图前会询问。"
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Label("电脑操作",systemImage:"desktopcomputer").font(.title2.bold())
                Spacer()
                if managing {
                    Button("返回") { managing = false }
                } else {
                    Picker("执行方式",selection:choice) {
                        ForEach(Choice.allCases.filter { MacWorkContact.available || ![.tools,.model,.fallback].contains($0) },id:\.self) { option in Text(option.title).tag(option) }
                    }.fixedSize().disabled(checking)
                }
            }
            if managing && c.setup.navigationPolicy == .custom {
                ApplicationPermissions(c:c)
            } else {
                ScrollView {
                    VStack(alignment:.leading,spacing:16) {
                        Text(explanation).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                        AgentAccessSettings(c:c)
                        Divider()
                        if c.setup.usesModel {
                            CommandServiceSettings(c:c)
                        }
                        Divider()
                        VStack(alignment:.leading,spacing:10) {
                            Text("按一下\(c.labelForAction(.power))，再按住\(c.labelForAction(.mic))说话。").font(.headline)
                            if c.nativeMic && !c.remote.holdOnly {
                                Text("双击语音键连续说，再按一次结束。返回键取消。").foregroundStyle(.secondary)
                            }
                            if c.setup.useMacWork {
                                Label("微信，小王",systemImage:"person.crop.circle")
                                Label("侧边栏那个项目计划",systemImage:"sidebar.left")
                                Label("光标放到搜索框",systemImage:"magnifyingglass")
                            } else {
                                Label("点击搜索按钮",systemImage:"magnifyingglass")
                            }
                            Text(c.chosen == .doubao ? "单独按住语音键可以听写。听写和电脑口令均使用豆包。" :
                                 "单独按住语音键可以听写。").font(.callout).foregroundStyle(.secondary)
                        }
                        if mode != .local || c.setup.useMacWork {
                            Divider()
                            HStack {
                                Text("应用访问").font(.headline)
                                Spacer()
                                if c.setup.navigationPolicy == .custom {
                                    Button("管理应用…") { managing = true }
                                }
                                Picker("应用访问",selection:$c.setup.navigationPolicy) {
                                    ForEach(NavigationPolicy.allCases,id:\.self) { policy in Text(policy.title).tag(policy) }
                                }.labelsHidden().fixedSize()
                            }
                            Text(accessHint).font(.callout).foregroundStyle(.secondary)
                        }
                        if mode != .local {
                            Divider()
                            DisclosureGroup("高级设置") {
                                VStack(alignment:.leading,spacing:14) { advanced }
                                    .frame(maxWidth:.infinity,alignment:.leading).padding(.top,12)
                            }
                        }
                    }.padding(.vertical,4).padding(.trailing,6).frame(maxWidth:.infinity,alignment:.leading)
                }
            }
        }.padding(22).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
        .onAppear { if mode == .display { captureReady = CGPreflightScreenCaptureAccess() } }
        .onChange(of:mode) { _,new in
            if new == .local { managing = false }
            if new == .display { captureReady = CGPreflightScreenCaptureAccess() }
            probe?.cancel(); connection = ""
        }
        .onChange(of:c.setup.navigationPolicy) { _,new in
            managing = new == .custom
            c.live.navigationConsent = NavigationConsent()
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for:NSWorkspace.didActivateApplicationNotification)) { _ in
            if mode == .display { captureReady = CGPreflightScreenCaptureAccess() }
        }
        .onDisappear { probe?.cancel() }
    }
    private var accessHint:String {
        switch c.setup.navigationPolicy {
        case .always: mode == .local ? "允许在普通应用中查找和选择项目。密码框和终端除外。" : "普通应用的查看、点击和滚动默认允许，整屏上传和插件要求的单次访问仍会询问。"
        case .ask: "每次操作时在浮窗选择「允许一次」或「取消」。"
        case .custom: "未列出的应用会在操作时询问。"
        }
    }
    @ViewBuilder private var advanced:some View {
            if mode == .display {
                    if DiveSkyNavigation.available && c.setup.prefersLocal {
                        HStack(spacing:18) {
                            Toggle("DiveSky 连续导航",isOn:$c.setup.useDiveSky)
                                .help("在同一窗口说「向下两次，再向右，最后点击预览」。说「本机连按」开头，未匹配也不交给 Codex。")
                            #if canImport(DiveSkyVision)
                            Toggle("DiveSky 本机看屏",isOn:$c.setup.useVision)
                                .disabled(!LocalVision.installed && !c.setup.useVision)
                                .help("Qwen3-VL 2B 只看当前窗口。用「本机看屏」开头，或说「找价格最低的商品并预览」。失败时不转给 Codex。")
                            Text(LocalVision.installed ? "Qwen3-VL 2B · 当前窗口" : "需安装本机视觉组件")
                                .foregroundStyle(.secondary).font(.callout)
                            #endif
                        }.toggleStyle(.switch).controlSize(.small)
                    }
                    HStack {
                        Label(captureReady ? "屏幕录制权限已开启" : "授权后可补充整屏截图",systemImage:"rectangle.dashed")
                        Spacer()
                        if !captureReady {
                            Button("允许屏幕录制…") {
                                captureReady = CGRequestScreenCaptureAccess()
                                if !captureReady, let url = URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") { openURL(url) }
                            }
                        }
                    }
                }
                HStack {
                    if checking { ProgressView().controlSize(.small) }
                    Text(connection.isEmpty ? "需要 Codex CLI 和桌面版 Computer Use 插件" : connection)
                        .lineLimit(2)
                    Spacer()
                    Button("检测连接") { test() }.disabled(checking)
                }
                HStack {
                    if mode.flexible {
                        Toggle("Codex 后台预热",isOn:$c.setup.prewarmCodex).toggleStyle(.switch).controlSize(.small)
                            .help("遥控器就绪时预连接，空闲 5 分钟后释放。预热不读取屏幕、不提交口令。")
                    }
                    Text(mode.flexible ? "预热和检测只连接工具，不提交模型任务。" : "检测连接不会发起模型任务。")
                        .font(.callout).foregroundStyle(.secondary)
                }
    }
}

private struct ApplicationPermissions:View {
    typealias App = NavigationConsent.App
    @ObservedObject var c:Controller
    @State private var apps:[App] = []
    @State private var unavailable = Set<App>()
    @State private var note = ""
    private func refresh() {
        var seen = Set<App>()
        var rows = [App]()
        func add(_ app:App?) {
            if let app, seen.insert(app).inserted { rows.append(app) }
        }
        for item in c.setup.allowedApps.sorted(by:{ $0.name < $1.name }) { add(item) }
        for id in ["com.apple.systempreferences","com.apple.finder"] { add(App.installed(id)) }
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            if let id = app.bundleIdentifier { add(App.installed(id)) }
        }
        for item in apps { add(item) }
        unavailable = Set(rows.filter { App.installed($0.bundle) != $0 })
        apps = rows
    }
    private func addOther() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath:"/Applications")
        panel.prompt = "加入列表"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let id = Bundle(url:url)?.bundleIdentifier, let app = App.installed(id),
              app.path == url.resolvingSymlinksInPath().path else {
            note = "此应用不支持预先授权，或存在多个安装位置。"
            return
        }
        apps.removeAll { $0 == app }
        apps.insert(app,at:0)
        unavailable.remove(app)
        note = ""
    }
    private func allowed(_ app:App) -> Binding<Bool> {
        Binding(get:{ c.setup.allowedApps.contains(app) },set:{ value in
            guard !value || App.installed(app.bundle) == app else { refresh(); return }
            c.setup.setNavigation(app,enabled:value)
            c.saveSetup()
            note = ""
        })
    }
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Text("共用应用列表").font(.headline)
                Spacer()
                Button("添加其他应用…") { addOther() }
            }
            Text("开启后，原生 Computer Use 可按口令读取该应用的界面和截图，执行导航操作。")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            if !note.isEmpty { Text(note).foregroundStyle(.orange).font(.callout) }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing:0) {
                        ForEach(apps,id:\.self) { app in
                            HStack(spacing:12) {
                                Image(nsImage:NSWorkspace.shared.icon(forFile:app.path)).resizable().frame(width:30,height:30)
                                VStack(alignment:.leading,spacing:3) {
                                    Text(app.name).fontWeight(.medium).lineLimit(1)
                                    Text(unavailable.contains(app) ? "安装位置已变，请关闭并重新添加" : app.bundle)
                                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer()
                                Toggle(app.name,isOn:allowed(app)).labelsHidden().toggleStyle(.switch)
                                    .disabled(unavailable.contains(app) && !c.setup.allowedApps.contains(app))
                            }.help(app.path).padding(.vertical,8).padding(.horizontal,12).id(app)
                            Divider()
                        }
                    }
                }
                .onChange(of:apps.first) { _,item in if let item { proxy.scrollTo(item,anchor:.top) } }
                .background(.background,in:RoundedRectangle(cornerRadius:10))
            }
            Text("列表保存在这台 Mac 上。关闭后恢复逐次询问，切换授权方式不会清空列表。")
                .font(.caption).foregroundStyle(.secondary)
        }.onAppear { refresh() }
    }
}

extension LiveFocus {
    /// One still of the display containing the window's center. Exclude our own HUD.
    func displayPNG() async throws -> Data {
        try checkWindow()
        guard CGPreflightScreenCaptureAccess() else { throw Notice("请先在电脑操作设置中允许屏幕录制") }
        let windows = try await SCShareableContent.excludingDesktopWindows(false,onScreenWindowsOnly:true)
        try Task.checkCancellation()
        try checkWindow()
        guard let frame = WindowSwitch.normalFrame(window),
              let screen = windows.displays.first(where:{ $0.frame.contains(CGPoint(x:frame.midX,y:frame.midY)) }) else {
            throw Notice("无法定位当前显示器，未上传画面")
        }
        let omitted = windows.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        let filter = SCContentFilter(display:screen,excludingApplications:omitted,exceptingWindows:[])
        let config = SCStreamConfiguration()
        let ratio = min(1,1600 / max(screen.frame.width,screen.frame.height))
        config.width = Int(screen.frame.width * ratio)
        config.height = Int(screen.frame.height * ratio)
        config.showsCursor = false
        let image = try await SCScreenshotManager.captureImage(contentFilter:filter,configuration:config)
        try checkWindow()
        guard let current = WindowSwitch.normalFrame(window), WindowSwitch.matches(frame,current),
              let data = NSBitmapImageRep(cgImage:image).representation(using:.png,properties:[:]) else {
            throw Notice("窗口变化或截图失败，未上传画面")
        }
        return data
    }
}
