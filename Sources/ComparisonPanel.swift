import SwiftUI

struct ComparisonPanel:View {
    @ObservedObject var c:Controller
    @State private var credential = ""
    private var hasResults:Bool { !c.comparison.isEmpty }
    private var isListening:Bool { !c.recording.isEmpty }
    private var hasReference:Bool { !c.referenceText.normalized.isEmpty }
    private var summary:String? {
        guard !c.incompleteComparison, !c.busy,
              let a = c.comparison[c.comparisonPair[0]],let b = c.comparison[.sense],
              a.succeeded,b.succeeded else { return nil }
        let name = "豆包"
        let difference = abs(a.elapsed-b.elapsed)
        var text = difference < 0.01 ? "用时相近" :
            (a.elapsed < b.elapsed ? name : "SenseVoice") + String(format:" 快 %.2f 秒",difference)
        if let x = SpeechComparison.distance(c.referenceText,a.text),
           let y = SpeechComparison.distance(c.referenceText,b.text) {
            text += x == y ? "  ·  两边各差 \(x) 字" :
                "  ·  " + (x < y ? name : "SenseVoice") + " 少错 \(abs(x-y)) 字"
        }
        return text
    }
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            Text("豆包 2.5 与 SenseVoice Small").font(.headline)
            if !c.locked && !c.cloudArmed {
                HStack {
                    SecureField("粘贴豆包语音 API Key",text:$credential)
                        .textFieldStyle(.roundedBorder).privacySensitive()
                        .onSubmit { arm() }
                    Button("仅测一次") { arm() }
                        .buttonStyle(.borderedProminent)
                        .disabled(!DoubaoProtocol.validKey(credential.trimmed) || !c.nativeMic || !c.speechBudget.available)
                }
                if let reason = c.speechBudget.stopReason() {
                    Text(reason).font(.caption).foregroundStyle(.orange)
                } else if !hasResults {
                    Text(c.nativeMic ? "只上传下一段遥控器录音给火山引擎，按量计费。密钥不保存。" : "请在按键设置中选用遥控器麦克风")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            HStack {
                Text(c.checkingCloud ? "验证豆包 2.5 权限…" : isListening ? "收音中 · 豆包流式传输" :
                        c.busy ? "等待最终结果" : c.cloudArmed ? "已就绪 · 按住遥控器话筒" :
                        hasResults ? "识别原文" : "同一段录音，比较两份原文")
                    .font(.headline)
                Spacer()
                if isListening || c.busy || c.cloudArmed {
                    Button("取消") { c.stopComparison() }
                } else if hasResults {
                    Button("清除") { c.resetComparison(); c.referenceText = ""; credential = ""; c.status = "已清除对比结果" }
                }
            }
            if isListening {
                if c.recording == "遥控器" { ProgressView(value:c.peak) }
                Text(c.activity).font(.callout).foregroundStyle(.secondary)
            } else {
                Text(c.comparisonNote.isEmpty ? (c.cloudArmed ? "下一段音频将发送给火山引擎。按返回可取消。" : "从松手开始计时，跳过校对，不写入其他应用。") :
                        c.comparisonNote + " · 松手到出字 · 未经校对")
                    .font(.callout).foregroundStyle(c.incompleteComparison ? Color.orange : .secondary)
            }
            HStack {
                Text("参考原文").font(.headline)
                Spacer()
                Button("用示例") { c.referenceText = SpeechComparison.sample }.disabled(c.locked)
                if hasReference { Button("自由说") { c.referenceText = "" }.disabled(c.locked) }
            }
            TextField("可选，填入实际说的内容，或点「用示例」照读",text:$c.referenceText,axis:.vertical)
                .font(.system(size:15)).lineLimit(1...3).textFieldStyle(.roundedBorder)
                .disabled(c.locked)
                .onChange(of:c.referenceText) { _,value in if value.count > 512 { c.referenceText = String(value.prefix(512)) } }
            ForEach(c.comparisonPair,id:\.self) { engine in result(engine) }
            if let summary {
                Text(summary).fontWeight(.semibold).foregroundStyle(.blue)
            } else {
                Text(hasReference ? "按原文比较错字、漏字和多字，忽略标点与空格" : "填入参考原文后可比较错字、漏字和多字")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
            .onDisappear { credential = ""; c.disarmCloud() }
    }
    private func arm() {
        c.armCloud(credential)
        if c.checkingCloud { credential = "" }
    }
    private func result(_ engine:SpeechEngine) -> some View {
        let value = c.comparison[engine]
        return VStack(alignment:.leading,spacing:6) {
            HStack(spacing:7) {
                Text(engine.rawValue).font(.headline)
                if let value, value.succeeded {
                    Text(String(format:"%.2f 秒",value.elapsed)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    if !c.incompleteComparison, let n = SpeechComparison.distance(c.referenceText,value.text) {
                        Text("差 \(n) 字").font(.caption.bold()).foregroundStyle(n == 0 ? Color.green : .primary)
                    }
                } else if c.busy && !c.checkingCloud && value == nil { ProgressView().controlSize(.small) }
                Spacer(minLength:0)
                if value?.succeeded == true && engine != .doubao {
                    Button("用它听写") { c.adopt(engine) }.disabled(c.locked)
                }
            }.frame(height:22)
            ScrollView {
                if let value {
                    Text(value.error ?? value.text)
                        .textSelection(.enabled).foregroundStyle(value.succeeded ? Color.primary : .orange)
                        .frame(maxWidth:.infinity,alignment:.leading)
                } else {
                    Text(c.busy && !c.checkingCloud ? "正在识别…" : isListening ? (engine == .doubao ? "等待云端定稿" : "松开后识别") : "等待录音")
                        .foregroundStyle(.secondary).frame(maxWidth:.infinity,alignment:.leading)
                }
            }.font(.system(size:16)).frame(maxWidth:.infinity,minHeight:38,maxHeight:.infinity)
        }.padding(10)
            .background(.quaternary.opacity(0.46),in:RoundedRectangle(cornerRadius:12))
    }
}
