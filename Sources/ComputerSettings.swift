import SwiftUI
import ScreenCaptureKit
import UniformTypeIdentifiers

enum ComputerMode:String,CaseIterable {
    case local, codex, display, skydive
    var flexible:Bool { self == .display || self == .skydive }
    var title:String {
        switch self {
        case .local: "本机口令"
        case .codex: "Codex · 当前窗口"
        case .display: "Codex · 当前屏幕"
        case .skydive: "OpenSkydive"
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
            do { connection = try await CodexComputer(screen:mode.flexible,sky:mode == .skydive).run() }
            catch { if !Task.isCancelled { connection = error.localizedDescription } }
        }
    }

    var body:some View {
        VStack(alignment:.leading,spacing:11) {
            HStack {
                Label("电脑操作",systemImage:"desktopcomputer").font(.title2.bold())
                Spacer()
                if mode != .local && c.setup.navigationPolicy == .custom {
                    Button {
                        managing.toggle()
                    } label:{
                        Label(managing ? "返回说明" : "管理应用（\(c.setup.allowedApps.count)）…",systemImage:managing ? "chevron.left" : "hand.raised")
                    }
                }
            }
            Picker("操作方式",selection:$c.setup.computerMode) {
                ForEach(ComputerMode.allCases.filter { $0 != .skydive || CodexComputer.skyInstalled || mode == .skydive },id:\.self) { mode in Text(mode.title).tag(mode) }
            }.labelsHidden().pickerStyle(.segmented)
            if mode != .local {
                HStack(spacing:14) {
                    Label("全局授权",systemImage:"hand.raised").font(.headline)
                    Picker("全局授权",selection:$c.setup.navigationPolicy) {
                        ForEach(NavigationPolicy.allCases,id:\.self) { policy in Text(policy.title).tag(policy) }
                    }.labelsHidden().pickerStyle(.segmented).frame(width:270)
                    Spacer()
                    if mode.flexible {
                        Toggle("本机优先",isOn:$c.setup.localFirst).toggleStyle(.switch).controlSize(.small)
                    }
                }
            }
            if managing && mode != .local && c.setup.navigationPolicy == .custom {
                ApplicationPermissions(c:c)
            } else {
                overview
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
        case .always: "原生和 OpenSkydive 共用。普通应用的查看、点击和滚动默认允许，整屏上传和插件要求的单次访问仍会询问。"
        case .ask: "原生和 OpenSkydive 共用。每次操作时在浮窗选择「允许一次」或「取消」。"
        case .custom: "原生和 OpenSkydive 共用一份应用列表。未列出的应用会在操作时询问。"
        }
    }
    @ViewBuilder private var overview:some View {
            if mode == .local {
                Text("在 Mac 上查找有名称的按钮和链接，不截图，不使用 Codex 额度。")
                Text("可以说「点击搜索」「显示按钮」「下一页」或「打开下载文件夹」。").foregroundStyle(.secondary)
            } else {
                Text(accessHint).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                Divider()
                Text(mode == .skydive ? "OpenSkydive + Codex · 实验性" : "Codex 原生 Computer Use").font(.headline)
                Text(c.setup.prefersLocal ?
                     "直接打开应用、已支持的设置页或点击唯一的常用导航按钮。其余请求交给 Codex。" +
                     (mode == .skydive ? "OpenSkydive 只读目标窗口控件和文字，可在后台操作，完成后置前。" : "原生插件可跨应用操作。发送整屏截图前会询问。") :
                     mode == .skydive ? "可切到其他窗口。OpenSkydive 在后台读取目标窗口的控件和文字交给 Codex，按名称点击，完成后将原窗口置前。不传截图，不使用键盘。" : mode == .display ?
                     "默认直接操作目标应用，完成后将窗口带到前台。说「看看屏幕」时会提示发送整屏截图，可能包含消息和通知。" :
                     "会把本次口令交给 Codex。原生插件可读取目标应用的界面和截图，按要求操作当前窗口。请避开敏感内容。")
                    .fixedSize(horizontal:false,vertical:true)
                if mode == .display {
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
                    Text(connection.isEmpty ? (mode == .skydive ? "需要 Codex CLI 和内置 OpenSkydive" : "需要 Codex CLI 和桌面版 Computer Use 插件") : connection)
                        .lineLimit(2)
                    Spacer()
                    Button("检测连接") { test() }.disabled(checking)
                }
                Text("本机执行不使用 Codex 额度。检测连接不会发起模型任务。").font(.callout).foregroundStyle(.secondary)
            }
            Divider()
            Text("如何使用").font(.headline)
            let example = mode.flexible ? "打开系统设置，找到蓝牙" : "点击右上角的搜索按钮"
            let power = c.labelForAction(.power)
            let mic = c.labelForAction(.mic)
            let instructions = "按一下\(power)，20 秒内按住\(mic)说「\(example)」，然后松开。"
            Text(instructions)
            if mode == .local {
                Text("单独按语音键仍然听写。普通听写不触发电脑操作。").foregroundStyle(.secondary)
            }
            Spacer(minLength:0)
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
            Text("开启后，原生和 OpenSkydive 均可按口令访问该应用。原生可读取应用截图，OpenSkydive 仅读取目标窗口的控件和文字。")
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
