// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

private struct KeyReader:NSViewRepresentable {
    var receive:(Shortcut?)->Void
    final class Input:NSView {
        var capture:((Shortcut?)->Void)?
        override var acceptsFirstResponder:Bool { true }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.window?.makeFirstResponder(self)
            }
        }
        override func performKeyEquivalent(with event:NSEvent) -> Bool {
            guard window?.firstResponder === self, event.type == .keyDown else { return false }
            keyDown(with:event); return true
        }
        override func keyDown(with event:NSEvent) {
            guard !event.isARepeat else { return }
            if event.keyCode == 53 { capture?(nil); return }
            let f = event.modifierFlags
            let chord = Shortcut(key:event.keyCode,command:f.contains(.command),option:f.contains(.option),control:f.contains(.control),shift:f.contains(.shift))
            guard chord.safe else { NSSound.beep(); return }
            capture?(chord)
        }
    }
    func makeNSView(context:Context) -> Input { let v = Input(); v.capture = receive; return v }
    func updateNSView(_ view:Input,context:Context) { view.capture = receive }
}

private struct ChordEditor:View {
    @Binding var value:Shortcut
    @State private var recording = false
    var body:some View {
        HStack(spacing:8) {
            Toggle("⌘",isOn:$value.command)
            Toggle("⌥",isOn:$value.option)
            Toggle("⌃",isOn:$value.control)
            Toggle("⇧",isOn:$value.shift)
            Picker("主键",selection:$value.key) {
                ForEach(Shortcut.choices,id:\.0) { k in Text(k.1).tag(k.0) }
            }.labelsHidden().frame(width:90)
            Button(recording ? "按下组合键…" : "录入") { recording.toggle() }
                .background {
                    if recording {
                        KeyReader { result in
                            if let result { value = result }
                            recording = false
                        }
                    }
                }
        }.toggleStyle(.button).controlSize(.small)
    }
}

struct KeyEditor:View {
    @ObservedObject var c:Controller
    let target:KeyTarget
    @Environment(\.dismiss) private var dismiss
    @State private var page = 0
    @State private var chord = Shortcut()
    @State private var steps:[KeyStep] = [.wait,.focus]
    @State private var query = ""
    private var effective:KeyAssignment? { c.profile.mapping(slot:target.slot,key:target.key,app:target.app)[target.trigger] }
    private var plan:String { target.app.flatMap { c.profile.layers?.apps[$0]?.app.name } ?? "通用" }
    private var actions:[KeyAssignment] {
        var result:[KeyAssignment] = [.action(.center),.sequence([.focus]),.shortcut(Shortcut()),.action(.back),
            .action(.menu),.action(.tv),.action(.power),.action(.up),.action(.down),.action(.left),.action(.right),.action(.home)]
        if target.trigger == .hold { result.insert(contentsOf:[.repeatArrow(.up),.repeatArrow(.down)],at:0) }
        if target.trigger == .tap && target.app == nil { result.insert(.action(.mic),at:0) }
        result += SoundKey.allCases.map(KeyAssignment.sound)
        result += [.action(.minus),.action(.plus),.shortcut(Shortcut(key:6,command:true)),
                   .shortcut(Shortcut(key:8,command:true)),.shortcut(Shortcut(key:9,command:true)),
                   .shortcut(Shortcut(key:3,command:true)),.shortcut(Shortcut(key:0,command:true))]
        return result.filter { query.trimmed.isEmpty || label($0).localizedCaseInsensitiveContains(query.trimmed) }
    }
    private func label(_ action:KeyAssignment) -> String {
        switch action {
        case .shortcut(let key):
            let labels:[UInt16:String] = [48:"接收联想",6:"撤销",8:"复制",9:"粘贴",3:"查找",0:"全选"]
            return (labels[key.key] ?? "") + "   " + key.title
        default: return action.title
        }
    }
    private func apply(_ value:KeyAssignment?) {
        if target.key == nil { c.setup.current.extras[target.slot] = target.name }
        c.setup.current.setBinding(value,slot:target.slot,trigger:target.trigger,app:target.app)
        c.saveSetup()
        dismiss()
    }
    private var simple:some View {
        VStack(alignment:.leading,spacing:12) {
            TextField("搜索动作",text:$query).textFieldStyle(.roundedBorder)
            ScrollView {
                VStack(spacing:2) {
                    Button {
                        if let app = AppChoice.choose() { apply(.sequence([.open(app)])) }
                    } label:{
                        Label("打开指定应用…",systemImage:"app.badge").frame(maxWidth:.infinity,alignment:.leading).padding(8)
                    }.buttonStyle(.plain)
                    ForEach(Array(actions.enumerated()),id:\.offset) { _,action in
                        Button { apply(action) } label:{
                            HStack {
                                Text(label(action))
                                Spacer()
                                if effective == action { Image(systemName:"checkmark").foregroundStyle(Color.yao) }
                            }.padding(.horizontal,10).frame(height:30).contentShape(Rectangle())
                                .background(effective == action ? Color.yao.opacity(0.12) : .clear,in:RoundedRectangle(cornerRadius:7))
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
    }
    private var shortcuts:some View {
        VStack(spacing:18) {
            Text(chord.title).font(.largeTitle.weight(.semibold)).monospaced()
            ChordEditor(value:$chord)
            Text("按 Esc 取消录入。回车发送请选「聚焦 / 确认 / 发送」，避免误提交。")
                .font(.callout).foregroundStyle(.secondary)
            Button("使用此快捷键") { apply(.shortcut(chord)) }.buttonStyle(.borderedProminent).tint(.yao)
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
    }
    private func stepType(_ i:Int?) -> some View {
        Menu {
            if i == 0 {
                Button("打开应用…") { if let app = AppChoice.choose() { steps[0] = .open(app) } }
            }
            ForEach([KeyStep.wait,.focus,.shortcut(Shortcut())],id:\.title) { step in
                Button(step == .shortcut(Shortcut()) ? "键盘快捷键" : step.title) {
                    if let i { steps[i] = step } else if steps.count < 5 { steps.append(step) }
                }
            }
        } label:{ Text(i.map { steps[$0].title } ?? "＋ 添加步骤") }
    }
    private var series:some View {
        VStack(alignment:.leading,spacing:11) {
            Text("依次执行，目标变化就停止。发送需要另按确认键。").font(.callout).foregroundStyle(.secondary)
            HStack {
                Button("选择应用并聚焦…") {
                    if let app = AppChoice.choose() { steps = [.open(app),.wait,.focus] }
                }
                Spacer()
                stepType(nil).frame(width:126).disabled(steps.count >= 5)
            }
            ScrollView {
                VStack(alignment:.leading,spacing:10) {
                    ForEach(steps.indices,id:\.self) { i in
                        if steps.indices.contains(i) {
                            HStack {
                                Text("\(i+1)").monospacedDigit().foregroundStyle(.secondary).frame(width:18)
                                stepType(i)
                                Button { steps.remove(at:i) } label:{ Image(systemName:"minus.circle") }.disabled(steps.count <= 1)
                            }
                            if case .shortcut = steps[i] {
                                ChordEditor(value:Binding(get:{
                                    if steps.indices.contains(i),case .shortcut(let value) = steps[i] { return value }
                                    return Shortcut()
                                },set:{ if steps.indices.contains(i) { steps[i] = .shortcut($0) } }))
                            }
                        }
                    }
                }
            }
            HStack {
                Text("\(steps.count) / 5 步").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("保存动作") { apply(.sequence(steps)) }.buttonStyle(.borderedProminent).tint(.yao).disabled(!KeyStep.valid(steps))
            }
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            Text(target.name+" · "+target.trigger.rawValue).font(.title2.bold())
            Text(plan+"   /   "+(effective?.summary ?? "未设置")).foregroundStyle(.secondary).lineLimit(2)
            Picker("操作类型",selection:$page) {
                Text("常用动作").tag(0)
                Text("快捷键").tag(1)
                Text("组合动作").tag(2)
            }.pickerStyle(.segmented).labelsHidden()
            Group {
                if page == 0 { simple } else if page == 1 { shortcuts } else { series }
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
            Divider()
            HStack {
                Button(target.app == nil ? "还原此项" : "沿用通用") { apply(nil) }
                Button("不执行") { apply(.disabled) }
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }.padding(22).frame(width:496,height:486)
        .onAppear {
            if case .shortcut(let current) = effective { chord = current; page = 1 }
            if case .sequence(let current) = effective {
                steps = current; page = current.count > 1 ? 2 : 0
            } else if let app = target.app.flatMap({ c.profile.layers?.apps[$0]?.app }) {
                steps = [.open(app),.wait,.focus]
            }
        }
    }
}
