import SwiftUI

struct PickerPosition {
    var index = 0
    let count:Int
    mutating func move(_ delta:Int) {
        guard count > 0 else { return }
        index = ((index+delta) % count + count) % count
    }
    var rows:Range<Int> {
        let top = max(0,min(index-2,count-5))
        return top..<min(count,top+5)
    }
}

@MainActor struct RemotePicker {
    enum Option {
        case mode(Int), assistant(Int), control(LiveFocus,LiveFocus.ButtonTarget)
        case answer(AnswerOptions,Int)
    }
    let title:String
    let names:[String]
    let items:[Option]
    var position:PickerPosition
    var followsWindow = false
    init(title:String,names:[String],items:[Option],index:Int = 0) {
        self.title = title; self.names = names; self.items = items
        position = PickerPosition(index:index,count:names.count)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:5) {
            HStack {
                Text(title).lineLimit(1).font(.headline)
                Spacer()
                Text("\(position.index+1) / \(names.count)").monospacedDigit().opacity(0.75)
            }.padding(.horizontal,9).padding(.bottom,5)
            ForEach(position.rows,id:\.self) { i in
                HStack {
                    Text(names[i]).lineLimit(2).font(.system(size:15,weight:.medium))
                    Spacer()
                    if position.index == i { Image(systemName:"chevron.right.circle.fill") }
                }.padding(.horizontal,10).padding(.vertical,8)
                    .background(position.index == i ? Color.blue : .clear,in:RoundedRectangle(cornerRadius:8))
            }
            Text("方向键选择    ·    中键确认    ·    返回取消").font(.callout).opacity(0.8).padding(.leading,9).padding(.top,6)
        }.foregroundStyle(.white).padding(15).frame(width:390)
            .voiceGlass(in:RoundedRectangle(cornerRadius:22,style:.continuous))
    }
}

extension Controller {
    func showPageOptions(_ focus:LiveFocus,key:ButtonCode) {
        performLive {
            let all = try await focus.buttons()
            let groups = Dictionary(grouping:all,by:{$0.name.normalized})
            let options = all.filter {
                groups[$0.name.normalized]?.count == 1 &&
                WindowCommand.safeComputerTarget($0.name,spoken:$0.name) &&
                ComposerAction.classify($0.name) == .other
            }
            try focus.checkWindow()
            guard self.liveMode, self.remote.exclusive, self.setup.localControls else { throw LiveFocus.changed }
            guard !options.isEmpty else { throw Notice("当前窗口没有可识别的选项") }
            var picker = RemotePicker(title:focus.name,names:options.map(\.name),
                                      items:options.map { .control(focus,$0) },index:key == .up ? options.count-1 : 0)
            picker.followsWindow = true
            self.presentPicker(picker)
            return ""
        }
    }

    func showRemotePicker() {
        guard !locked else { return }
        live.cancelPrompt()
        let outside = NSWorkspace.shared.frontmostApplication?.processIdentifier != ProcessInfo.processInfo.processIdentifier
        if !testOnly && outside {
            guard let focus = LiveFocus.capture(readText:false) else {
                endLive("当前窗口不提供可选控件",error:true); return
            }
            live.hud.show("正在查找可选项",icon:"list.bullet")
            performLive {
                let all = try await focus.buttons()
                let groups = Dictionary(grouping:all,by:{$0.name.normalized})
                let unique = all.filter { groups[$0.name.normalized]?.count == 1 }
                guard !unique.isEmpty else { throw Notice("没有找到可单独确认的选项") }
                self.presentPicker(RemotePicker(title:focus.name,names:unique.map(\.name),items:unique.map { .control(focus,$0) }))
                return ""
            }
        } else {
            let targets = testOnly ? [] : basicTargets
            let names = ["按键测试","语音控制","应用草稿","语音对比"] + targets.map { "切到 " + destinations[$0].name }
            let items:[RemotePicker.Option] = [.mode(0),.mode(1),.mode(2),.mode(3)] + targets.map { .assistant($0) }
            presentPicker(RemotePicker(title:"YaoVox",names:names,items:items,index:basicMode))
        }
    }
    func presentPicker(_ picker:RemotePicker) {
        live.arrowWindow = nil
        live.pickerExpiry?.cancel(); live.picker = picker
        live.hud.present(picker.body,seconds:25)
        status = "正在选择「" + picker.names[picker.position.index] + "」"
        live.pickerExpiry = Task { [weak self] in
            do { try await Task.sleep(for:.seconds(25)) } catch { return }
            self?.live.dismissPicker(); self?.status = "选择已过期，未执行"
        }
    }
    func handlePicker(_ key:ButtonCode) -> Bool {
        guard remote.exclusive, lastSource == "实体" else { return false }
        if live.pointer.active {
            pointerKey(key)
            return true
        }
        if key == .tv {
            resetStage(); live.dismissPicker(); live.cancelPrompt()
            if testOnly { changeMode(1) }
            activatePointer()
            return true
        }
        if let focus = live.navigation {
            navigate(key,focus:focus)
            return true
        }
        guard var picker = live.picker else {
            if key == .menu { showRemotePicker(); return true }
            return false
        }
        if picker.followsWindow {
            if key == .left || key == .right {
                live.dismissPicker()
                return false
            }
            guard case .control(let owner,_) = picker.items[picker.position.index],
                  (try? owner.checkWindow()) != nil else {
                live.dismissPicker()
                return true
            }
        }
        switch key {
        case .up,.left,.down,.right:
            picker.position.move((key == .up || key == .left) ? -1 : 1)
            presentPicker(picker)
        case .center:
            let item = picker.items[picker.position.index]
            live.dismissPicker()
            switch item {
            case .answer(let answers,let index):
                chooseAnswer(answers,index:index)
            case .mode(let mode):
                if mode == basicMode { status = "已选「" + picker.names[mode] + "」" }
                else { changeMode(mode) }
                live.hud.show(picker.names[basicMode],icon:"checkmark.circle")
            case .assistant(let index):
                guard !testOnly else { status = "请先选择语音控制或 应用草稿"; return true }
                select(index); showTarget()
            case .control(let focus,let button):
                performLive {
                    return try await focus.click(button)
                }
            }
        case .home: live.dismissPicker(); bringForward()
        case .back,.menu: live.dismissPicker(); status = "已取消选择"
        default: break
        }
        return true
    }
}

/// Explicit keyboard navigation for apps that manage their own focused option.
extension LiveFocus {
    static func moveKey(_ key:ButtonCode) -> (CGKeyCode,CGEventFlags)? {
        switch key {
        case .up: (126,[.maskNumericPad,.maskSecondaryFn])
        case .down: (125,[.maskNumericPad,.maskSecondaryFn])
        case .left: (123,[.maskNumericPad,.maskSecondaryFn])
        case .right: (124,[.maskNumericPad,.maskSecondaryFn])
        case .plus: (48,[])
        case .minus: (48,.maskShift)
        default: nil
        }
    }
    static func navigable(_ role:String) -> Bool {
        ["AXButton","AXRadioButton","AXCheckBox","AXMenuItem","AXLink","AXPopUpButton","AXMenuButton","AXRow","AXCell"].contains(role)
    }
    func confirmCurrentOption() throws -> String {
        try checkWindow()
        let root = AXUIElementCreateApplication(app.processIdentifier)
        var pid:pid_t = 0
        guard let focused = Desktop.element(root,kAXFocusedUIElementAttribute),
              let role = Desktop.get(focused,kAXRoleAttribute) as? String,
              Self.navigable(role) || ListNavigation.lists.contains(role),
              (Desktop.get(focused,kAXEnabledAttribute) as? Bool) != false,
              AXUIElementGetPid(focused,&pid) == .success, pid == app.processIdentifier else {
            throw Notice("请用音量键将焦点移到选项或确认按钮")
        }
        if ListNavigation.lists.contains(role) { return try ListNavigation.confirmRow(in:focused,focus:self) }
        let name = [kAXTitleAttribute,kAXDescriptionAttribute,kAXHelpAttribute].compactMap { Desktop.get(focused,$0) as? String }
            .first { !$0.trimmed.isEmpty }
        guard let name, Self.safeButton(name),
              let same = Desktop.element(root,kAXFocusedUIElementAttribute), CFEqual(same,focused)
        else { throw Notice("无法核对选项，请手动确认") }
        try checkWindow()
        let result = AXUIElementPerformAction(focused,kAXPressAction as CFString)
        if result == .actionUnsupported {
            guard let last = Desktop.element(root,kAXFocusedUIElementAttribute), CFEqual(last,focused) else { throw Self.changed }
            try Desktop.sendKey(36,app:app)
        } else if result != .success { throw Notice("这个控件不支持确认，请按 ☰ 选择") }
        return name
    }
}

extension Controller {
    func activatePointer() {
        guard AXIsProcessTrusted(), CGPreflightPostEventAccess() else {
            endLive("请先为 YaoVox 开启辅助功能",error:true); return
        }
        live.pointer.onFinish = { [weak self] in self?.endLive("已退出鼠标导航") }
        live.pointer.start()
        status = "鼠标导航  ·  方向键移动，中键点击，返回退出，☰ 键盘导航"
        live.hud.show(status,icon:"cursorarrow",seconds:4)
    }
    private func pointerKey(_ key:ButtonCode) {
        switch key {
        case .up,.down,.left,.right:
            live.pointer.move(key)
            activity = "移动鼠标"
        case .center:
            do {
                try live.pointer.click()
                status = "已点击鼠标位置，返回退出鼠标导航"
                activity = "鼠标点击"
            } catch { live.hud.show(error.localizedDescription,icon:"cursorarrow") }
        case .menu,.plus,.minus:
            live.dismissPicker(); startNavigation()
            if key != .menu, let focus = live.navigation { navigate(key,focus:focus) }
        case .home: live.dismissPicker(); bringForward()
        case .back,.tv: live.dismissPicker(); endLive("已退出鼠标导航")
        default: break
        }
    }
    func startNavigation() {
        live.cancelPrompt()
        guard let window = LiveFocus.capture(readText:false),
              LiveFocus.allowed("AXTextArea",subrole:"",details:"",appID:window.app.bundleIdentifier ?? "")
        else { endLive("请切到可操作的应用窗口",error:true); return }
        refreshNavigation(window)
    }
    private func refreshNavigation(_ focus:LiveFocus) {
        live.pickerExpiry?.cancel()
        live.navigation = focus
        status = focus.name + "  ·  键盘导航  ·  方向键移动，音量键换焦点，中键确认"
        live.hud.show(status,icon:"keyboard",seconds:25)
        live.pickerExpiry = Task { [weak self] in
            do { try await Task.sleep(for:.seconds(25)) } catch { return }
            self?.live.dismissPicker(); self?.status = "已退出键盘导航"
        }
    }
    func navigate(_ key:ButtonCode,focus:LiveFocus) {
        do {
            try focus.checkWindow()
            if let (code,flags) = LiveFocus.moveKey(key) {
                try Desktop.sendKey(code,flags:flags,app:focus.app)
                refreshNavigation(focus)
                return
            }
            live.dismissPicker()
            switch key {
            case .center:
                let name = try focus.confirmCurrentOption()
                endLive("已确认「" + name + "」")
            case .menu: showRemotePicker()
            case .home: bringForward()
            default: endLive("已退出键盘导航")
            }
        } catch {
            live.dismissPicker()
            endLive(error.localizedDescription,error:true)
        }
    }
}
