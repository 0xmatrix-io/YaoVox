import SwiftUI

struct SpeechBudgetView:View {
    @ObservedObject var c:Controller
    @State private var details = false
    @State private var minutes = ""
    @State private var confirmLower = false
    @State private var end = Date()
    @State private var failed = false
    private var quota:SpeechBudget { c.speechBudget }
    private var proposed:Int? {
        guard let value = Int(minutes.trimmed), (0...1200).contains(value),
              value * 60 < quota.remaining else { return nil }
        return value * 60
    }
    var body:some View {
        VStack(alignment:.leading,spacing:6) {
            HStack(spacing:6) {
                Text("豆包剩余免费时长").font(.callout)
                Text(quota.formatted).font(.system(.body,design:.monospaced,weight:.semibold))
                Text("/ 20 小时").font(.caption).foregroundStyle(.secondary)
                Spacer(minLength:4)
                Button {
                    minutes = ""; details = true
                } label: {
                    Label(quota.record == nil ? "设置余量" : "本机估算",systemImage:"info.circle").labelStyle(.titleAndIcon)
                }.buttonStyle(.link).font(.caption)
                .popover(isPresented:$details,arrowEdge:.bottom) { detailPanel }
            }
            ProgressView(value:Double(quota.remaining),total:Double(SpeechBudget.total))
                .tint(quota.spendable > 600 ? Color.accentColor : .orange)
                .accessibilityLabel("豆包预计剩余时长")
                .accessibilityValue(quota.formatted)
            Text(quota.stopReason() ?? (c.cloudSelected && c.chosen != .doubao ?
                "豆包未就绪，暂用本机。请检查话筒和密钥。" : "剩 10 分钟自动切回本机 SenseVoice"))
                .font(.caption).foregroundStyle(quota.available ? Color.secondary : .orange)
        }
    }
    private var detailPanel:some View {
        VStack(alignment:.leading,spacing:12) {
            Text("免费时长保护").font(.headline)
            Text("按本机上传的音频估算，每段向上取整到秒。听写和对比共用额度，取消或识别失败也计入。")
            Text("未同步其他设备的用量。若赠送额度提前失效或在别处用掉，平台仍可能扣费。")
            if let record = quota.record {
                Text("本机最晚停用日期  " + Date(timeIntervalSince1970:Double(record.stopBefore)).formatted(.dateTime.year().month().day()))
                    .foregroundStyle(.secondary)
            }
            Link("查看火山引擎实际余量 ↗",destination:URL(string:"https://console.volcengine.com/speech/new/setting/activate?projectName=default")!)
            if quota.record == nil {
                Divider()
                Text("核对后填写可用整分钟和提前停用时间。上限为 1200 分钟，设置后只能调低。").font(.caption)
                TextField("剩余分钟数",text:$minutes)
                DatePicker("停用",selection:$end,in:Date()...)
                if failed { Text("记录已存在或不可写，继续使用本机识别。").foregroundStyle(.orange) }
                Button("保存本机余量") {
                    if let amount = Int(minutes.trimmed), c.startBudget(minutes:amount,until:end) { details = false }
                    else { failed = true }
                }.disabled(c.busy || !c.recording.isEmpty || !(11...1200).contains(Int(minutes.trimmed) ?? 0) || end <= Date())
            } else if quota.available {
                Divider()
                Text("如果控制台余额更少，可调低本机估算。只能调低，不能重置。").font(.caption)
                HStack {
                    TextField("剩余整分钟",text:$minutes).frame(width:112)
                    Text("分钟")
                    Spacer()
                    Button("调低余量") { confirmLower = true }
                        .disabled(c.locked || proposed == nil)
                        .alert("调低本机剩余时长？",isPresented:$confirmLower) {
                            Button("取消",role:.cancel) {}
                            Button("确认调低") {
                                if let seconds = proposed { c.lowerBalance(seconds) }
                                details = false
                            }
                        } message: {
                            Text("剩余时长将调低到 \(minutes) 分钟。剩余 10 分钟或更少时会停止云端识别。")
                        }
                }
            }
        }.font(.callout).padding(18).frame(width:326).fixedSize(horizontal:false,vertical:true)
    }
}
