// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UniformTypeIdentifiers

extension Color {
    static let yao = Color(red:0.93,green:0.29,blue:0.17)
}

@MainActor enum AppChoice {
    static func choose() -> KeyApp? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath:"/Applications")
        panel.prompt = "选择应用"
        guard panel.runModal() == .OK,let url = panel.url else { return nil }
        return KeyApp(url:url)
    }
    static var running:[KeyApp] {
        var seen = Set<String>()
        return NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
            .compactMap { $0.bundleURL.flatMap(KeyApp.init(url:)) }
            .filter { seen.insert($0.id).inserted }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

struct KeyTarget:Identifiable {
    var id = UUID()
    let slot:String, name:String
    let key:ButtonCode?
    let trigger:KeyTrigger
    let app:String?
}

struct KeymapView:View {
    @ObservedObject var c:Controller
    @State private var editing:KeyTarget?
    @State private var selected:KeyTrigger = .tap
    @State private var reset = false
    @State private var remove = false
    @State private var state = 0
    private let contexts = ["没有光标","已有草稿","正在生成","选项列表","草稿已变化"]
    private let order:[ButtonCode] = [.center,.up,.down,.left,.right,.back,.home,.menu,.plus,.minus,.tv,.power,.mic]
    private var extras:[String:String] { c.profile.extras.merging(c.observedExtras,uniquingKeysWith:{_,b in b}) }
    private var apps:[AppBindings] { c.profile.keyLayers.apps.values.sorted { $0.app.name.localizedStandardCompare($1.app.name) == .orderedAscending } }
    private var current:AppBindings? { c.editingApp.flatMap { c.profile.layers?.apps[$0] } }
    private var selectedKey:ButtonCode? { order.first { $0.slot == c.learningSlot } }
    private var selectedName:String { selectedKey?.label ?? extras[c.learningSlot] ?? "按键" }
    private var map:KeyMap { c.profile.mapping(slot:c.learningSlot,key:selectedKey,app:c.editingApp) }
    private var fixed:Bool { selectedKey == .mic || map.tap == .action(.mic) }
    private func pick(_ app:KeyApp?) {
        c.trialGestures.reset()
        if let app,c.profile.layers?.apps[app.id] == nil {
            c.setup.current.keyLayers.apps[app.id] = AppBindings(app:app)
        }
        c.editingApp = app?.id
        if fixed { selected = .tap }
    }
    private func select(_ slot:String,_ trigger:KeyTrigger = .tap,editor:Bool = false) {
        c.learningSlot = slot; selected = fixed ? .tap : trigger
        guard editor,!c.trialMode else { return }
        editing = KeyTarget(slot:slot,name:selectedName,key:selectedKey,trigger:selected,app:fixed ? nil : c.editingApp)
    }
    private func profileRow(_ scheme:AppBindings?) -> some View {
        let active = c.editingApp == scheme?.app.id
        return Button { pick(scheme?.app) } label:{
            HStack(spacing:9) {
                if let scheme {
                    Image(nsImage:NSWorkspace.shared.icon(forFile:scheme.app.path)).resizable().frame(width:26,height:26)
                } else { Image(systemName:"square.grid.2x2.fill").font(.title3).foregroundStyle(.secondary).frame(width:26,height:26) }
                Text(scheme?.app.name ?? "通用").fontWeight(active ? .semibold : .regular).lineLimit(1)
                Spacer(minLength:2)
                if let scheme { Text("\(scheme.overrides.count)").font(.caption).foregroundStyle(active ? Color.yao : .secondary) }
            }.padding(.horizontal,10).frame(height:42)
                .background(active ? Color(nsColor:.controlBackgroundColor) : Color.clear,in:RoundedRectangle(cornerRadius:10))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
    private var sidebar:some View {
        VStack(alignment:.leading,spacing:12) {
            HStack(spacing:7) {
                Image(nsImage:NSApp.applicationIconImage).resizable().frame(width:37,height:37)
                Text("YaoVox").font(.title2.bold())
                Text("遥声").font(.caption).foregroundStyle(.secondary)
            }.padding(.bottom,9)
            HStack {
                Text("应用方案").font(.callout.weight(.medium)).foregroundStyle(.secondary)
                Spacer()
                Button { c.setup.current.suggestHolds(app:c.editingApp) } label: {
                    Image(systemName:"wand.and.stars")
                }.help("补齐长按动作：聚焦输入框、连续上下移动、调节音量。已设置的动作保留。")
            }.padding(.horizontal,9)
            ScrollView {
                VStack(spacing:3) {
                    profileRow(nil)
                    ForEach(apps,id:\.app.id) { profileRow($0) }
                }
            }
            Menu {
                Button("从应用程序选择…") { if let app = AppChoice.choose() { pick(app) } }
                Divider()
                ForEach(AppChoice.running) { app in Button(app.name) { pick(app) } }
            } label:{ Label("添加应用方案",systemImage:"plus") }.menuStyle(.borderlessButton)
            Divider()
            Label("自动跟随前台应用",systemImage:"rectangle.on.rectangle").font(.callout.weight(.medium))
            Text("在语音控制中生效。没有单独设置的按键沿用通用方案。").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
        }.padding(15).frame(width:186).background(.quaternary.opacity(0.34))
    }
    private var head:some View {
        HStack {
            VStack(alignment:.leading,spacing:4) {
                Text((current?.app.name ?? "通用") + " 键位").font(.title2.bold()).lineLimit(1)
                Text(current == nil ? "所有应用共用，橙点标出自定义动作" : "橙点标出本应用的 \(current?.overrides.count ?? 0) 项设置，其余沿用通用").font(.callout).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Picker("模式",selection:$c.trialMode) {
                Text("编辑键位").tag(false)
                Text("试按预览").tag(true)
            }.labelsHidden().pickerStyle(.segmented).frame(width:170)
            Menu {
                Button("补齐双击上下切会话或标签页") {
                    let installed = RemoteProfile.navigationApps.compactMap { id -> KeyApp? in
                        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier:id),
                              let app = KeyApp(url:url), app.id == id else { return nil }
                        return app
                    }
                    c.setup.current.suggestNavigation(installed)
                    if let first = installed.first(where:{ c.profile.keyLayers.apps[$0.id] != nil }) {
                        pick(first)
                        select(ButtonCode.up.slot,.double)
                    }
                }
                Button("补齐常用长按动作") {
                    c.setup.current.suggestHolds(app:c.editingApp)
                }
                Divider()
                Button("还原当前方案…") { reset = true }
                if current != nil { Button("移除应用方案…",role:.destructive) { remove = true } }
            } label:{ Image(systemName:"ellipsis.circle") }.menuStyle(.borderlessButton).frame(width:33)
        }.padding(.horizontal,19).frame(height:64)
    }
    private func gestureCell(_ slot:String, _ name:String, _ trigger:KeyTrigger, value:KeyAssignment?, active:Bool) -> some View {
        let own = c.profile.binding(slot,trigger,app:c.editingApp) != nil
        let title = value?.title ?? (own ? "不执行" : "—")
        let normal:Color = value == nil ? .secondary : .primary
        let color:Color = active && selected == trigger ? .yao : normal
        let hint = value?.summary ?? "点击设置"
        let help = "\(name) · \(trigger.rawValue) · \(hint)"
        let label = "\(name) \(trigger.rawValue) \(value?.title ?? "未设置")"
        return Button { select(slot,trigger,editor:true) } label:{
            HStack(spacing:5) {
                if own { Circle().fill(Color.yao).frame(width:5,height:5) }
                Text(title).lineLimit(1).truncationMode(.tail).foregroundStyle(color)
            }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.leading).contentShape(Rectangle())
        }.help(help).accessibilityLabel(label)
    }
    private func row(_ slot:String,_ name:String,_ key:ButtonCode?,height:CGFloat) -> some View {
        let active = c.learningSlot == slot
        let map = c.profile.mapping(slot:slot,key:key,app:c.editingApp)
        let isMic = key == .mic || map.tap == .action(.mic)
        return HStack(spacing:1) {
            Button { select(slot) } label:{
                HStack(spacing:7) {
                    Image(systemName:key?.symbol ?? "circle.grid.2x2").frame(width:17)
                    Text(name).lineLimit(1).truncationMode(.middle)
                }.fontWeight(.medium).frame(width:93,alignment:.leading).contentShape(Rectangle())
            }.foregroundStyle(active ? Color.yao : .primary)
            if isMic {
                Button { select(slot,editor:true) } label:{
                    Text(key == .mic && c.nativeMic ? "按住收音，松开写入  ·  遥控器话筒" : map.tap.title + "  ·  所有应用共用")
                        .foregroundStyle(.secondary).frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
                }
            } else {
                ForEach(KeyTrigger.allCases) { trigger in
                    gestureCell(slot, name, trigger, value:map[trigger], active:active)
                }
            }
        }.buttonStyle(.plain).padding(.horizontal,8).frame(height:height)
            .background(active ? Color.yao.opacity(0.12) : .clear,in:RoundedRectangle(cornerRadius:8))
            .overlay(alignment:.bottom) { if !active { Divider().opacity(0.48) } }
            .id(slot)
    }
    private var table:some View {
        GeometryReader { geo in
            let height = max(29,min(40,(geo.size.height-31)/13))
            VStack(spacing:0) {
                HStack(spacing:1) {
                    Text("按键").frame(width:93,alignment:.leading)
                    ForEach(KeyTrigger.allCases) { trigger in
                        Text(trigger.rawValue).frame(maxWidth:.infinity,alignment:.leading)
                    }
                }.font(.callout.weight(.medium)).foregroundStyle(.secondary).padding(.horizontal,8).frame(height:30)
                ScrollViewReader { scroll in
                    ScrollView {
                        VStack(spacing:0) {
                            ForEach(order,id:\.slot) { key in row(key.slot,key.label,key,height:height) }
                            ForEach(extras.keys.sorted(),id:\.self) { slot in row(slot,extras[slot] ?? slot,nil,height:height) }
                        }
                    }.onChange(of:c.learningSlot) { _,value in scroll.scrollTo(value) }
                }
            }
        }
    }
    private var message:String {
        let value = map[selected]
        if fixed { return "试按不录音。语音输入共用通用键位，不等待双击。" }
        if c.trialMode && value == .action(.center) {
            return ["先聚焦输入框，不发送","核对草稿，触发一次发送","保留当前会话，不点停止","确认选中的选项","先核对变化，不自动发送"][state]
        }
        if case .sequence = value { return value?.summary ?? "" }
        if c.trialMode { return "仅预览，不执行操作。按实体键可测试单击、双击和长按。" }
        return value == .action(.center) ? "先定位输入框，有选项时确认选项，核对草稿后再按发送。" : "点击动作修改，或按遥控器上的实体键定位。"
    }
    private var foot:some View {
        HStack {
            Image(systemName:selectedKey?.symbol ?? "keyboard").font(.title3).foregroundStyle(Color.yao).frame(width:24)
            VStack(alignment:.leading,spacing:3) {
                let actionName = map[selected]?.title ?? "未设置"
                let title = "\(selectedName) · \(selected.rawValue)   \(actionName)"
                Text(title).fontWeight(.semibold)
                Text(message).font(.callout).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer()
            if c.trialMode {
                Picker("模拟状态",selection:$state) {
                    ForEach(contexts.indices,id:\.self) { i in Text(contexts[i]).tag(i) }
                }.frame(width:190)
            } else {
                Button("编辑"+selected.rawValue) { select(c.learningSlot,selected,editor:true) }
                    .buttonStyle(.borderedProminent).tint(.yao)
            }
        }.padding(.horizontal,18).frame(height:62)
    }
    var body:some View {
        HStack(spacing:0) {
            sidebar
            Divider()
            VStack(spacing:0) {
                head
                Divider()
                HStack(spacing:14) {
                    GeometryReader { geo in
                        let scale = min(0.92,(geo.size.height-55)/487)
                        VStack(spacing:9) {
                            Text(c.setup.selected.detail).font(.callout.weight(.semibold)).lineLimit(1)
                            Pad(c:c,pick:{select($0.slot)}).scaleEffect(scale).frame(width:165,height:487*scale)
                        }.frame(maxWidth:.infinity,maxHeight:.infinity)
                            .background(.quaternary.opacity(0.4),in:RoundedRectangle(cornerRadius:14))
                    }.frame(width:174)
                    table
                }.padding(.horizontal,14).padding(.vertical,9)
                Divider()
                foot
            }
        }
        .onChange(of:c.trialMode) { _,_ in c.trialGestures.reset() }
        .onChange(of:c.trialSerial) { _,_ in selected = fixed ? .tap : c.lastTrial }
        .onChange(of:c.learningSlot) { _,_ in if !c.pickedKey.isEmpty && !c.trialMode { selected = .tap; c.pickedKey = "" } }
        .sheet(item:$editing) { target in
            KeyEditor(c:c,target:target)
        }
        .confirmationDialog("还原当前方案？其他应用单独设置的动作会保留。",isPresented:$reset) {
            Button("还原",role:.destructive) {
                if let app = c.editingApp { c.setup.current.keyLayers.apps[app]?.overrides = [:] }
                else { c.setup.current.bindings = [:]; c.setup.current.keyLayers.gestures = [:] }
            }
        }
        .confirmationDialog("移除后该应用将使用通用键位。",isPresented:$remove) {
            Button("移除",role:.destructive) {
                if let app = c.editingApp { c.setup.current.keyLayers.apps[app] = nil; pick(nil) }
            }
        }
    }
}
