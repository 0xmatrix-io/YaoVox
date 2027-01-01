import AppKit
import ApplicationServices

/// Inspect just the nearby question on a physical arrow press. Never scan chat history.
@MainActor struct AnswerOptions {
    struct Item {
        let element:AXUIElement
        let label:String
        let radio:Bool
        let selected:Bool
    }
    let focus:LiveFocus
    let items:[Item]

    static func itemNumber(_ text:String) -> Int? {
        let s = text.trimmed
        guard let match = s.firstMatch(of:/^\s*([1-9][0-9]?)[.、):：．\s]+(.+)/),
              !match.2.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { return nil }
        return Int(match.1)
    }
    static func valid(_ labels:[String],radio:Bool) -> Bool {
        guard (2...12).contains(labels.count), Set(labels).count == labels.count,
              labels.allSatisfy({ !$0.isEmpty && $0.count <= 240 }) else { return false }
        return radio || labels.enumerated().allSatisfy { itemNumber($0.element) == $0.offset+1 }
    }
    // A numbered answer can itself begin with "允许，…". Only a verified Codex
    // list and a physical selection can make this exception. Not for ordinary buttons.
    static func canChoose(_ index:Int,labels:[String],appID:String) -> Bool {
        guard labels.indices.contains(index) else { return false }
        let label = labels[index]
        if LiveFocus.safeButton(label) { return true }
        guard appID == "com.openai.codex", valid(labels,radio:false),
              let match = label.trimmed.firstMatch(of:/^[1-9][0-9]?[.、):：．\s]+(?:允许|允許)[，,、]\s*(.+)/)
        else { return false }
        return LiveFocus.safeButton(String(match.1))
    }
    static func firstIndex(_ key:ButtonCode,count:Int,selected:Int?) -> Int {
        guard count > 0 else { return 0 }
        if let selected { return (selected + (key == .up ? -1 : 1) + count) % count }
        return key == .up ? count-1 : 0
    }
    private static func children(_ e:AXUIElement) -> [AXUIElement] {
        var count:CFIndex = 0
        guard AXUIElementGetAttributeValueCount(e,kAXChildrenAttribute as CFString,&count) == .success,
              (1...24).contains(count) else { return [] }
        return Desktop.get(e,kAXChildrenAttribute) as? [AXUIElement] ?? []
    }
    private static func role(_ e:AXUIElement) -> String { Desktop.get(e,kAXRoleAttribute) as? String ?? "" }
    private static func label(_ e:AXUIElement,depth:Int) -> String {
        let kind = role(e)
        guard !["AXTextField","AXTextArea","AXComboBox","AXWebArea","AXScrollArea","AXWindow"].contains(kind) else { return "" }
        if kind == "AXStaticText" { return (Desktop.get(e,kAXValueAttribute) as? String ?? "").trimmed }
        let name = [kAXTitleAttribute,kAXDescriptionAttribute].lazy.compactMap { Desktop.get(e,$0) as? String }.first { !$0.trimmed.isEmpty }?.trimmed ?? ""
        if depth == 0 || itemNumber(name) != nil { return name }
        let sub = children(e)
        if (1...4).contains(sub.count) {
            let joined = sub.map { label($0,depth:depth-1) }.filter { !$0.isEmpty }.joined(separator:" ")
            if name.isEmpty || itemNumber(joined) != nil { return joined }
        }
        return name
    }
    private static func parseRow(_ e:AXUIElement, focused:AXUIElement) -> Item? {
        let kind = role(e)
        guard ["AXRadioButton","AXCheckBox","AXButton","AXRow","AXGroup","AXListItem","AXCell"].contains(kind),
              (Desktop.get(e,"AXHidden") as? Bool) != true,
              (Desktop.get(e,kAXEnabledAttribute) as? Bool) != false else { return nil }
        let radio = kind == "AXRadioButton" || kind == "AXCheckBox"
        let name = label(e,depth:2)
        guard !name.isEmpty, radio || itemNumber(name) != nil else { return nil }
        let selected = CFEqual(e,focused) || (Desktop.get(e,kAXSelectedAttribute) as? Bool) == true ||
            (radio && (Desktop.get(e,kAXValueAttribute) as? Int) == 1)
        return Item(element:e,label:name,radio:radio,selected:selected)
    }
    static func find(in focus:LiveFocus) -> Self? {
        let root = AXUIElementCreateApplication(focus.app.processIdentifier)
        AXUIElementSetMessagingTimeout(root,0.08)
        guard let focused = Desktop.element(root,kAXFocusedUIElementAttribute) else { return nil }
        let deadline = ProcessInfo.processInfo.systemUptime + 0.46
        var node = focused, seen = Set<AXUIElement>()
        func group(_ container:AXUIElement) -> Self? {
            guard seen.insert(container).inserted else { return nil }
            let siblings = children(container)
            guard (2...16).contains(siblings.count) else { return nil }
            var options:[Item] = []
            for row in siblings {
                guard ProcessInfo.processInfo.systemUptime < deadline else { return nil }
                if let option = parseRow(row,focused:focused) { options.append(option) }
            }
            guard valid(options.map(\.label),radio:options.allSatisfy(\.radio)) else { return nil }
            return Self(focus:focus,items:options)
        }
        for _ in 0..<12 {
            guard ProcessInfo.processInfo.systemUptime < deadline,
                  let parent = Desktop.element(node,kAXParentAttribute),
                  !["AXWindow","AXApplication"].contains(role(parent)) else { break }
            if let result = group(parent) { return result }
            let peers = children(parent)
            // The free-text answer is often a sibling of a container holding the options.
            if peers.count <= 8 {
                for peer in peers where !CFEqual(peer,node) {
                    guard ProcessInfo.processInfo.systemUptime < deadline else { return nil }
                    if ["AXGroup","AXList","AXRadioGroup","AXListBox"].contains(role(peer)), let result = group(peer) {
                        return result
                    }
                }
            }
            if role(parent) == "AXWebArea" { break }
            node = parent
        }
        return nil
    }
    func choose(_ index:Int) throws {
        try focus.checkWindow()
        guard items.indices.contains(index), let now = Self.find(in:focus),
              now.items.map(\.label) == items.map(\.label),
              CFEqual(items[index].element,now.items[index].element) else { throw LiveFocus.changed }
        let item = now.items[index]
        var pid:pid_t = 0
        guard Self.canChoose(index,labels:now.items.map(\.label),appID:focus.app.bundleIdentifier ?? ""),
              AXUIElementGetPid(item.element,&pid) == .success,
              pid == focus.app.processIdentifier else { throw Notice("请在原窗口手动确认此项") }
        try focus.checkWindow()
        guard AXUIElementPerformAction(item.element,kAXPressAction as CFString) == .success else {
            throw Notice("该选项不支持直接确认，请用 TV 移动指针")
        }
    }
}

extension Controller {
    /// Codex may preselect a numbered answer before any arrow key is pressed.
    /// Show the actual list first if focus is in free text or a default is ambiguous.
    func offerAnswers() -> Bool {
        guard lastSource == "实体", remote.exclusive,
              NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.openai.codex",
              let focus = LiveFocus.capture(readText:false), focus.app.bundleIdentifier == "com.openai.codex",
              let answers = AnswerOptions.find(in:focus),
              AnswerOptions.valid(answers.items.map(\.label),radio:false) else { return false }
        let selected = answers.items.indices.filter { answers.items[$0].selected }
        let root = AXUIElementCreateApplication(focus.app.processIdentifier)
        if selected.count == 1, let index = selected.first,
           let active = Desktop.element(root,kAXFocusedUIElementAttribute),
           CFEqual(active,answers.items[index].element) {
            do { try answers.choose(index); endLive("已选择第 " + String(index+1) + " 项") }
            catch { endLive(error.localizedDescription,error:true) }
        } else {
            presentPicker(RemotePicker(title:focus.name+"  ·  选择答案",names:answers.items.map(\.label),
                items:answers.items.indices.map { .answer(answers,$0) },index:selected.first ?? 0))
        }
        return true
    }
    func moveAnswer(_ key:ButtonCode) {
        guard remote.exclusive, lastSource == "实体" else { return }
        if NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier {
            showRemotePicker()
            if var picker = live.picker {
                picker.position.move(key == .up ? -1 : 1)
                presentPicker(picker)
            }
            return
        }
        guard let focus = LiveFocus.capture(readText:false),
              LiveFocus.allowed("AXTextArea",subrole:"",details:"",appID:focus.app.bundleIdentifier ?? "") else {
            endLive("请切到要操作的窗口",error:true); return
        }
        do {
            if let answers = AnswerOptions.find(in:focus) {
                try focus.checkWindow()
                let first = AnswerOptions.firstIndex(key,count:answers.items.count,selected:answers.items.firstIndex(where:\.selected))
                let picker = RemotePicker(title:focus.name+"  ·  选择答案",names:answers.items.map(\.label),
                    items:answers.items.indices.map { .answer(answers,$0) },index:first)
                presentPicker(picker)
                return
            }
            // Apps with custom controls often handle keyboard focus themselves.
            guard let (code,flags) = LiveFocus.moveKey(key) else { return }
            try focus.checkWindow()
            try Desktop.sendKey(code,flags:flags,app:focus.app)
            live.arrowWindow = focus
            live.arrowExpires = Date().addingTimeInterval(20)
            status = focus.name + (key == .up ? "  ·  已按 ↑" : "  ·  已按 ↓")
        } catch { endLive(error.localizedDescription,error:true) }
    }
}
