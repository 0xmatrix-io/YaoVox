// SPDX-License-Identifier: GPL-3.0-only
// Opt in with YAO_TEST_MODEL=1. Uses synthetic speech only, never performs an action.
import Foundation

@main struct CommandServiceCheck {
    @MainActor static func main() async throws {
        guard MacWorkContact.available else {throw Notice("Model integration needs the local navigation module")}
        var setup = RemoteSetup()
        let env = ProcessInfo.processInfo.environment
        guard let url = env["YAO_MODEL_URL"],let id = env["YAO_MODEL_ID"],
              let api = CommandService.API(rawValue:env["YAO_MODEL_API"] ?? "chat") else {throw Notice("Missing test model settings")}
        let client = CommandClient(service:CommandService(address:url,api:api,model:id,noReasoning:env["YAO_MODEL_NO_REASONING"] == "1"))
        setup.computerMode = .local
        setup.modelPolicy = .first
        let cases:[(String,LocalNavigation.Action)] = [
            ("往上，呃反了反了，往下翻一页。",.page(1)),
            ("把我放到那个，能输关键词搜东西的地方。",.macWork(.init(bundle:nil,kind:.search,name:"搜索框"))),
            ("左边栏那个「报价」，啊，准确说是「报价归档」那一项。",.macWork(.init(bundle:nil,kind:.row,name:"报价归档"))),
            ("微信，苏小满。",.macWork(.init(bundle:ComposerSubmission.bundle,kind:.conversation,name:"苏小满")))
        ]
        let origin = "com.example.CommandServiceCheck"
        var failures = 0
        for (index,pair) in cases.enumerated() {
            do {
                let command = ScreenCommand(pair.0,choices:[],modelFirst:true)
                guard try ComputerRoute.select(command,origin:origin,mode:.local,setup:setup) == .model else {throw Notice("route")}
                let start = ProcessInfo.processInfo.systemUptime
                let intent = try await client.interpret(command.words,app:"预览")
                let ms = Int((ProcessInfo.processInfo.systemUptime-start)*1000)
                print("Service \(index+1) · \(intent.action) · \(ms) ms")
                let plan = try intent.checked(command,origin:origin) { $0 == "微信" ? ComposerSubmission.bundle : nil }
                guard plan.action == pair.1 else {throw Notice("unexpected action")}
            } catch {
                print("Model \(index+1) · \(error.localizedDescription)")
                failures += 1
            }
        }
        if env["YAO_TEST_TOOLBAR"] == "1" {
            var selected = client.service
            selected.shareToolbar = true
            let planner = CommandClient(service:selected)
            let tools = ["缩小","放大","隐藏侧边栏","查找"].enumerated().map {
                ToolbarHint(id:"T\($0.offset+1)",label:$0.element,type:"AXButton",selected:false)
            }
            for (phrase,id) in [("我想把眼前这页看得更大一点","T2"),("把左边占位置那块收起来","T3")] {
                let start = ProcessInfo.processInfo.systemUptime
                let result = try? await planner.interpret(phrase,app:"示例阅读器",toolbar:tools)
                let ms = Int((ProcessInfo.processInfo.systemUptime-start)*1000)
                let ok = result?.action == .control && result?.name == id
                print("Toolbar \(id) · match=\(ok) · \(ms) ms")
                if !ok {failures += 1}
            }
        }
        if failures > 0 {exit(1)}
        print("PASS: command model integration, validated navigation plans without executing any actions")
    }
}
