// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

struct CommandServiceSettings:View {
    @ObservedObject var c:Controller
    @State private var draft = CommandService()
    @State private var key = ""
    @State private var ids:[String] = []
    @State private var message = ""
    @State private var editing = false
    @State private var task:Task<Void,Never>?

    private var savedKey:Bool {
        c.setup.commandService?.usesKey == true && c.setup.commandService?.address == draft.address.trimmed
    }
    private func reset() {
        key = ""; ids = []; message = ""
        draft = c.setup.commandService ?? CommandService()
        editing = c.setup.commandService == nil
    }
    private enum Operation { case list,save,remove }
    private func run(_ operation:Operation) {
        guard task == nil else {return}
        var service = draft
        service.address = draft.address.trimmed
        service.model = draft.model.trimmed
        if let saved = c.setup.commandService,
           saved.address != service.address || saved.api != service.api || saved.model != service.model {
            service.shareToolbar = nil
        }
        let fresh = key.trimmed
        service.usesKey = savedKey || !fresh.isEmpty
        let client = CommandClient(service:service,newKey:fresh.isEmpty ? nil : fresh)
        message = "正在检查…"
        task = Task {
            defer { task = nil }
            do {
                switch operation {
                case .remove:
                    guard let current = c.setup.commandService else {return}
                    if current.usesKey { try await CommandKey.remove(current.address) }
                    c.setup.commandService = nil
                    c.saveSetup()
                    reset()
                    message = "已清除本机配置"
                case .list:
                    let values = try await client.models()
                    try Task.checkCancellation()
                    ids = values
                    message = "读取到 \(values.count) 个模型"
                case .save:
                    let intent = try await client.interpret("往下翻一页",app:"")
                    try Task.checkCancellation()
                    guard intent == CommandIntent(action:.next,app:"",name:"") else {
                        throw Notice("模型没有正确返回翻页操作，未保存")
                    }
                    if !fresh.isEmpty {try await CommandKey.save(fresh,for:service.address)}
                    c.setup.commandService = service
                    c.saveSetup()
                    reset()
                    message = "测试通过，已保存"
                }
            } catch {
                if !Task.isCancelled { message = (error as? Notice)?.message ?? "服务不可用，请检查设置" }
            }
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Label("口令模型",systemImage:"network").font(.headline)
                Spacer()
                if !editing, let service = c.setup.commandService {
                    Text(service.model).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                    Button("配置…") { message = ""; editing = true }
                } else if c.setup.commandService != nil {
                    Button("取消编辑") { reset() }
                }
            }
            if !editing, c.setup.commandService != nil {
                Toggle("让模型参考当前窗口的工具栏",isOn:Binding(get:{
                    c.setup.commandService?.shareToolbar == true
                },set:{ enabled in
                    c.setup.commandService?.shareToolbar = enabled
                    draft.shareToolbar = enabled
                    c.saveSetup()
                }))
                Text("只附上可用工具栏按钮的名称、类型和状态。列表名、正文、输入内容和截图不发送。更换服务或模型后需重新开启。")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                if let service = c.setup.commandService {
                    Divider()
                    CommandUsageView(service:service).id(CommandUsage.key(service))
                }
            }
            if editing {
                Grid(alignment:.leading,horizontalSpacing:12,verticalSpacing:9) {
                    GridRow {
                        Text("服务地址")
                        TextField("API 基础地址（含 /v1 等路径）",text:$draft.address)
                            .onChange(of:draft.address) { _,_ in key = ""; ids = []; message = "" }
                    }
                    GridRow {
                        Text("接口")
                        HStack {
                            Picker("接口",selection:$draft.api) {
                                ForEach(CommandService.API.allCases,id:\.self) { Text($0.title).tag($0) }
                            }.labelsHidden().pickerStyle(.segmented)
                            if draft.api == .responses { Toggle("关闭推理",isOn:$draft.noReasoning) }
                        }
                    }
                    GridRow {
                        Text("API Key")
                        HStack {
                            SecureField(savedKey ? "已保存，留空沿用" : "可选，保存在本机钥匙串",text:$key).privacySensitive()
                            Button("读取模型") { run(.list) }.disabled(draft.address.trimmed.isEmpty)
                        }
                    }
                    GridRow {
                        Text("模型")
                        HStack {
                            TextField("手填模型 ID 或从列表选择",text:$draft.model)
                            if !ids.isEmpty {
                                Menu("选择模型") {
                                    ForEach(ids,id:\.self) { id in Button(id) {draft.model = id} }
                                }.fixedSize()
                            }
                        }
                    }
                }.textFieldStyle(.roundedBorder)
                HStack {
                    if c.setup.commandService != nil {
                        Button("清除配置",role:.destructive) {run(.remove)}
                    }
                    Spacer()
                    Text("测试会发一条示例口令，可能计费。").font(.caption).foregroundStyle(.secondary)
                    Button("测试并保存") {run(.save)}
                        .disabled(draft.address.trimmed.isEmpty || draft.model.trimmed.isEmpty)
                }
            }
            if !message.isEmpty {Text(message).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)}
        }
        .disabled(task != nil)
        .onAppear {reset()}
        .onDisappear {task?.cancel(); key = ""}
    }
}

private struct CommandUsageView:View {
    let service:CommandService
    @AppStorage private var saved:Data
    @State private var period = Period.all
    @State private var info = false
    private enum Period:String,CaseIterable {case today = "今日", month = "本月", all = "累计"}

    init(service:CommandService) {
        self.service = service
        _saved = AppStorage(wrappedValue:Data(),CommandUsage.key(service))
    }
    var body:some View {
        TimelineView(.everyMinute) { context in
            if let usage = saved.isEmpty ? CommandUsage() : try? JSONDecoder().decode(CommandUsage.self,from:saved) {
                summary(usage.period(at:context.date))
            } else {
                Text("无法读取本机用量").foregroundStyle(.secondary)
            }
        }
    }

    private func summary(_ usage:CommandUsage) -> some View {
        let t = switch period {
        case .all: usage.all
        case .month: usage.month
        case .today: usage.today
        }
        let known = t.calls-t.missing
        let total = known > 0 || t.calls == 0 ? t.total.formatted() : "—"
        return VStack(alignment:.leading,spacing:7) {
            HStack {
                Text("本机用量").font(.headline)
                Button("统计说明",systemImage:"info.circle") {info.toggle()}
                    .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
                    .popover(isPresented:$info) {
                        VStack(alignment:.leading,spacing:8) {
                            if let since = usage.since {
                                Text("开始统计于 " + since.formatted(date:.abbreviated,time:.shortened)).font(.headline)
                            }
                            Text("按本机的服务地址和模型统计收到的响应，含测试调用。缓存命中计入输入，推理计入输出。纯本机操作和豆包语音另计。")
                            Text("未收到用量的调用可能收费。网关费用以回传的金额和币种为准，此处无法读取账户余额。")
                            if CommandUsage.Totals.canEstimate(service.model) {
                                Text("参考价按 Flash 公开的低峰和高峰单价估算。缺少缓存明细时按全部命中到全部未命中计算，实际以账单为准。")
                                Link("DeepSeek 计价说明",destination:URL(string:"https://api-docs.deepseek.com/zh-cn/quick_start/pricing/")!)
                            }
                        }.frame(width:290,alignment:.leading).padding()
                    }
                Spacer()
                Picker("统计周期",selection:$period) {
                    ForEach(Period.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                }.labelsHidden().pickerStyle(.segmented).controlSize(.small).fixedSize()
            }
            HStack {
                Text(total + " tokens").font(.title3.weight(.medium))
                Text("· \(t.calls) 次调用").foregroundStyle(.secondary)
                Spacer()
                if t.calls > 0 { Text(cost(t)).font(.callout) }
            }
            if known > t.incomplete {
                Text("输入 \(t.input)  ·  输出 \(t.output)  ·  缓存命中 \(t.unknownCache == 0 ? t.cached.formatted() : "明细不全")")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if t.missing > 0 || t.incomplete > 0 {
                Text("\(t.missing) 次未返回用量，\(t.incomplete) 次仅计入总数。仅统计已知数据。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.monospacedDigit().fixedSize(horizontal:false,vertical:true)
    }

    private func cost(_ t:CommandUsage.Totals) -> String {
        func number(_ amount:Decimal) -> String {
            if amount > 0 && amount < Decimal(1)/1_000_000 {return "<0.000001"}
            return amount.formatted(.number.precision(.fractionLength(2...6)))
        }
        if t.priced > 0 {
            let sums = t.fees.keys.sorted().map { $0 + " " + number(t.fees[$0]!) }
            let caption = t.priced == t.calls ? "网关费用" : "已回传 \(t.priced) 次费用"
            return caption + "  " + sums.joined(separator:" + ")
        }
        guard let range = t.estimate(service.model) else {return "未返回费用"}
        let prefix = t.missing + t.incomplete == 0 ? "参考价" : "部分参考价"
        return prefix + "  ¥" + number(range.lowerBound) + " – " + number(range.upperBound)
    }
}
