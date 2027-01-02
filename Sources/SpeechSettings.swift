import SwiftUI
import UniformTypeIdentifiers

struct SpeechSettings:View {
    @ObservedObject var c:Controller
    @State private var credential = ""
    @State private var pending:URL?
    @State private var vocab:URL?
    @State private var family = LocalModel.Family.sense
    @State private var showDictionary = false
    var body:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:15) {
                HStack {
                    Text("语音识别").font(.headline)
                    Spacer()
                    Text("当前使用 " + c.modelLabel).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                }
                Picker("听写方式",selection:Binding(get:{c.setup.recognizer},set:{c.selectEngine($0)})) {
                    Text("豆包流式 2.5").tag(SpeechEngine.doubao)
                    Text("SenseVoice Small").tag(SpeechEngine.sense)
                    Text("Apple 中文").tag(SpeechEngine.apple)
                    Text("自选模型").tag(SpeechEngine.custom).disabled(c.setup.localModel == nil)
                }.labelsHidden().pickerStyle(.segmented)
                if c.cloudSelected { cloud }
                else if c.setup.recognizer == .apple {
                    HStack {
                        Label(c.systemReady ? "Apple 中文已就绪" : "需要下载系统中文语音资源",systemImage:"waveform")
                        if !c.systemReady { Button(c.preparing ? "准备中…" : "准备中文语音") { c.prepare() }.disabled(c.preparing) }
                    }
                }
                if !c.cloudSelected || !c.senseInstalled { local }
                Divider()
                HStack {
                    if c.setup.selected.isMi {
                        Picker("收音",selection:$c.setup.current.systemMic) {
                            Text("遥控器话筒").tag(false)
                            Text("Mac 当前输入").tag(true)
                        }.frame(width:215).disabled(c.assignment(.mic) != .action(.mic))
                    } else { Text("Mac 当前输入").font(.headline) }
                    if c.usesSystemMic {
                        Picker("触发方式",selection:$c.setup.current.toggleMic) {
                            Text("按住说话").tag(false)
                            Text("按两次开关").tag(true)
                        }.labelsHidden().pickerStyle(.segmented)
                        Button("声音设置") { if let url = URL(string:"x-apple.systempreferences:com.apple.Sound-Settings.extension") { NSWorkspace.shared.open(url) } }
                    }
                }
                if !c.nativeMic {
                    Text("按键触发 Mac 当前输入设备。遥控器若提供系统麦克风，可到声音设置中选择。").font(.caption).foregroundStyle(.secondary)
                }
                if !c.cloudSelected || !c.nativeMic || c.setup.cloudStyle == .quick {
                    DisclosureGroup("个人纠错词表 · \(PersonalWords(c.setup.dictionary).entries.count) 条",isExpanded:$showDictionary) {
                        Text("每行一条，例如「遥生=遥声」。最多 150 条，仅在开启本机纠错时生效。").font(.caption)
                        TextEditor(text:$c.setup.dictionary).font(.body.monospaced()).frame(height:92)
                    }
                }
            }.padding(22).disabled(c.busy)
            if c.modelTask != nil && c.busy { Button("取消操作") { c.modelTask?.cancel() }.padding(.bottom,14) }
        }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
        .task { await c.detectModels() }
        .onChange(of:c.cloudSelected) { _,_ in credential = "" }
        .onDisappear { credential = "" }
    }
    private var cloud:some View {
        Group {
            HStack {
                Label(c.cloudConfigured ? "Key 已保存至本机钥匙串" : "豆包语音 API Key",systemImage:"key")
                Spacer()
                Link("火山引擎控制台",destination:URL(string:"https://console.volcengine.com/speech")!)
            }
            HStack {
                SecureField(c.cloudConfigured ? "更换 Key 时输入新密钥" : "粘贴豆包语音专用 Key",text:$credential)
                    .textFieldStyle(.roundedBorder).privacySensitive()
                Button(c.busy ? "处理中…" : "验证并保存") {
                    let key = credential; credential = ""
                    Task { await c.installSpeechKey(key) }
                }.disabled(!DoubaoProtocol.validKey(credential.trimmed) || !c.speechBudget.available)
            }
            if !c.cloudMessage.isEmpty { Text(c.cloudMessage).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
            Text(c.nativeMic ? "语音控制下，遥控器听写和电脑口令均发送到火山引擎。只有输入框听写使用智能整理，电脑口令使用转写原文。" : "可在此保存 Key。Mac 当前输入仅在本机识别，豆包需要支持直连语音的遥控器。")
                .font(.caption).foregroundStyle(.secondary)
            SpeechBudgetView(c:c)
            Picker("听写处理",selection:$c.setup.cloudStyle) {
                ForEach(CloudTextStyle.allCases,id:\.self) { style in Text(style.rawValue).tag(style) }
            }.pickerStyle(.segmented)
        }
    }
    private var local:some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Label("推荐 · SenseVoice Small",systemImage:"internaldrive")
                Spacer()
                if c.senseInstalled {
                    Label("已安装",systemImage:"checkmark.circle.fill").foregroundStyle(.green)
                } else { Button("一键下载 · 约 240 MB") { c.installModel() }.buttonStyle(.borderedProminent) }
            }
            if !c.modelStatus.isEmpty { Text(c.modelStatus).font(.callout).foregroundStyle(.secondary).textSelection(.enabled) }
            if !c.cloudSelected {
                Text("自动检查内置模型、模型目录和上次所选位置。识别在本机完成，无需 Key。").foregroundStyle(.secondary).font(.caption)
                ForEach(c.detectedModels) { item in
                    HStack {
                        Text(item.title).lineLimit(1).help(item.model.path)
                        Spacer()
                        Button(c.setup.localModel == item && c.chosen == .custom ? "重新验证" : "验证并使用") { c.installModel(item) }
                    }
                }
                HStack {
                    Button("重新检测") { Task { await c.detectModels() } }
                    Button("打开模型目录") {
                        do {
                            try FileManager.default.createDirectory(at:LocalModel.folder,withIntermediateDirectories:true)
                            NSWorkspace.shared.open(LocalModel.folder)
                        } catch { c.modelStatus = "无法创建模型目录" }
                    }
                    Spacer()
                    Button("手动选择模型…") { chooseModel() }
                }
                Text("可用可信来源的 sherpa-onnx 离线 SenseVoice 或 Paraformer，需配套 tokens.txt。原文件请保留在原位置。").font(.caption).foregroundStyle(.secondary)
                if let pending {
                    Text(pending.lastPathComponent).lineLimit(1)
                    HStack {
                        Picker("模型类型",selection:$family) { ForEach(LocalModel.Family.allCases,id:\.self) { k in Text(k.rawValue).tag(k) } }
                        Button(vocab?.lastPathComponent ?? "选择词表…") { vocab = pick(ext:"txt") ?? vocab }
                        Button("验证并使用") {
                            if let vocab { c.installModel(LocalModel(model:pending,tokens:vocab,family:family)) }
                        }.disabled(vocab == nil)
                    }
                }
            }
        }
    }
    private func pick(ext:String) -> URL? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension:ext) ?? .data]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = ext == "txt" ? "选择词表" : "选择模型"
        return panel.runModal() == .OK ? panel.url : nil
    }
    private func chooseModel() {
        guard let file = pick(ext:"onnx") else { return }
        pending = file
        vocab = LocalModel.tokenFile(for:file)
        let guess = LocalModel.identify(file)
        family = guess ?? .sense
        c.modelStatus = guess.map { "识别为 " + $0.rawValue + "，请核对词表" } ?? "未能识别类型，请手动选择"
    }
}
