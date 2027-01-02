// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// One observation. Local labels and AX handles cannot be encoded as a model input.
@MainActor struct InterfaceState {
    struct Control:Equatable {
        let ref, parent, role, label, group:String
        let zone:InterfacePlan.Zone
        let frame:CGRect
        let enabled, selected, focused:Bool
        let expandable:Bool
        let nativeToolbar:Bool
        var button:Bool { ["AXButton","AXMenuButton","AXPopUpButton"].contains(role) }
        var stateKey:String { role + "|" + label }
    }
    let controls:[Control]
    static let ambiguous = Notice("当前窗口有多个匹配项，请说出位置或完整名称")
    static let missing = Notice("当前界面没有找到可核实的目标")
    static let denied = Notice("该控件不适合自动操作，请手动确认")

    init(_ data:[[String:Any]],window:CGRect) {
        typealias Node = MacWorkContact.Node
        let nodes = data.map(Node.init)
        let byRef = Dictionary(nodes.map {($0.ref,$0)},uniquingKeysWith:{a,_ in a})
        let children = Dictionary(grouping:nodes,by:\.parent)
        let lists = ["AXTable","AXList","AXOutline","AXListBox","AXBrowser","AXGrid","AXSourceList"]
        let excluded = ["AXDocument","AXSheet","AXDialog","AXSecureTextField","AXTextField","AXTextArea","AXComboBox","AXMenu","AXMenuBar"]
        var items:[Control] = []
        for (index,node) in nodes.enumerated() {
            let button = ["AXButton","AXMenuButton","AXPopUpButton"].contains(node.role)
            let row = ["AXRow","AXListItem"].contains(node.role)
            let disclosure = node.role == "AXDisclosureTriangle"
            guard node.search || button || row || disclosure || ["AXRadioButton","AXTab"].contains(node.role),
                  !node.ref.isEmpty, !["AXCloseButton","AXMinimizeButton","AXZoomButton","AXFullScreenButton"].contains(node.subrole),
                  !node.subrole.lowercased().contains("secure"),
                  let coords = data[index]["frame"] as? [Int], coords.count == 4 else {continue}
            let bounds = CGRect(x:coords[0],y:coords[1],width:coords[2],height:coords[3])
            guard !bounds.isEmpty,window.contains(CGPoint(x:bounds.midX,y:bounds.midY)) else {continue}
            var parents:[Node] = []
            var ref = node.parent
            while !ref.isEmpty, let p = byRef[ref], parents.count < 42 {
                parents.append(p)
                ref = p.parent
            }
            guard ref.isEmpty, !parents.isEmpty, !parents.contains(where:{ p in
                excluded.contains(p.role) || !p.enabled || p.subrole.lowercased().contains("secure") ||
                ["message_list","chat_bubble","message_body","chat_input","transcript","message_content"].contains(where:p.id.lowercased().contains)
            }) else {continue}
            let list = parents.first { lists.contains($0.role) }
            let tabs = parents.first { ["AXTabGroup","AXSegmentedControl"].contains($0.role) }
            let toolbar = parents.first { $0.role == "AXToolbar" }
            let sidebar = parents.contains { Sidebar.marked(role:$0.role,subrole:$0.subrole,id:$0.id) } ||
                parents.indices.dropFirst().contains { i in
                    guard parents[i].role == "AXSplitGroup", let parts = children[parents[i].ref],
                          let first = Sidebar.firstPane(parts.map(\.role)) else { return false }
                    return parts[first].ref == parents[i-1].ref
                }
            let insideRow = parents.contains { ["AXCell","AXRow","AXListItem"].contains($0.role) }
            let zone:InterfacePlan.Zone
            if node.search {zone = .search}
            else if disclosure {zone = .disclosure}
            else if row, list != nil {zone = sidebar ? .sidebar : .list}
            else if node.role == "AXTab" || node.subrole == "AXTabButton" || (node.role == "AXRadioButton" && tabs != nil) {zone = .tabs}
            else if button && !insideRow {zone = toolbar != nil ? .toolbar : .button}
            else {continue}
            let native = zone == .toolbar && list == nil && tabs == nil && !sidebar &&
                (!node.title.isEmpty || !node.desc.isEmpty) &&
                parents.allSatisfy { ["AXToolbar","AXWindow","AXGroup","AXLayoutArea"].contains($0.role) }
            var label = node.search ? "搜索框" : [node.title,node.desc,(data[index]["help"] as? String ?? "").trimmed].first(where:{!$0.isEmpty}) ?? ""
            if row && label.isEmpty {
                let cells = children[node.ref] ?? []
                let labels = cells + cells.filter { $0.role == "AXCell" }.flatMap {children[$0.ref] ?? []}
                label = labels.first { $0.role == "AXStaticText" && $0.enabled }?.label ?? node.value
            }
            let group = list?.ref ?? tabs?.ref ?? toolbar?.ref ?? node.parent
            items.append(Control(ref:node.ref,parent:node.parent,role:node.role,label:label,group:group,zone:zone,
                frame:bounds,enabled:node.enabled,selected:node.selected || (zone == .tabs && node.value == "1"),
                focused:data[index]["focused"] as? Bool == true,expandable:disclosure || node.role == "AXRow",nativeToolbar:native))
        }
        controls = items
    }

    /// A toolbar may contain a search query, breadcrumb, account or tab strip.
    /// Only short, ordinary button names are shareable. No AXValue, help text,
    /// identifiers, coordinates, document titles or list values are serialized.
    var toolbar:[Control] {
        controls.filter { c in
            c.nativeToolbar && c.enabled && c.role == "AXButton" && (1...28).contains(c.label.count) &&
            c.label.wholeMatch(of:#/[\p{L}\p{Zs}·…-]+/#) != nil && InterfacePlan.safe(c.label) &&
            !["账户","账号","用户","个人","资料","头像","登录","联系人","profile","user","contact","account","avatar","address","sign"].contains(where:c.label.normalized.contains)
        }.sorted { $0.frame.minX < $1.frame.minX }
    }
    static func hints(_ buttons:[Control]) -> [ToolbarHint] {
        buttons.prefix(18).enumerated().map { index,item in
            ToolbarHint(id:"T\(index+1)",label:item.label,type:item.role,selected:item.selected)
        }
    }

    func match(_ step:InterfacePlan.Step,window:CGRect) throws -> Control? {
        let key = WindowCommand.name(step.words)
        var candidates = controls.filter { c in
            if step.zone == .button {return c.button}
            if step.zone == .disclosure {return c.expandable}
            return c.zone == step.zone
        }
        if key.contains("右上角") || key.contains("右下角") { candidates.removeAll { $0.frame.midX <= window.midX } }
        if key.contains("左上角") || key.contains("左下角") { candidates.removeAll { $0.frame.midX >= window.midX } }
        if key.contains("上角") {candidates.removeAll { $0.frame.midY >= window.midY }}
        if key.contains("下角") {candidates.removeAll { $0.frame.midY <= window.midY }}
        if let pos = step.position {
            guard !candidates.isEmpty else {throw Self.missing}
            guard Set(candidates.map(\.group)).count == 1 else { throw Self.ambiguous }
            let horizontal = step.zone == .tabs || step.zone == .toolbar || pos == .left || pos == .right
            candidates.sort { horizontal ? $0.frame.midX < $1.frame.midX : $0.frame.midY < $1.frame.midY }
            let axis = candidates.map { horizontal ? $0.frame.midX : $0.frame.midY }
            guard Set(axis).count == axis.count else {throw Self.ambiguous}
            let index:Int
            switch pos {
            case .index(let i): index = i
            case .last,.right: index = candidates.count-1
            case .left: index = 0
            case .offset(let delta):
                let selected = candidates.indices.filter {candidates[$0].selected}
                guard selected.count == 1 else {throw Self.ambiguous}
                index = selected[0] + delta
            }
            guard candidates.indices.contains(index) else {throw Self.missing}
            candidates = [candidates[index]]
        } else {
            let label = LocalNavigation.buttonKey(step.label)
            candidates.removeAll { !($0.zone == .search && step.zone == .search) && LocalNavigation.buttonKey($0.label) != label }
        }
        guard candidates.count < 2 else {throw Self.ambiguous}
        guard let candidate = candidates.first else {return nil}
        guard candidate.enabled, InterfacePlan.safe(candidate.label) else {throw Self.denied}
        return candidate
    }
}
