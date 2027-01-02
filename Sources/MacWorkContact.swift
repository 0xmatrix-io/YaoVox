// SPDX-License-Identifier: GPL-3.0-only
import AppKit
#if canImport(MacWorkAX)
import MacWorkAX
#endif

enum MacWorkContact {
    #if canImport(MacWorkAX)
    static let available = true
    #else
    static let available = false
    #endif

    struct Node {
        let ref:String, parent:String, role:String, id:String
        let title:String, value:String, desc:String
        let search:Bool, selected:Bool, enabled:Bool
        let subrole:String
        init(_ data:[String:Any]) {
            func s(_ key:String) -> String { (data[key] as? String ?? "").trimmed }
            ref = s("ref"); parent = s("parent"); id = s("ident"); role = s("role")
            title = s("title"); value = s("value"); desc = s("desc")
            subrole = s("subrole")
            selected = data["selected"] as? Bool == true
            enabled = data["enabled"] as? Bool != false && data["hidden"] as? Bool != true &&
                data["protected"] as? Bool != true
            search = SearchNavigation.isSearch(role:role,subrole:subrole,id:id,hints:[s("placeholder"),desc,title])
        }
        var label:String { !title.isEmpty ? title : (!value.isEmpty ? value : desc) }
    }

    static func hasName(_ text:String,_ name:String) -> Bool {
        // A recent chat may include a time and message preview. Never match
        // anywhere except the complete leading name before a field separator.
        guard !name.isEmpty, text.hasPrefix(name) else { return false }
        let rest = text.dropFirst(name.count)
        return rest.isEmpty || rest.first?.isNewline == true
    }
    static func match(in nodes:[Node],name:String,results:Bool) throws -> Node? {
        let lists = nodes.filter { row in
            if results {
                return ["AXList","AXTable","AXOutline"].contains(row.role) &&
                    ["search","contact","result"].contains(where:row.id.lowercased().contains)
            }
            return row.id == "session_list" && row.role == "AXList"
        }
        let parents = Set(lists.filter { $0.enabled && !$0.ref.isEmpty }.map(\.ref))
        let options = nodes.filter {
            parents.contains($0.parent) && ["AXStaticText","AXCell","AXRow","AXButton"].contains($0.role) &&
                $0.enabled && !$0.ref.isEmpty && hasName($0.label,name)
        }
        guard options.count < 2 else { throw Notice("微信有多个同名结果，请手动选择") }
        return options.first
    }
    static func header(_ nodes:[Node]) -> Node? {
        let headers = nodes.filter { $0.enabled && $0.id == "current_chat_name_label" && $0.role == "AXStaticText" }
        return headers.count == 1 ? headers.first : nil
    }
    static func current(_ nodes:[Node]) -> String? { header(nodes)?.label }

    @MainActor static func open(_ lookup:ConversationLookup,in target:SkyTarget,
                                onSearch:(SearchNavigation) -> Void,validate:() throws -> Void) async throws -> String {
        #if canImport(MacWorkAX)
        guard lookup.bundle == ComposerSubmission.bundle, target.app.bundleIdentifier == lookup.bundle,
              !lookup.name.isEmpty else { throw SkyTarget.lost }
        let pid = target.app.processIdentifier
        var name = lookup.name
        let started = ProcessInfo.processInfo.systemUptime
        var observations = 0
        var presses = 0
        var searched = false
        var verified = false
        defer {
            let elapsed = Int((ProcessInfo.processInfo.systemUptime-started)*1000)
            CodexComputer.log.notice("local-chat observations=\(observations) presses=\(presses) searched=\(searched) verified=\(verified) ms=\(elapsed)")
        }
        func check() throws {
            try Task.checkCancellation()
            try validate()
            try target.validate()
            guard Desktop.foreground(target.app), Desktop.element(target.root,kAXFocusedWindowAttribute) == target.window
            else { throw LiveFocus.changed }
        }
        func read() throws -> [Node] {
            try check()
            observations += 1
            let nodes = try MacWork.snapshot(window:target.window).map(Node.init)
            try check()
            return nodes
        }
        try validate()
        guard try await WindowSwitch.raiseAfterComputerUse(lookup.bundle,pinned:target) else { throw SkyTarget.lost }
        do {
            var nodes = try read()
            if ["文件传输助手","檔案傳輸助手","檔案傳輸"].contains(name),
               nodes.contains(where:{ $0.search && $0.title == "搜尋" }) {
                name = "檔案傳輸"
            }
            let success = "已核实微信会话「" + name + "」"
            var choice = try match(in:nodes,name:name,results:false)
            if current(nodes) == name { verified = true; return success }
            if choice == nil {
                searched = true
                // Use WeChat's own search and require a proven empty search
                // field in the right window before handing over any text.
                try check()
                if let existing = SearchNavigation.capture(), existing.app.processIdentifier == pid,
                   existing.window == target.window {
                    guard existing.query.isEmpty else {throw Notice("微信搜索框已有文字，未覆盖")}
                } else {
                    try Desktop.sendKey(3,flags:.maskCommand,app:target.app)
                }
                var field:Node?
                for attempt in 0...10 {
                    if attempt > 0 { try await Task.sleep(for:.milliseconds(60)) }
                    try check()
                    if let raw = try MacWork.focused(pid:pid) {
                        let node = Node(raw)
                        if node.search { field = node; break }
                    }
                }
                guard let field, field.value.isEmpty else {
                    throw Notice("未核实空白微信搜索框，未输入")
                }
                let focus = try MacWork.element(field.ref)
                if let owner = Desktop.element(focus,kAXWindowAttribute), !CFEqual(owner,target.window) { throw SkyTarget.lost }
                let currentFields = try read().filter { $0.search && $0.value.isEmpty }
                guard try currentFields.contains(where:{ try MacWork.element($0.ref) == focus }),
                      let live = try MacWork.focused(pid:pid), Node(live).search, Node(live).value.isEmpty,
                      try MacWork.element(Node(live).ref) == focus else { throw Notice("微信搜索焦点已变化，未输入") }
                try check()
                try MacWork.setSearch(field.ref,query:name)
                for _ in 0..<2 {
                    try await Task.sleep(for:.milliseconds(100))
                    nodes = try read()
                    guard let focused = try MacWork.focused(pid:pid), Node(focused).search,
                          Node(focused).value == name else { throw Notice("未核实微信搜索词，已停止") }
                    choice = try match(in:nodes,name:name,results:true)
                    if choice != nil { break }
                }
                if choice == nil, let pending = SearchNavigation.capture(),
                   pending.app.processIdentifier == pid, pending.window == target.window,
                   pending.field == focus, pending.query == name {
                    onSearch(pending)
                    return "已搜索「" + name + "」· 上下选择，中键打开"
                }
            }
            guard let choice else { throw Notice("微信没有唯一匹配的联系人，未点击") }
            let titleElement = header(nodes).flatMap {try? MacWork.element($0.ref)}
            let item = try MacWork.element(choice.ref)
            var owner:pid_t = 0
            let actions = try MacWork.actions(choice.ref)
            try check()
            guard AXUIElementGetPid(item,&owner) == .success, owner == pid,
                  let parent = Desktop.element(item,kAXParentAttribute),
                  try MacWork.element(choice.parent) == parent,
                  Desktop.get(item,"AXHidden") as? Bool != true,
                  Desktop.get(item,kAXEnabledAttribute) as? Bool != false,
                  let text = [kAXTitleAttribute,kAXValueAttribute,kAXDescriptionAttribute].lazy.compactMap({
                      Desktop.get(item,$0) as? String }).first(where:{!$0.trimmed.isEmpty}),
                  hasName(text.trimmed,name) else { throw Notice("微信候选已变化，未点击") }
            if actions.contains(kAXPressAction) {
                presses = 1
                try MacWork.press(choice.ref)
            } else {
                guard let rect = Desktop.composerBounds(item), (16...160).contains(rect.height),
                      let frame = Desktop.composerBounds(target.window), frame.contains(rect.centerPoint),
                      NSEvent.pressedMouseButtons == 0, ComposerSubmission.containsHit(item,at:rect.centerPoint,pid:pid)
                else { throw Notice("微信候选被遮挡或不可用，未点击") }
                presses = 1
                try MacWork.click(rect.centerPoint)
            }
            // Poll one verified header while WeChat switches chats. A new
            // element, a detached label or a missing window needs a fresh snapshot.
            for attempt in 0...8 {
                if attempt > 0 { try await Task.sleep(for:.milliseconds(70)) }
                try check()
                if let titleElement, Desktop.element(titleElement,kAXWindowAttribute) == target.window,
                   Desktop.get(titleElement,kAXIdentifierAttribute) as? String == "current_chat_name_label",
                   Desktop.get(titleElement,kAXRoleAttribute) as? String == "AXStaticText",
                   Desktop.get(titleElement,"AXHidden") as? Bool != true,
                   let currentName = [kAXTitleAttribute,kAXValueAttribute,kAXDescriptionAttribute].lazy
                     .compactMap({Desktop.get(titleElement,$0) as? String}).first(where:{!$0.trimmed.isEmpty}),
                   currentName.trimmed == name {
                    try check()
                    verified = true
                    return success
                }
                if attempt == 1 || attempt == 4 || attempt == 8 {
                    if current(try read()) == name { verified = true; return success }
                }
            }
            throw Notice("未核实聊天标题，未重复点击")
        } catch let notice as Notice { throw notice }
        catch is CancellationError { throw CancellationError() }
        catch { throw Notice("无法核实微信控件，已停止，未交给 Codex") }
        #else
        throw Notice("此版本未包含本机导航")
        #endif
    }
}

private extension CGRect {
    var centerPoint:CGPoint { CGPoint(x:midX,y:midY) }
}
