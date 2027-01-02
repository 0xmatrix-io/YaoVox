// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

extension Shortcut {
    static func recorded(keyCode:UInt16,flags:NSEvent.ModifierFlags) -> Self {
        // Treat keypad Enter as the same Return key shown on the board.
        Self(key:keyCode == 76 ? 36 : keyCode,command:flags.contains(.command),
             option:flags.contains(.option),control:flags.contains(.control),shift:flags.contains(.shift))
    }
}

/// Capture only key presses in this editor, before menu equivalents or
/// default buttons see them. No system-wide event tap or input permission.
private struct KeyReader:NSViewRepresentable {
    let recording:Bool
    let receive:(Shortcut?) -> Void
    final class Input:NSView {
        var monitor:Any?
        var recording = false
        var receive:((Shortcut?) -> Void)?

        func detach() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            detach()
            guard window != nil else {return}
            monitor = NSEvent.addLocalMonitorForEvents(matching:.keyDown) { [weak self] event in
                guard let self,let window = self.window,window.isKeyWindow,event.window === window,
                      !self.isHiddenOrHasHiddenAncestor else {return event}
                let shortcut = Shortcut.recorded(keyCode:event.keyCode,flags:event.modifierFlags)
                guard self.recording || (shortcut.key == 36 && shortcut.safe) else {return event}
                guard !event.isARepeat else {return nil}
                if shortcut.key == 53 {self.receive?(nil)}
                else if Shortcut.choices.contains(where:{$0.0 == shortcut.key}) {self.receive?(shortcut)}
                else {NSSound.beep()}
                return nil
            }
        }
    }
    func makeNSView(context:Context) -> Input { Input() }
    func updateNSView(_ view:Input,context:Context) {
        view.recording = recording
        view.receive = receive
    }
    static func dismantleNSView(_ view:Input,coordinator:()) { view.detach() }
}

enum ShortcutLayout {
    enum Cap {
        case main(UInt16), shift, control, option, command, more, verticalArrows
        var width:CGFloat {
            switch self {
            case .main(51): 2
            case .main(48),.main(42): 1.5
            case .main(53): 1.75
            case .main(36): 2.25
            case .main(49): 5
            case .shift: 2.5
            case .command: 1.5
            default: 1
            }
        }
        var codes:[UInt16] {
            switch self {
            case .main(let key): [key]
            case .verticalArrows: [126,125]
            default: []
            }
        }
    }
    static let rows:[[Cap]] = [
        [50,18,19,20,21,23,22,26,28,25,29,27,24,51].map(Cap.main),
        [48,12,13,14,15,17,16,32,34,31,35,33,30,42].map(Cap.main),
        [53,0,1,2,3,5,4,38,40,37,41,39,36].map(Cap.main),
        [.shift] + [6,7,8,9,11,45,46,43,47,44].map(Cap.main) + [.shift],
        [.more,.control,.option,.command,.main(49),.command,.option,.main(123),.verticalArrows,.main(124)]
    ]
    static let extra:[(UInt16,String)] = {
        let visible = Set(rows.flatMap { $0.flatMap(\.codes) })
        return Shortcut.choices.filter { !visible.contains($0.0) }
    }()
    static let labels = Dictionary(uniqueKeysWithValues:Shortcut.choices)
}

struct ShortcutKeyboard:View {
    @Binding var value:Shortcut
    var save:(() -> Void)? = nil
    private var inSequence:Bool {save == nil}
    @State private var recording = false
    private let height:CGFloat = 35
    private let gap:CGFloat = 4
    private var guidance:String {
        if recording { return "按下组合键，按 Esc 取消" }
        if inSequence { return "点选键帽或录入组合键。组合动作不支持回车" }
        if value.key == 36 {
            if !value.safe { return "再选一个修饰键，例如 ⌘" }
            return "按遥控器时会直接触发，部分应用会发送消息"
        }
        return "点选键帽组合，或直接按 ⌘ + 回车"
    }
    private func select(_ key:UInt16) {
        recording = false
        value.key = key
    }
    private func cap(_ text:String,active:Bool,short:Bool = false) -> some View {
        Text(text).font(.system(size:short ? 11 : 14,weight:.medium))
            .lineLimit(1).minimumScaleFactor(0.8)
            .frame(maxWidth:.infinity,maxHeight:.infinity)
            .foregroundStyle(active ? Color.white : Color.primary)
            .background(active ? Color.yao : Color(nsColor:.controlBackgroundColor),in:RoundedRectangle(cornerRadius:short ? 4 : 6))
            .overlay(RoundedRectangle(cornerRadius:short ? 4 : 6).strokeBorder(Color.primary.opacity(0.12)))
            .contentShape(Rectangle())
    }
    private func primary(_ key:UInt16,short:Bool = false) -> some View {
        let title = ShortcutLayout.labels[key] ?? ""
        let display:[UInt16:String] = [36:"回车 ↩",51:"⌫",42:"\\"]
        return Button {select(key)} label:{cap(display[key] ?? title,active:value.key == key,short:short)}
            .buttonStyle(.plain).accessibilityLabel(title)
            .accessibilityAddTraits(value.key == key ? .isSelected : [])
            .disabled(inSequence && key == 36)
    }
    private func modifier(_ label:String,name:String,flag:Binding<Bool>) -> some View {
        Button {recording = false; flag.wrappedValue.toggle()} label:{cap(label,active:flag.wrappedValue)}
            .buttonStyle(.plain).accessibilityLabel(name).help(name)
            .accessibilityAddTraits(flag.wrappedValue ? .isSelected : [])
    }
    @ViewBuilder private func key(_ item:ShortcutLayout.Cap) -> some View {
        switch item {
        case .main(let code): primary(code)
        case .shift: modifier("⇧",name:"Shift",flag:$value.shift)
        case .control: modifier("⌃",name:"Control",flag:$value.control)
        case .option: modifier("⌥",name:"Option",flag:$value.option)
        case .command: modifier("⌘",name:"Command",flag:$value.command)
        case .verticalArrows: VStack(spacing:2) {primary(126,short:true);primary(125,short:true)}
        case .more:
            Menu {
                ForEach(ShortcutLayout.extra,id:\.0) { item in
                    Button(item.1) {select(item.0)}
                }
            } label:{Text("fn")}
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize(horizontal:false,vertical:false)
            .frame(maxWidth:.infinity,maxHeight:.infinity)
            .overlay {cap("fn",active:ShortcutLayout.extra.contains { $0.0 == value.key }).allowsHitTesting(false).accessibilityHidden(true)}
            .accessibilityLabel("功能键和导航键").help("功能键和导航键")
        }
    }
    var body:some View {
        VStack(spacing:12) {
            HStack(spacing:12) {
                Text(value.title).font(.system(size:21,weight:.semibold)).lineLimit(1)
                Spacer()
                Text(guidance).font(.callout).foregroundStyle(.secondary)
                Button(recording ? "取消录入" : "录入") {recording.toggle()}
            }.frame(height:30)
            VStack(spacing:gap) {
                ForEach(ShortcutLayout.rows.indices,id:\.self) { index in
                    let row = ShortcutLayout.rows[index]
                    GeometryReader { geometry in
                        let unit = (geometry.size.width + gap) / row.reduce(CGFloat.zero) { $0 + $1.width }
                        HStack(spacing:gap) {
                            ForEach(row.indices,id:\.self) { i in
                                key(row[i]).frame(width:unit*row[i].width-gap,height:height)
                            }
                        }
                    }.frame(height:height)
                }
            }
            if let save {
                Button("使用此快捷键",action:save)
                    .buttonStyle(.borderedProminent).tint(.yao)
                    .disabled(recording || !value.safe).padding(.top,6)
            }
        }
        .background {
            KeyReader(recording:recording) { shortcut in
                recording = false
                if let shortcut,!(inSequence && shortcut.key == 36) { value = shortcut }
            }
        }
    }
}

struct SequenceShortcut:View {
    @Binding var value:Shortcut
    @State private var showing = false
    var body:some View {
        Button { showing = true } label:{Label(value.title,systemImage:"keyboard")}
            .popover(isPresented:$showing) {
                ShortcutKeyboard(value:$value).frame(width:590).padding(18)
            }
    }
}
