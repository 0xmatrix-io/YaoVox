import SwiftUI

struct RemoteHome: View {
    @ObservedObject var c:Controller
    @ObservedObject var remote:Remote
    @State private var pin = false
    @State private var showOriginal = false
    @State private var revision:CaptionRevision?
    @Environment(\.colorScheme) private var scheme
    private var viewOriginal:Bool { showOriginal && !c.originalSpeech.isEmpty }
    private var result:String { viewOriginal ? c.originalSpeech : c.liveResult }
    private let all:[ButtonCode] = [.power,.mic,.up,.down,.left,.right,.center,.back,.home,.menu,.plus,.minus,.tv]
    private var highlight:Color { c.lastSource == "实体" || c.lastSource == "蓝牙" ? .green : .blue }
    var body:some View {
        if c.basic {
            VStack(spacing:0) {
                HStack(spacing:12) {
                    Image(nsImage:NSApp.applicationIconImage).resizable().frame(width:42,height:42)
                    Button { c.configure(devices:true) } label: {
                        VStack(alignment:.leading,spacing:4) {
                            HStack(spacing:5) {
                                Text(c.firstConnection ? "选择蓝牙遥控器" : c.setup.selected.name).font(.headline).lineLimit(1)
                                Image(systemName:"chevron.down").font(.caption2)
                            }
                            Text(c.firstConnection ? "配对后点这里匹配按键" : remote.listening ? c.setup.selected.detail : "选择蓝牙遥控器").font(.caption).foregroundStyle(.secondary)
                        }
                    }.buttonStyle(.plain).disabled(c.locked).help("选择设备或匹配按键")
                    Spacer()
                    VStack(alignment:.leading,spacing:5) {
                        state(remote.exclusive,remote.keyState)
                        state(c.nativeMic ? remote.ready : remote.exclusive,c.nativeMic ? remote.audioState : "Mac 当前输入")
                    }
                    Button("语音设置") { c.configure(speech:true) }.disabled(c.locked)
                    Button { c.configure() } label:{ Label("键位方案",systemImage:"keyboard") }.disabled(c.locked)
                    Button(remote.listening ? "重连" : "连接") { if c.firstConnection { c.configure(devices:true) } else { remote.enable() } }.disabled(c.locked)
                    Menu {
                        Button(pin ? "取消置顶" : "窗口置顶") {
                            pin.toggle()
                            NSApp.windows.first(where: { $0.identifier?.rawValue == "remote.controller" })?.level = pin ? .floating : .normal
                        }
                        Button("蓝牙设置") { settings("com.apple.BluetoothSettings") }
                        Button("输入监控") { settings("com.apple.preference.security?Privacy_ListenEvent") }
                        Button("辅助功能") { settings("com.apple.preference.security?Privacy_Accessibility") }
                        Button("显示本应用") { NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL]) }
                        if remote.listening {
                            Button("断开遥控器") { UserDefaults.standard.set(false,forKey:"reconnect"); remote.disable() }
                        }
                        Divider()
                        Button("添加应用") { c.addDesktop() }
                        Button("高级设置…") { c.expand() }
                    } label: { Image(systemName:"ellipsis.circle") }.menuStyle(.borderlessButton).frame(width:30)
                }.frame(height:72).padding(.horizontal,24)
                Divider()
                HStack(spacing:0) {
                    VStack(alignment:.leading,spacing:14) {
                        Picker("模式",selection:Binding(get:{ c.basicMode },set:{ c.changeMode($0) })) {
                            Text("按键测试").tag(0)
                            Text("语音控制").tag(1)
                            Text("应用草稿").tag(2)
                            Text("语音对比").tag(3)
                        }.labelsHidden().pickerStyle(.segmented).disabled(c.locked)
                        if !remote.exclusive && remote.listening {
                            HStack {
                                Text(remote.keyState.contains("等待") ? "按右键唤醒遥控器" : "按键未接管").foregroundStyle(.orange)
                                Spacer()
                                if !remote.hasInput || remote.keyState.contains("辅助功能") {
                                    Button(remote.hasInput ? "允许辅助功能" : "允许输入监控") {
                                        settings(remote.hasInput ? "com.apple.preference.security?Privacy_Accessibility" : "com.apple.preference.security?Privacy_ListenEvent")
                                    }
                                } else {
                                    Button("蓝牙设置") { settings("com.apple.BluetoothSettings") }
                                }
                                Button("重试") { remote.enable() }
                            }.font(.caption)
                        }
                        if c.comparisonActive { ComparisonPanel(c:c) } else if c.testOnly { testing } else if c.liveMode { live } else { control }
                        Spacer(minLength:0)
                        Text(c.status).font(.callout).foregroundStyle(.secondary).lineLimit(2).fixedSize(horizontal:false,vertical:true)
                    }.padding(.horizontal,25).padding(.vertical,23).frame(maxHeight:.infinity,alignment:.top)
                    Divider()
                    Pad(c:c).padding(.vertical,18).frame(width:230).frame(maxHeight:.infinity).background(.quaternary.opacity(0.28))
                }
            }.frame(minWidth:724,minHeight:676).background(Color(nsColor:.windowBackgroundColor))
                .sheet(isPresented:$c.configuring) { RemoteSettings(c:c,remote:remote) }
                .task { c.systemReady = await Voice.installed() }
                .onReceive(NSWorkspace.shared.notificationCenter.publisher(for:NSWorkspace.didActivateApplicationNotification)) { _ in
                    c.updateForeground()
                }
                .onChange(of:remote.exclusive) { _, connected in
                    if !connected { c.cancelRecognition(); c.live.stop(); c.resetStage() }
                }
                .onChange(of:c.backgroundComputerMode,initial:true) { _,_ in c.syncComputerPreparation() }
                .onChange(of:remote.audioState) { previous, current in
                    guard c.liveMode, c.recording == "遥控器" else { return }
                    if current == "等待遥控器持续开麦" {
                        c.live.hud.show("正在请求遥控器持续收音…",icon:"mic",seconds:3)
                    } else if current == "等待蓝牙音频恢复" {
                        c.live.hud.show("蓝牙音频暂停，等待恢复…",icon:"exclamationmark.circle",seconds:5)
                    } else if ["等待蓝牙音频恢复","等待遥控器持续开麦"].contains(previous) && current == "正在收音" {
                        c.showStreaming()
                    }
                }
                .onChange(of:c.basic) { _,_ in resize() }
        } else {
            WorkspaceView(c:c,remote:remote).onAppear { resize() }
        }
    }
    func resize() {
        if let w = NSApp.windows.first(where:{$0.identifier?.rawValue == "remote.controller"}) {
            w.setContentSize(c.basic ? NSSize(width:740,height:676) : NSSize(width:965,height:715))
        }
    }
    func settings(_ name:String) {
        if let url = URL(string:"x-apple.systempreferences:"+name) { NSWorkspace.shared.open(url) }
    }
    func state(_ ready:Bool,_ title:String) -> some View {
        HStack(spacing:6) { Circle().fill(ready ? Color.green : Color.orange).frame(width:7,height:7); Text(title).lineLimit(1) }
            .font(.system(size:12,weight:.medium))
    }
    var testing:some View {
        Group {
            HStack(alignment:.firstTextBaseline) {
                Text(c.observedExtras[c.latestSlot] ?? c.latestCode?.label ?? (c.lastSource == "实体" ? c.feedback : "按一下遥控器")).font(.system(size:28,weight:.bold,design:.rounded))
                if c.latestCode != nil { Text(c.lastSource).font(.headline).foregroundStyle(highlight) }
                Spacer()
                Button("清零") { c.resetTest() }.disabled(c.locked)
            }
            HStack {
                Text(c.setup.selected.isMi ? "实测  \(c.counts.count) / 13" : "已识别 \(c.testedSlots.count) 颗按键").font(.headline)
                if !c.setup.selected.isMi {
                    Button("匹配按键…") { c.configure(devices:true); if remote.exclusive { c.learning = ButtonLearning() } }.buttonStyle(.link)
                }
                Spacer()
                Text("实体按键 \(c.received) 次").monospacedDigit().foregroundStyle(.secondary)
            }
            if c.setup.selected.isMi {
                LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:8),count:4),spacing:8) {
                    ForEach(all,id:\.rawValue) { key in
                        let count = c.counts[key] ?? 0
                        let lit = c.lastButton == key
                        Button { c.onScreen(key) } label:{
                            HStack(spacing:5) {
                                Image(systemName:count > 0 ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(lit ? Color.white : (count > 0 ? .green : .secondary.opacity(0.45)))
                                Text(key.label).fontWeight(.medium).lineLimit(1).minimumScaleFactor(0.8)
                            }.frame(maxWidth:.infinity).frame(height:37)
                                .foregroundStyle(lit ? Color.white : Color.primary)
                                .background(RoundedRectangle(cornerRadius:8).fill(lit ? Color.blue : (count > 0 ? Color.green.opacity(0.12) : .secondary.opacity(0.08))))
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain).help("实体按键 \(count) 次")
                    }
                }
            } else {
                genericKeys
            }
            Divider()
            HStack {
                Label(c.nativeMic ? "遥控器收音" : "Mac 当前输入",systemImage:"waveform").font(.headline)
                Spacer()
                if c.nativeMic { Text("语音 \(remote.frames) 帧").monospacedDigit().foregroundStyle(.secondary) }
                if !c.systemReady {
                    Button(c.preparing ? "准备中…" : "准备中文模型") { c.prepare() }.disabled(c.preparing)
                }
            }
            if c.recording == "遥控器" { ProgressView(value:c.peak) }
            Text(voiceMessage)
                .font(.system(size:16)).foregroundStyle(c.heard.isEmpty ? .secondary : .primary)
                .frame(maxWidth:.infinity,minHeight:48,alignment:.leading).lineLimit(3).padding(12)
                .background(.quaternary.opacity(0.42),in:RoundedRectangle(cornerRadius:10))
            if !c.speechTiming.isEmpty { Text(c.speechTiming).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
            Text(c.latestCode == .mic && !remote.voiceDetail.isEmpty ? remote.voiceDetail : remote.reportCount > 0 ? "收到 \(remote.reportCount) 份按键报告     " + remote.rawStatus : "点击图示只预览，不计入实测。")
                .font(.system(size:11,design:.monospaced)).foregroundStyle(.secondary).lineLimit(2).minimumScaleFactor(0.85)
        }
    }
    private var genericKeys:some View {
        let slots = Set(c.testedSlots.keys).union(c.profile.bindings.keys).union(c.observedExtras.keys)
        return ScrollViewReader { proxy in
            ScrollView {
                if slots.isEmpty {
                    Text("按一下实体键，查看按键名称和功能。也可以点「匹配按键」逐个设置。")
                        .foregroundStyle(.secondary).padding(.vertical,24)
                }
                VStack(spacing:5) {
                    ForEach(slots.sorted(),id:\.self) { slot in
                        let key = ButtonCode.physical.first { $0.slot == slot }
                        let title = key?.label ?? c.profile.extras[slot] ?? c.observedExtras[slot] ?? slot
                        HStack {
                            Text(title).fontWeight(.medium)
                            Spacer()
                            Text(c.profile.assignment(slot:slot,physical:key).title).lineLimit(1)
                            Text("\(c.testedSlots[slot,default:0]) 次").monospacedDigit().frame(width:54,alignment:.trailing)
                        }.padding(.horizontal,12).frame(height:36)
                            .background(slot == c.latestSlot ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.07),in:RoundedRectangle(cornerRadius:8)).id(slot)
                    }
                }
            }.frame(height:167).onChange(of:c.latestSlot) { _,slot in proxy.scrollTo(slot) }
        }
    }
    private var voiceMessage: String {
        if c.recording == "遥控器" { return remote.frames > 0 ? "正在收音，松开后识别…" : remote.audioState }
        if !c.recording.isEmpty { return "正在收音…" }
        if c.busy { return "本机识别中…" }
        if !c.heard.isEmpty { return c.heard }
        if !remote.emptyVoice.isEmpty { return remote.emptyVoice }
        return c.nativeMic || !c.profile.toggleMic ? "按住语音输入键说话，松开看结果。" : "按一次开始说话，再按一次看结果。"
    }
    var control:some View {
        Group {
            HStack {
                Text("当前应用").font(.headline)
                Spacer()
                Button("添加应用") { c.addDesktop() }.disabled(c.locked)
            }
            if !c.hasTarget {
                Text("添加应用后可分开保存草稿。只想在光标处听写，请选「语音控制」。").foregroundStyle(.secondary)
            } else {
                HStack {
                    Image(nsImage:NSWorkspace.shared.icon(forFile:c.target.path)).resizable().frame(width:42,height:42)
                    Menu(c.target.name) {
                        ForEach(c.basicTargets,id:\.self) { i in
                            Button(c.destinations[i].name) { c.select(i); c.showTarget() }
                        }
                    }.font(.title2).menuStyle(.borderlessButton).fixedSize().disabled(c.locked)
                    Spacer()
                    Button { c.step(-1) } label:{ Image(systemName:"chevron.left") }
                    Button { c.step(1) } label:{ Image(systemName:"chevron.right") }
                }.disabled(c.locked)
            }
            Divider()
            HStack {
                Text("指令草稿").font(.headline)
                Spacer()
                Button("清空") { c.clear() }
                Button("复制") { c.writeClipboard(c.draft) }.disabled(c.draft.isEmpty)
            }
            ZStack(alignment:.topLeading) {
                TextEditor(text:Binding(get:{c.draft},set:{c.draft = $0})).scrollContentBackground(.hidden).padding(9).disabled(c.locked)
                if c.draft.isEmpty { Text("按住语音键下指令，或说「切到应用名称」。").foregroundStyle(.secondary).padding(13).allowsHitTesting(false) }
            }.font(.system(size:17)).frame(minHeight:110,maxHeight:.infinity)
                .background(.quaternary.opacity(0.44),in:RoundedRectangle(cornerRadius:10))
            if c.recording == "遥控器" { ProgressView(value:c.peak) }
            HStack {
                Button(c.recording == "Mac" ? "结束收音" : "Mac 麦克风") { c.computerVoice() }.disabled(c.locked && c.recording != "Mac")
                Spacer()
                Button(c.action) { c.confirm() }.buttonStyle(.borderedProminent).disabled(!c.hasTarget || c.draft.trimmed.isEmpty || c.locked).tint(c.pending ? .orange : .blue)
            }.controlSize(.large)
            Text("左右切窗口。中键填入，核对后再按发送。").font(.callout).foregroundStyle(.secondary)
        }
    }
}

extension RemoteHome {
    var live:some View {
        Group {
            HStack(spacing:12) {
                if c.frontPath.isEmpty {
                    Image(systemName:"macwindow.on.rectangle").font(.system(size:26)).foregroundStyle(.blue).frame(width:42)
                } else {
                    Image(nsImage:NSWorkspace.shared.icon(forFile:c.frontPath)).resizable().frame(width:42,height:42)
                }
                VStack(alignment:.leading,spacing:4) {
                    Text("自动跟随前台应用").font(.caption).foregroundStyle(.secondary)
                    Text(c.frontName.isEmpty ? "切到你要操作的窗口" : c.frontName).font(.title3.bold()).lineLimit(1)
                }
                Spacer()
                if !c.systemReady {
                    Button(c.preparing ? "准备中…" : "准备中文模型") { c.prepare() }.disabled(c.preparing)
                } else if !AXIsProcessTrusted() {
                    Button("允许辅助功能") { settings("com.apple.preference.security?Privacy_Accessibility") }
                }
            }
            Divider()
            VStack(alignment:.leading,spacing:10) {
                if c.cloudSelected && c.nativeMic {
                    HStack {
                        Label(c.modelLabel,systemImage:c.chosen == .doubao ? "cloud" : "lock")
                            .font(.headline)
                        Spacer()
                        Text(c.chosen != .doubao ? (c.shouldProofread ? "本机快速纠错" : "本机原文直输") : c.setup.cloudStyle == .smart ? "智能整理 · 仅本次口述" : c.setup.cloudStyle.rawValue).font(.callout).foregroundStyle(.secondary)
                    }
                    SpeechBudgetView(c:c)
                } else {
                    HStack {
                        Toggle("词表和规则纠错",isOn:$c.proofreading).toggleStyle(.switch).disabled(c.locked).font(.headline)
                        Spacer()
                        Label("仅在本机处理",systemImage:"lock").font(.caption).foregroundStyle(.secondary)
                    }
                    Text(c.modelLabel + (c.shouldProofread ? " 转写 · 快速纠错。以「听写」开头保留原话。" : " 转写，保留识别原话。"))
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                }
                if !c.cloudSelected && c.nativeMic && c.speechBudget.record != nil { SpeechBudgetView(c:c) }
            }.frame(maxWidth:.infinity,alignment:.leading)
            VStack(spacing:10) {
                example("character.cursor.ibeam",c.labelForAction(.center),"定位对话框 · 再按发送")
                example("arrow.uturn.backward",c.labelForAction(.back),"清空草稿 · 15 秒内再按恢复")
                HStack(spacing:10) {
                    Image(systemName:"power").foregroundStyle(.blue).frame(width:21)
                    Text(c.labelForAction(.power)).fontWeight(.medium)
                    Spacer()
                    Text(c.setup.navigationTitle + (c.setup.mcpEnabled == true ? " · MCP" : "")).foregroundStyle(.secondary)
                    Button("电脑操作…") { c.configure(computer:true) }.disabled(c.locked)
                }
            }
            Divider()
            HStack {
                Text(revision != nil ? "整理改动" : viewOriginal ? "识别原话" : c.originalSpeech.isEmpty ? "听写结果" : "整理稿").font(.headline)
                Spacer()
                if !c.originalSpeech.isEmpty {
                    Button(revision == nil ? "看改动" : "看整理") {
                        showOriginal = false
                        revision = revision == nil ? CaptionRevision(original:c.originalSpeech,final:c.liveResult) : nil
                    }
                    Button(viewOriginal ? "看整理" : "看原话") { revision = nil; showOriginal.toggle() }
                }
                Button(revision == nil ? "复制" : "复制整理稿") { c.writeClipboard(result) }.disabled(c.liveResult.isEmpty)
                Button("清除") {
                    c.liveResult = ""; c.originalSpeech = ""; c.recentSpeech = ""; c.speechTiming = ""
                    c.live.stop(); c.status = "已清除识别结果"
                }.disabled(c.liveResult.isEmpty)
            }.disabled(c.locked)
            if c.recording == "遥控器" { ProgressView(value:c.peak) }
            ScrollView {
                Group {
                    if let revision, c.recording.isEmpty, !c.busy {
                        Text(revision.marked(dark:scheme == .dark))
                            .lineSpacing(5).accessibilityLabel(Text(verbatim:revision.final))
                    } else {
                        Text(!c.recording.isEmpty ? (c.recording == "Mac" ? c.status : remote.audioState) : c.busy ? c.status : c.liveResult.isEmpty ? "等待遥控器语音…" : result)
                    }
                }
                    .font(.system(size:16)).frame(maxWidth:.infinity,alignment:.leading).padding(12)
            }.frame(minHeight:54,maxHeight:.infinity)
                .background(.quaternary.opacity(0.42),in:RoundedRectangle(cornerRadius:10))
            .onChange(of:c.recording) { _,current in if !current.isEmpty { showOriginal = false; revision = nil } }
            .onChange(of:c.liveResult) { revision = nil }
            .onChange(of:c.originalSpeech) { revision = nil }
            if !c.speechTiming.isEmpty {
                Text(c.speechTiming).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            let name = c.layerID.flatMap { c.profile.layers?.apps[$0]?.app.name } ?? "通用"
            Button { c.configure() } label:{
                Label(name + "键位 · 音量加 " + c.assignment(.plus).title + " · 左键 " + c.assignment(.left).title,systemImage:"keyboard")
                    .lineLimit(1)
            }.buttonStyle(.plain).font(.callout).foregroundStyle(.secondary).disabled(c.locked)
        }
    }
    func example(_ icon:String,_ label:String,_ command:String) -> some View {
        HStack(spacing:10) {
            Image(systemName:icon).foregroundStyle(.blue).frame(width:21)
            Text(label).fontWeight(.medium)
            Spacer()
            Text(command).foregroundStyle(.secondary)
        }
    }
}
