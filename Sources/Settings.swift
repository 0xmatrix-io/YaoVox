import SwiftUI

struct RemoteSettings:View {
    @ObservedObject var c:Controller
    @ObservedObject var remote:Remote
    @State private var tab = 0
    @State private var devices:[RemoteDevice] = []
    @State private var reset = false
    private var profile:RemoteProfile { c.profile }
    private var selected:ButtonCode? { ButtonCode.physical.first(where:{$0.slot == c.learningSlot}) }
    private var extras:[String:String] { profile.extras.merging(c.observedExtras,uniquingKeysWith:{_,b in b}) }
    private var selectedName:String { selected?.label ?? extras[c.learningSlot] ?? c.learningSlot }
    private var current:KeyAssignment { profile.assignment(slot:c.learningSlot,physical:selected) }
    private var combo:Shortcut { if case .shortcut(let value) = current { value } else { Shortcut() } }
    private func assign(_ value:KeyAssignment?) {
        if selected == nil {
            let label = selectedName
            c.setup.current.extras[c.learningSlot] = value == nil ? nil : label
        }
        c.setup.current.bindings[c.learningSlot] = value
    }
    private func shortcut<T>(_ path:WritableKeyPath<Shortcut,T>) -> Binding<T> {
        Binding(get:{combo[keyPath:path]},set:{ var value = combo; value[keyPath:path] = $0; assign(.shortcut(value)) })
    }
    private func refresh() { devices = RemoteDevice.choices(selected:c.setup.selected) }

    var body:some View {
        VStack(spacing:0) {
            HStack(spacing:14) {
                Text(c.learning == nil ? "遥控器设置" : "匹配按键").font(.title3.bold())
                if c.learning == nil {
                Picker("设置",selection:$tab) {
                    Text("按键").tag(0)
                    Text("设备与外观").tag(1)
                    Text("语音设置").tag(2)
                    Text("电脑操作").tag(3)
                }.pickerStyle(.segmented).labelsHidden().frame(width:412).disabled(c.busy)
                Spacer()
                Button("完成") { c.configuring = false }.buttonStyle(.borderedProminent).disabled(c.busy)
                } else {
                    Spacer()
                    Button("取消匹配") { c.learning = nil }
                }
            }.padding(.horizontal,22).frame(height:62)
            Divider()
            if let session = c.learning { matchButtons(session) }
            else if tab == 0 { keys }
            else if tab == 1 { device }
            else if tab == 2 { speech }
            else { ComputerSettings(c:c) }
            Divider()
            HStack {
                Circle().fill(remote.exclusive ? Color.green : Color.orange).frame(width:7,height:7)
                Text(c.setup.selected.name).lineLimit(1)
                Text(remote.keyState).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                Text(c.learning == nil ? "自动保存到本机" : "保存前不修改原有设置").foregroundStyle(.secondary)
            }.font(.callout).frame(height:40).padding(.horizontal,22)
        }.frame(width:674,height:560)
        .interactiveDismissDisabled(c.busy)
        .onAppear { tab = c.settingsTab; refresh() }
        .onChange(of:c.setup.computerMode) { _,_ in c.saveSetup() }
        .onChange(of:c.setup.localFirst) { _,_ in c.saveSetup() }
        .onChange(of:c.setup.navigationPolicy) { _,_ in c.saveSetup() }
        .onChange(of:c.setup.current) { _,_ in c.saveSetup() }
        .onChange(of:c.setup.cloudStyle) { _,_ in c.saveSetup() }
        .onChange(of:c.setup.recognizer) { _,_ in c.saveSetup() }
        .onChange(of:c.setup.dictionary) { _,_ in c.saveSetup() }
        .onDisappear { c.learning = nil; c.saveSetup(); c.status = "设置已保存，按键已恢复使用" }
    }
    private func row(_ key:ButtonCode?,slot:String,label:String) -> some View {
        let highlight = slot == c.learningSlot
        return Button {
            c.learningSlot = slot
            c.pickedKey = ""
        } label:{
            HStack {
                Text(label).fontWeight(.medium)
                Spacer()
                Text(profile.assignment(slot:slot,physical:key).title).foregroundStyle(highlight ? .white : .secondary).font(.callout).lineLimit(1)
            }.padding(.horizontal,10).frame(height:31)
                .foregroundStyle(highlight ? Color.white : .primary)
                .background(highlight ? Color.accentColor : .clear,in:RoundedRectangle(cornerRadius:7))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).id(slot)
    }
    private var keys:some View {
        HStack(spacing:0) {
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(spacing:2) {
                        ForEach(ButtonCode.physical,id:\.slot) { row($0,slot:$0.slot,label:$0.label) }
                        ForEach(extras.keys.sorted(),id:\.self) { slot in
                            row(nil,slot:slot,label:extras[slot] ?? slot)
                        }
                    }.padding(12)
                }.onChange(of:c.learningSlot) { _,value in scroll.scrollTo(value) }
            }.frame(width:255).background(.quaternary.opacity(0.24))
            Divider()
            VStack(alignment:.leading,spacing:17) {
                Label(c.pickedKey.isEmpty ? "按一下实体键，或从左侧选择" : "刚按了「\(c.pickedKey)」",systemImage:"hand.tap")
                    .foregroundStyle(.secondary)
                Text(selectedName).font(.system(size:26,weight:.semibold))
                HStack {
                    Text("按下时")
                    Menu {
                        ForEach([ButtonCode.mic,.center,.back,.up,.down,.left,.right,.minus,.plus,.menu,.power,.home,.tv],id:\.slot) { key in
                            Button(KeyAssignment.action(key).title) { assign(.action(key)) }
                        }
                        Divider()
                        Button("自定义快捷键…") { assign(.shortcut(combo)) }
                        Button("不执行") { assign(.disabled) }
                    } label: { Text(current.title) }.menuStyle(.button).controlSize(.large).frame(maxWidth:.infinity)
                }
                if case .shortcut = current {
                    HStack {
                        Toggle("⌘",isOn:shortcut(\.command))
                        Toggle("⌥",isOn:shortcut(\.option))
                        Toggle("⌃",isOn:shortcut(\.control))
                        Toggle("⇧",isOn:shortcut(\.shift))
                        Picker("键",selection:shortcut(\.key)) {
                            ForEach(Shortcut.choices,id:\.0) { pair in Text(pair.1).tag(pair.0) }
                        }.labelsHidden()
                    }
                    Text("快捷键直接作用于前台应用，例如 ⌘F 查找、⌘Z 撤销。").foregroundStyle(.secondary)
                } else if current == .action(.mic) {
                    Text(selected == .mic && c.nativeMic ? "使用小米遥控器自带的话筒，按住说话，松开写入。" : "使用 Mac 当前输入设备。可在「语音设置」中选择按住说话或按两次。").foregroundStyle(.secondary)
                } else if current == .action(.center) {
                    Text("先定位对话框。核对文字和目标后，再按一次发送。").foregroundStyle(.secondary)
                }
                Spacer()
                Text("在这里试按只选中键位，不会触发操作。未列出的蓝牙按键，按一下即可添加。").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                Divider()
                HStack {
                    Button("还原此键") { assign(nil) }.disabled(profile.bindings[c.learningSlot] == nil)
                    Spacer()
                    Button("还原所有按键…") { reset = true }
                }
            }.padding(24).frame(maxWidth:.infinity,alignment:.leading)
                .confirmationDialog("恢复这只遥控器的默认按键？",isPresented:$reset) {
                    Button("还原按键",role:.destructive) { c.setup.current.bindings = [:]; c.setup.current.extras = [:] }
                    Button("取消",role:.cancel) {}
                }
        }
    }
    private var device:some View {
        HStack(spacing:0) {
            Pad(c:c).scaleEffect(0.75).frame(width:204,height:446).allowsHitTesting(false)
            Divider()
            VStack(alignment:.leading,spacing:13) {
                Text("蓝牙遥控器").font(.headline)
                HStack {
                    Picker("遥控器",selection:Binding(get:{c.setup.selected},set:{c.useDevice($0)})) {
                        ForEach(devices) { d in Text(d.name + "  ·  " + d.detail).tag(d) }
                    }.labelsHidden()
                    Button { refresh() } label:{ Image(systemName:"arrow.clockwise") }.help("刷新设备")
                }
                Text("先在系统蓝牙里配对，唤醒后刷新并选中遥控器。只接管所选设备，试按时不会执行操作。").foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                HStack {
                    Button("蓝牙设置") { if let url = URL(string:"x-apple.systempreferences:com.apple.BluetoothSettings") { NSWorkspace.shared.open(url) } }
                    Button(remote.listening ? "重新连接" : "连接") { c.firstConnection = false; remote.enable(); refresh() }
                    if remote.listening {
                        Button("断开") { UserDefaults.standard.set(false,forKey:"reconnect"); remote.disable() }
                    }
                }
                HStack {
                    Button("匹配按键…") { c.learning = ButtonLearning() }.buttonStyle(.borderedProminent).disabled(!remote.exclusive)
                    Button("单独改键") { tab = 0 }
                    Spacer()
                    Button("收音设置") { tab = 2 }
                }
                Label(c.nativeMic ? "收音来自遥控器内置话筒" : "按键触发 Mac 当前麦克风，本机识别",systemImage:"mic").font(.callout).foregroundStyle(.secondary)
                Divider().padding(.vertical,3)
                Text("遥控器外观").font(.headline)
                HStack(spacing:10) {
                    ForEach(RemoteSkin.allCases,id:\.self) { skin in
                        Button { c.setup.current.skin = skin } label:{
                            VStack(spacing:9) {
                                Image(systemName:skin == .keypad ? "keyboard" : "av.remote.fill")
                                    .font(.title2).foregroundStyle(skin.color).shadow(color:.black.opacity(0.2),radius:1)
                                Text(skin.rawValue).font(.caption)
                            }.frame(width:65,height:70).background(.quaternary.opacity(0.5),in:RoundedRectangle(cornerRadius:10))
                                .overlay(RoundedRectangle(cornerRadius:10).stroke(profile.skin == skin ? Color.accentColor : Color.clear,lineWidth:2))
                        }.buttonStyle(.plain)
                    }
                }
                Text("外观只改变示意图，保留每颗键的设置。").foregroundStyle(.secondary).font(.callout)
            }.padding(.horizontal,23).frame(maxWidth:.infinity,alignment:.leading)
        }
    }
    private var speech:some View { SpeechSettings(c:c) }
}

extension RemoteSettings {
    fileprivate func matchButtons(_ session:ButtonLearning) -> some View {
        HStack(spacing:0) {
            ScrollViewReader { reader in
                ScrollView {
                    VStack(spacing:3) {
                        ForEach(ButtonLearning.order,id:\.slot) { action in
                            HStack {
                                Text(action.label)
                                Spacer()
                                if let match = session.matches.first(where:{$0.action == action}) {
                                    Text(match.label).lineLimit(1).foregroundStyle(.secondary)
                                    Image(systemName:"checkmark").foregroundStyle(.green)
                                } else if session.next == action {
                                    Image(systemName:"hand.tap")
                                }
                            }.padding(.horizontal,12).frame(height:34)
                                .background(action == session.next ? Color.accentColor.opacity(0.16) : Color.clear,in:RoundedRectangle(cornerRadius:8)).id(action.slot)
                        }
                    }.padding(12)
                }.onChange(of:session.index) { _,_ in if let k = session.next { reader.scrollTo(k.slot) } }
            }.frame(width:238)
            Divider()
            VStack(alignment:.leading,spacing:18) {
                Text(c.setup.selected.name).font(.headline)
                ProgressView(value:Double(session.index),total:Double(ButtonLearning.order.count))
                if let key = session.next {
                    Text("请按一下「\(key.label)」").font(.title.bold())
                    Text(KeyAssignment.action(key).title).foregroundStyle(.secondary)
                    Text("没有这颗键就跳过。可用任意按键代替，按下后自动进入下一项。")
                } else { Text("已匹配 \(session.matches.count) 颗键").font(.title.bold()) }
                if !remote.exclusive { Text("连接已断开，请唤醒遥控器。").foregroundStyle(.orange) }
                else if !session.warning.isEmpty { Text(session.warning).foregroundStyle(.orange) }
                Spacer()
                Text("仅更新已配对的按键。通用遥控器的语音键使用 Mac 当前输入，匹配时不会录音。").font(.callout).foregroundStyle(.secondary)
                HStack {
                    Button("上一步") { c.learning?.back() }.disabled(session.index == 0)
                    if session.next != nil { Button("跳过") { c.learning?.skip() } }
                    Spacer()
                    Button("保存 \(session.matches.count) 键") { c.applyLearning(); tab = 0 }
                        .buttonStyle(.borderedProminent).disabled(session.matches.isEmpty)
                }
            }.padding(24).frame(maxWidth:.infinity,alignment:.leading)
        }
    }
}
