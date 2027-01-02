// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import Security
#if canImport(DiveSkyVision)
import DiveSkyVision
#endif

enum LocalVision {
    static var directory:URL {
        URL.applicationSupportDirectory.appending(path:"YaoVox/DiveSky",directoryHint:.isDirectory)
    }
    static var binary:URL { directory.appending(path:"ollama/ollama") }
    static var installed:Bool {
        #if canImport(DiveSkyVision)
        let manifest = directory.appending(path:"models/manifests/registry.ollama.ai/library/qwen3-vl/2b")
        return FileManager.default.isExecutableFile(atPath:binary.path) && FileManager.default.isReadableFile(atPath:manifest.path)
        #else
        return false
        #endif
    }
    static func explicit(_ speech:String) -> String? {
        guard let range = speech.range(of:#"^\s*(?:本\s*[机機]\s*看\s*[屏螢]|dive\s*sky)[，,、：:。\s]*"#,
                                       options:[.regularExpression,.caseInsensitive]) else {return nil}
        return String(speech[range.upperBound...]).trimmed
    }
    // Match the complete request. Screen references and superlatives can
    // also occur in exports, edits or cross-app workflows.
    private static let observations:[NSRegularExpression] = {
        let lead = "(?:麻烦你帮我|麻烦帮我|请你帮我|请帮我|帮我|麻烦你|请你|请)?"
        let surface = "(?:当前窗口|这个窗口|当前页面|这个页面|当前列表|这个列表|屏幕|荧幕|当前画面|画面|这张图(?:片)?|这张照片|这张截图|这幅图|这张表格?)(?:上面|里面|里|上|中)?"
        let item = "(?:文字|文本|内容|图片|图标|按钮|链接|选项|商品|产品|物品|价格|金额|数字|数据|错误|提示|信息|窗口|应用|菜单|控件|标题|文字内容|错误信息|报错信息)"
        let read = "(?:看一下|看一看|看看|读一下|读出|读一读|读取|念一下|念出|识别一下|识别|描述一下|描述|说一下|告诉我)"
        let price = "(?:价格最低|价格最高|最便宜|最贵|最低价|最高价|价格最便宜|金额最大|金额最小|最小值|最大值|最低的价格|最低价格|最高价格)"
        let product = "(?:商品|产品|样品|物品|一件|一个|一款|一项|项)"
        let button = "(?:搜索|查找|帮助|展开|显示更多|预览|详情|查看详情|下一页|上一页|设置|首页|侧边栏)"
        let place = "(?:在?" + surface + "的?)?"
        let patterns = [
            read + surface + "(?:的?" + item + ")?",
            read + "(?:这段文字|这张图片|这个图标|图里的文字)",
            read + "?" + surface + "(?:的?" + item + ")?(?:显示|写着|写的|写了|写的是|都有|有|是|显示的|显示的是)?(?:哪些|什么|多少|几个|几件|多少钱|多少个|多少件)" + item + "?(?:呢|吗)?",
            read + "?" + place + "(?:哪(?:个|件|款|一件|一个|一款)" + product + "?" + price + "|" + price + "的?" + product + "?(?:是多少|是多少元|是多少钱|是哪一件|是哪一个|是哪个|是哪件|是哪款|是什么|在哪|在哪里))(?:呢)?",
            place + "(?:找|找一下|找出|找到|查找|看一下|看看|告诉我)" + place + price + "的?" + product + "?",
            place + "(?:找一下|找|找到|找出|查找|看看|告诉我|点一下|点击|点开|选择)" + place + button + "(?:按钮|图标|选项)?(?:在哪|在哪里)?",
            place + button + "(?:按钮|图标|选项)?(?:在哪|在哪里|在哪儿|在什么位置)",
            "(?:whatisthe|whichisthe|findthe|find)?(?:cheapest|lowestprice)(?:product|item)?",
            "(?:whatson|read|describe)(?:this|the|my)(?:screen|window|page|picture|image)"
        ]
        return patterns.map {try! NSRegularExpression(pattern:"^" + lead + $0 + "$")}
    }()
    static func automatic(_ speech:String) -> Bool {
        guard (1...100).contains(speech.count), !speech.contains(where:\.isNewline) else {return false}
        if VisionPrice.order(speech) != nil {return true}
        let text = WindowCommand.name(speech)
        let range = NSRange(text.startIndex...,in:text)
        return observations.contains {$0.firstMatch(in:text,range:range) != nil}
    }
    static func permitsButton(_ label:String,goal:String) -> Bool {
        let text = WindowCommand.name(label)
        let requested = WindowCommand.name(goal)
        return ["预览","preview","展开","显示更多","搜索","查找","帮助","详情","查看详情","下一页","上一页","showmore","search","details","help"].contains {
            text.hasPrefix($0) && requested.contains($0)
        }
    }
}

#if canImport(DiveSkyVision)
/// One private Ollama instance per command. Read its kernel-assigned port
/// from its own stderr. Never use a pre-existing server or its cloud settings.
@MainActor final class VisionServer {
    private let child = Process()
    private let pipe = Pipe()
    private var pending = ""
    private var port:UInt16?
    private var active = false
    private var observer: NSObjectProtocol?
    private func receive(_ part:String) {
        guard active, port == nil else { return }
        pending = String((pending + part).suffix(8192))
        if let match = pending.firstMatch(of:/Listening on 127\.0\.0\.1:(\d{4,5})\s/),
           let value = UInt16(match.1), value > 1024 {port = value}
    }
    func start() async throws -> UInt16 {
        guard LocalVision.installed else {throw Notice("请先安装 DiveSky 本机视觉组件")}
        let path = LocalVision.binary
        var code:SecStaticCode?, requirement:SecRequirement?
        let identity = #"anchor apple generic and identifier "ai.ollama.ollama" and certificate leaf[subject.OU] = "3MU9H2V9Y9""#
        guard SecStaticCodeCreateWithPath(path as CFURL,[],&code) == errSecSuccess, let code,
              SecRequirementCreateWithString(identity as CFString,[],&requirement) == errSecSuccess, let requirement,
              SecStaticCodeCheckValidity(code,[],requirement) == errSecSuccess else {
            throw Notice("无法核实本机 Ollama 签名")
        }
        let root = LocalVision.directory
        child.executableURL = path
        child.arguments = ["serve"]
        child.currentDirectoryURL = root
        child.environment = ["HOME":root.path,"PATH":"/usr/bin:/bin:/usr/sbin:/sbin",
                             "OLLAMA_HOST":"127.0.0.1:0","OLLAMA_NO_CLOUD":"1","OLLAMA_NOPRUNE":"1",
                             "OLLAMA_MODELS":root.appending(path:"models").path,
                             "OLLAMA_NUM_PARALLEL":"1","OLLAMA_KEEP_ALIVE":"1m"]
        child.standardOutput = FileHandle.nullDevice
        child.standardInput = FileHandle.nullDevice
        child.standardError = pipe
        active = true
        pipe.fileHandleForReading.readabilityHandler = { [weak self] file in
            let data = file.availableData
            guard !data.isEmpty else { file.readabilityHandler = nil; return }
            let text = String(decoding:data,as:UTF8.self)
            Task { @MainActor in self?.receive(text) }
        }
        try child.run()
        observer = NotificationCenter.default.addObserver(forName:NSApplication.willTerminateNotification,object:nil,queue:.main) { [weak child] _ in
            if let child,child.isRunning {child.terminate()}
        }
        for _ in 0..<200 {
            try Task.checkCancellation()
            guard child.isRunning else { break }
            if let port {return port}
            try await Task.sleep(for:.milliseconds(50))
        }
        throw Notice("本机视觉服务未就绪，未上传截图")
    }
    func validate() throws {
        guard active,child.isRunning else {throw Notice("本机视觉服务已关闭")}
    }
    func stop() {
        active = false
        if let observer { NotificationCenter.default.removeObserver(observer) }
        if child.isRunning {child.terminate()}
        pipe.fileHandleForReading.readabilityHandler = nil
    }
}
#endif

extension Controller {
    /// Run the upstream visual planner on the original foreground window.
    /// A refusal or lost window is terminal, even before the first action.
    func runVision(_ goal:String,origin:LiveFocus,validate:@escaping @MainActor () throws -> Void) async throws -> String {
        #if canImport(DiveSkyVision)
        guard CGPreflightScreenCaptureAccess() else {throw Notice("请先开启屏幕录制权限，未执行看屏")}
        guard WindowCommand.safeComputerTarget(goal,spoken:goal,multipleSteps:true) else {
            throw Notice("本机看屏只支持查看与导航")
        }
        let title = Desktop.get(origin.window,kAXTitleAttribute) as? String
        let server = VisionServer()
        defer {server.stop()}
        let start = ProcessInfo.processInfo.systemUptime
        let order = VisionPrice.order(goal)
        let preview = WindowCommand.name(goal).contains("预览")
        var chosen:VisionPrice?, windowID:CGWindowID?
        var performed = 0
        func check() throws {
            try Task.checkCancellation()
            try validate()
            try origin.checkWindow()
            try server.validate()
            guard ProcessInfo.processInfo.systemUptime-start < 65,
                  (Desktop.get(origin.window,kAXTitleAttribute) as? String) == title,
                  CGPreflightScreenCaptureAccess() else {throw LiveFocus.changed}
        }
        func read() async throws -> [VisionPrice.Line] {
            try check()
            let (id,blocks) = try await YaoDive.read(origin.app,title:title)
            try check()
            if let windowID, windowID != id {throw LiveFocus.changed}
            windowID = id
            return blocks.map {VisionPrice.Line(text:$0.value,x:$0.box.midX,y:$0.box.midY)}
        }
        try origin.checkWindow()
        try validate()
        let port = try await server.start()
        let result = try await YaoDive.run(goal,in:origin.app,port:port,stopAfterAction:order != nil,validate:check) { proposal in
            try check()
            switch proposal {
            case .button(let label):
                guard WindowCommand.safeComputerTarget(label,spoken:label) else {
                    throw Notice("未通过按钮安全检查，已停止")
                }
                if let order {
                    let lines = try await read()
                    guard let match = VisionPrice.selected(lines,order:order),
                          match.control == WindowCommand.name(label), !match.confirmed(lines) else {
                        throw Notice("价格、商品名或预览按钮无法一致核对，未点击")
                    }
                    chosen = match
                } else if !LocalVision.permitsButton(label,goal:goal) {
                    throw Notice("当前画面无法核实目标按钮，未点击")
                }
            case .arrow,.scroll:
                guard !preview,origin.field == nil,LiveFocus.focusedField(AXUIElementCreateApplication(origin.app.processIdentifier)) == nil,
                      ["滚动","翻页","下翻","上翻","向上","向下","向左","向右"].contains(where:goal.contains)
                else {throw Notice("口令中没有可核实的方向操作")}
            case .point:
                throw Notice("只识别到坐标，未找到可核实的按钮，已停止")
            }
            try check()
            performed += 1
            return true
        }
        try check()
        if let chosen {
            for _ in 0..<3 {
                try await Task.sleep(for:.milliseconds(115))
                let lines = try await read()
                if chosen.confirmed(lines) {
                    return "DiveSky · 已核对预览 " + chosen.product + String(format:" ¥%.2f",Double(chosen.cents)/100)
                }
            }
            throw Notice("已按预览，无法核对结果，不会重复点击")
        }
        if order != nil {throw Notice("无法核对商品和价格，未点击预览")}
        switch result {
        case .finished(let count) where count > 0: return "DiveSky · 已执行 " + String(count) + " 步，请核对结果"
        case .answer(let text) where performed == 0 && !preview: return "DiveSky · " + text
        case .question(let text): throw Notice("DiveSky · " + text)
        case .limit: throw Notice("已达 8 步上限，操作已停止")
        default: throw Notice(performed > 0 ? "已操作，请核对画面，不会重复点击" : "未能定位目标，未操作")
        }
        #else
        throw Notice("当前构建未包含 DiveSky 本机视觉组件")
        #endif
    }
}
