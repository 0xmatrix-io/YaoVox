// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

extension Controller {
    /// In the current conversation the host decides what an instruction means.
    /// In particular "打开…" and "发送…" cannot turn into a second local task.
    static func sessionAction(_ words:String,edited:String?,polish:Bool) -> MacAction {
        if let edited,let smart = DictationRoute.smart(original:words,edited:edited) {return smart}
        let action = DictationRoute.classify(words,editing:true,polish:polish)
        switch action {
        case .type,.cancel,.undo:return action
        default:return .type(words)
        }
    }
}

struct AgentAccessSettings:View {
    @ObservedObject var c:Controller
    @State private var copied = false
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Label("当前会话",systemImage:"bubble.left.and.text.bubble.right").font(.headline)
                Spacer()
                Toggle("自动定位当前会话",isOn:Binding(get:{c.setup.focusAgentSession == true},set:{
                    c.setup.focusAgentSession = $0
                    c.saveSetup()
                })).labelsHidden().toggleStyle(.switch)
            }
            Text("在 Codex、Claude 或其他 Agent 中按住话筒，松开写入当前对话，\(c.confirmKeyName)发送。未自动聚焦时，请先点击输入框。")
                .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            HStack {
                Label("遥声原生控制 · MCP",systemImage:"point.3.connected.trianglepath.dotted").font(.headline)
                Spacer()
                Button(copied ? "已复制" : "复制配置") {
                    guard let path = Bundle.main.executablePath,
                          let data = try? JSONSerialization.data(withJSONObject:["mcpServers":["yaovox":["command":path,"args":["--mcp"]] as [String:Any]]],options:[.prettyPrinted,.withoutEscapingSlashes]) else {return}
                    NSPasteboard.general.clearContents()
                    copied = NSPasteboard.general.setString(String(decoding:data,as:UTF8.self),forType:.string)
                }
                Toggle("启用遥声原生控制 MCP",isOn:Binding(get:{c.setup.mcpEnabled == true},set:{c.setMCP($0)}))
                    .labelsHidden().toggleStyle(.switch)
            }
            Text("Agent 自行选择遥声或自带的电脑操作。遥声可返回前台应用标识和控件数量，按下方权限导航、聚焦，不传截图或正文。")
                .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            if !c.mcpError.isEmpty {Text(c.mcpError).foregroundStyle(.red)}
            if c.setup.mcpEnabled == true && (c.setup.computerMode != .local || c.setup.navigationPolicy == .ask) {
                Text("导航需要本机执行方式和已授权的应用。").foregroundStyle(.secondary)
            }
        }.padding(.vertical,4)
    }
}
