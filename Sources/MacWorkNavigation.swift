// SPDX-License-Identifier: GPL-3.0-only
import AppKit
#if canImport(MacWorkAX)
import MacWorkAX
#endif

/// A single navigation goal. No app registry or stored screen coordinates.
struct MacWorkRequest:Equatable {
    enum Kind { case conversation, row, button, search }
    let bundle:String?
    let kind:Kind
    let name:String
    var sidebarOnly = false

    @MainActor static func parse(_ words:String,resolve:(String)->String?) -> Self? {
        guard words.count <= 96, !words.contains(where:\.isNewline),
              WindowCommand.safeComputerTarget(words,spoken:words,multipleSteps:true) else { return nil }
        var line = words.trimmed.trimmingCharacters(in:CharacterSet(charactersIn:"。！!"))
        let prefix = #/^(?:请你帮我|麻烦你帮我|请帮我|帮我|麻烦|請幫我|幫我|请|請)?\s*(?:在这个窗口里?|在当前窗口里?|这个窗口|当前窗口|在当前应用里?|当前应用)?\s*/#
        if let p = line.prefixMatch(of:prefix) { line = String(line[p.range.upperBound...]) }
        var bundle:String?
        let scoped = #/^(?:在|打开|打開|切到|切换到|进入|用)\s*([\p{L}\p{N}\p{Zs}_.-]{1,30}?)(?:里面|裡面|里|裡|中|[\s，,、]+)\s*(?:然后|然後|再)?\s*(?=点|點|按|选|選|切到|切换到|打开|打開|找|搜|查找|聚焦|定位)/#
        if let match = line.prefixMatch(of:scoped) {
            let app = String(match.1).trimmed
            guard let id = resolve(app), LiveFocus.safeApplication(id) else { return nil }
            bundle = id
            line = String(line[match.range.upperBound...])
        }
        if line.wholeMatch(of:#/(?:聚焦|定位|点|点击|點擊|找到|打开|打開)(?:一下)?(?:这个|当前)?(?:搜索框|搜尋框|搜索栏|搜寻栏|查找框)/#) != nil {
            return Self(bundle:bundle,kind:.search,name:"搜索框")
        }
        let goal = #/
          (点击一下|点击|點擊|点一下|点开|点按|按一下|按下|点|选择|選擇|选中|選中|切到|切换到|打开|打開|找到|查找|搜索|搜尋|找)
          \s*(?:这个|那个)?\s*
          (侧边栏|侧栏|側邊欄|左侧栏|左边栏|导航栏|列表|菜单|选项卡|标签页|分组|会话|會話|对话|聊天|联系人|聯絡人|选项|按钮)?
          (?:里面的|里的|中的|中|里的那个|里的这个|叫做|名为|的)?\s*
          [「“"]?([\p{L}\p{N}\p{Zs}_·.-]{1,54}?)[」”"]?\s*
          (按钮|按鈕|选项|这一项|标签页|选项卡|的会话|的对话)?
          /#
        guard let m = line.wholeMatch(of:goal) else { return nil }
        let verb = WindowCommand.name(String(m.1)), name = String(m.3).trimmed
        let prefixKind = m.2.map { WindowCommand.name(String($0)) }
        let suffix = m.4.map { WindowCommand.name(String($0)) }
        let key = WindowCommand.name(name)
        guard !key.isEmpty, !SpokenTarget.unresolved(name), safeLabel(name),
              !["然后","接着","再","顺便","不要","别","取消","如果","之后","并","帮我","打开","切换","找到","点击",
                "第一个","第二个","最后一个","左边","右边","左侧","右侧","上方","下方","输入框","对话框","按钮",
                "最低价","最便宜","最高价","导出","识别","同时","截图","发消息","给他","或是","一下","搜一下"].contains(where:key.contains)
        else { return nil }
        let kind:Kind
        if prefixKind == "按钮" || suffix == "按钮" {
            kind = .button
        } else if ["会话","对话","聊天","联系人","联络人"].contains(prefixKind) || ["的会话","的对话"].contains(suffix) {
            kind = .conversation
        } else if prefixKind != nil || suffix != nil || ["选中","选择","切到","切换到"].contains(verb) {
            kind = .row
        } else if verb.hasPrefix("点") || verb.hasPrefix("按") {
            kind = .button
        } else { return nil }
        return Self(bundle:bundle,kind:kind,name:name)
    }

    @MainActor static func safeLabel(_ text:String) -> Bool {
        let key = WindowCommand.name(text)
        return WindowCommand.safeComputerTarget(text,spoken:text) &&
            !["移到废纸篓","丢弃","清除","转账","汇款","结账","订阅","购买","签署","交易","下单","发送","上传","发布","共享",
              "分享","保存","撤销","更改","重置","取消","关闭","同意","开启","启用","停用","修改","继续","加入","新建","创建","退出",
              "trash","discard","clear","share","publish","upload","save","reset","enable","disable","agree","accept","transfer",
              "approve","checkout","subscribe","create","continue","close","unlock","cancel","download","openurl","run","start","pay","yes"].contains(where:key.contains)
    }
}

enum MacWorkNavigation {
    typealias Node = MacWorkContact.Node
    struct Match {
        let label:Node
        let action:Node
        var sidebar:Node?
    }

    /// Flat native labels need stronger evidence than pressable rows. Do not
    /// turn web content, headers, editor text, or a row accessory into a click.
    static func flatPane(_ path:[Node],nodes:[Node],marked:Bool) -> Node? {
        guard path.count >= 2, path[0].role == "AXStaticText",
              ["AXGroup","AXScrollArea"].contains(path[1].role),
              !path.contains(where:{["AXWebArea","AXDocument","AXRow","AXCell","AXButton","AXLink","AXListItem"].contains($0.role)})
        else {return nil}
        let siblings = nodes.filter { $0.parent == path[1].ref }
        guard let index = siblings.firstIndex(where:{$0.ref == path[0].ref}),
              siblings.filter({ $0.role == "AXStaticText" && $0.enabled }).count >= 2,
              marked || (index > 0 && siblings[index-1].role == "AXImage" && siblings[index-1].enabled)
        else {return nil}
        return path[1]
    }
    /// Match semantic containers only. Message bodies, text editors and unrelated
    /// static labels are never actionable. A cell and its text count as one row.
    static func match(_ request:MacWorkRequest,in nodes:[Node]) throws -> Match? {
        let byRef = Dictionary(nodes.map { ($0.ref,$0) },uniquingKeysWith:{ a,_ in a })
        let lists = ["AXList","AXTable","AXOutline","AXBrowser","AXTabGroup","AXListBox","AXGrid"]
        let rows = ["AXRow","AXCell","AXListItem","AXRadioButton","AXTab","AXLink","AXButton"]
        var hits = [String:Match]()
        var sidebarHits = [String:Match]()
        for node in nodes where !node.ref.isEmpty && node.enabled {
            guard request.kind == .search ? node.search : matches(node.label,request) else { continue }
            var path = [node]
            var visited:Set<String> = [node.ref]
            while let last = path.last, !last.parent.isEmpty, path.count <= 40,
                  let parent = byRef[last.parent], visited.insert(parent.ref).inserted {
                path.append(parent)
            }
            guard path.last?.parent.isEmpty == true, !path.contains(where:{ p in
                !p.enabled || ["AXSecureTextField","AXSheet","AXDialog"].contains(p.role) ||
                    (["AXTextField","AXTextArea"].contains(p.role) && (request.kind != .search || p.ref != node.ref)) ||
                    ["message_list","chat_bubble","message_body","chat_input","transcript","message_content"].contains(where:p.id.lowercased().contains)
            }) else { continue }
            let marked = path.contains { Sidebar.marked(role:$0.role,subrole:$0.subrole,id:$0.id) }
            let partition = path.indices.dropFirst().contains { i in
                guard path[i].role == "AXSplitGroup" else {return false}
                let parts = nodes.filter { $0.parent == path[i].ref }
                guard let index = Sidebar.firstPane(parts.map(\.role)) else {return false}
                return parts[index].ref == path[i-1].ref
            }
            let navigation = marked || (partition && !path.contains(where:{["AXWebArea","AXDocument"].contains($0.role)}))
            if request.sidebarOnly && !navigation {continue}
            if request.kind == .search {
                hits[node.ref] = Match(label:node,action:node)
                continue
            }
            if navigation, request.kind == .row || request.kind == .conversation,
               let pane = flatPane(path,nodes:nodes,marked:marked) {
                sidebarHits[node.ref] = Match(label:node,action:node,sidebar:pane)
                continue
            }
            let target:Node?
            if request.kind == .button {
                target = path.prefix(3).first { ["AXButton","AXMenuButton","AXPopUpButton"].contains($0.role) }
            } else {
                let inList = path.contains { p in
                    lists.contains(p.role) || ["AXSourceList","AXLandmarkNavigation","AXTabPanel"].contains(p.subrole) ||
                        ["sidebar","navigation","conversation_list","session_list","contact_list","chat_list","thread_list"].contains(where:p.id.lowercased().contains)
                }
                guard inList || navigation else { continue }
                // A nested accessory button (e.g. a row's menu) does not name that row.
                if let row = path.firstIndex(where:{$0.role == "AXRow"}),
                   path[..<row].contains(where:{["AXButton","AXMenuButton","AXPopUpButton"].contains($0.role)}) {continue}
                target = path.first(where:{$0.role == "AXRow"}) ?? path.first(where:{rows.contains($0.role)}) ??
                    (node.role == "AXStaticText" && path.dropFirst().first?.role == "AXList" ? node : nil)
            }
            guard let target, target.enabled, !target.ref.isEmpty,
                  !["AXCloseButton","AXMinimizeButton","AXZoomButton","AXFullScreenButton"].contains(target.subrole),
                  target.label.isEmpty || matches(target.label,request) else { continue }
            let hit = Match(label:node,action:target)
            if navigation && request.kind != .button {sidebarHits[target.ref] = hit}
            else {hits[target.ref] = hit}
        }
        if !sidebarHits.isEmpty {hits = sidebarHits}
        guard hits.count < 2 else { throw Notice("有多个同名项目，请指定更完整的名称") }
        return hits.values.first
    }
    static func matches(_ label:String,_ request:MacWorkRequest) -> Bool {
        let line = request.kind == .conversation ? String(label.prefix(while:{!$0.isNewline})) : label
        if request.kind == .button && ["搜索","帮助","设置","首页","历史记录","书签","偏好设置","预览","侧边栏"].contains(LocalNavigation.buttonKey(request.name)) {
            return LocalNavigation.buttonKey(line) == LocalNavigation.buttonKey(request.name)
        }
        return line.trimmed.compare(request.name,options:[.caseInsensitive,.widthInsensitive]) == .orderedSame
    }

    @MainActor static func run(_ request:MacWorkRequest,in target:SkyTarget,
                               onSearch:(SearchNavigation) -> Void,validate:() throws -> Void) async throws -> String {
        do {
            return try await navigate(request,in:target,onSearch:onSearch,validate:validate)
        } catch let notice as Notice { throw notice }
        catch is CancellationError { throw CancellationError() }
        catch { throw Notice("无法完整核实窗口控件，请检查当前窗口。不会重复操作") }
    }

    @MainActor private static func navigate(_ request:MacWorkRequest,in original:SkyTarget,
                                            onSearch:(SearchNavigation) -> Void,validate:() throws -> Void) async throws -> String {
        #if canImport(MacWorkAX)
        var target = original
        guard let id = target.app.bundleIdentifier, request.bundle == nil || request.bundle == id,
              LiveFocus.safeApplication(id), MacWorkRequest.safeLabel(request.name) else { throw SkyTarget.lost }
        if request.kind == .conversation && !request.sidebarOnly && id == ComposerSubmission.bundle {
            return try await MacWorkContact.open(ConversationLookup(bundle:id,name:request.name),in:target,onSearch:onSearch,validate:validate)
        }
        let pid = target.app.processIdentifier
        func check() throws {
            try Task.checkCancellation()
            try validate()
            try target.validate()
            guard Desktop.foreground(target.app), Desktop.element(target.root,kAXFocusedWindowAttribute) == target.window
            else { throw LiveFocus.changed }
        }
        if request.bundle != nil {
            try validate()
            guard try await WindowSwitch.raiseAfterComputerUse(id,pinned:target) else { throw SkyTarget.lost }
        }
        if request.kind == .search, !request.sidebarOnly, let focus = SearchNavigation.capture(),
           focus.app.processIdentifier == pid, focus.window == target.window {
            try check()
            return "已聚焦搜索框"
        }
        func read() throws -> [Node] {
            try check()
            let nodes = try MacWork.snapshot(window:target.window).map(Node.init)
            try check()
            return nodes
        }
        var initial = try read()
        // A named app may have an auxiliary window in front. Only a unique
        // navigation item can move the request to another window. Never do
        // this for the implicit mic-down target, editors or action buttons.
        if request.bundle != nil, request.kind == .row, try match(request,in:initial) == nil {
            let others = SkyWindow.windows(target.root).filter {
                $0 != original.window && SkyWindow.isUsable($0,pid:pid) &&
                    Desktop.get($0,kAXMinimizedAttribute) as? Bool != true
            }
            guard others.count <= 3 else {throw Notice("窗口较多，请先切到目标窗口")}
            var found:(SkyTarget,AXUIElement)?
            for window in others {
                try check()
                let candidate = SkyTarget(app:original.app,window:window,root:original.root)
                try candidate.validate()
                let nodes = try MacWork.snapshot(window:window).map(Node.init)
                guard let other = try match(request,in:nodes) else {continue}
                guard found == nil, other.sidebar != nil || other.action.role == "AXRow"
                else {throw Notice("无法确定唯一目标，请先切到目标窗口")}
                found = (candidate,try MacWork.element(other.action.ref))
            }
            if let (found,expected) = found {
                try check()
                guard try await WindowSwitch.raiseAfterComputerUse(id,pinned:found) else {throw SkyTarget.lost}
                target = found
                initial = try read()
                guard let fresh = try match(request,in:initial),
                      try MacWork.element(fresh.action.ref) == expected else { throw LiveFocus.changed }
            }
        }
        let originalTitle = Desktop.get(target.window,kAXTitleAttribute) as? String
        guard let hit = try match(request,in:initial) else { throw Notice("当前窗口未找到可操作的「" + request.name + "」") }
        let item = try MacWork.element(hit.action.ref), label = try MacWork.element(hit.label.ref)
        func live(_ element:AXUIElement,_ node:Node) throws {
            var owner:pid_t = 0
            guard AXUIElementGetPid(element,&owner) == .success, owner == pid,
                  Desktop.get(element,kAXRoleAttribute) as? String == node.role,
                  Desktop.get(element,kAXEnabledAttribute) as? Bool != false,
                  Desktop.get(element,"AXHidden") as? Bool != true,
                  Desktop.get(element,"AXProtectedContent") as? Bool != true,
                  let parent = Desktop.element(element,kAXParentAttribute), try MacWork.element(node.parent) == parent else { throw LiveFocus.changed }
            if let window = Desktop.element(element,kAXWindowAttribute), window != target.window { throw SkyTarget.lost }
        }
        try live(item,hit.action)
        try live(label,hit.label)
        guard let bounds = Desktop.composerBounds(item), let window = Desktop.composerBounds(target.window),
              !bounds.isEmpty, window.contains(CGPoint(x:bounds.midX,y:bounds.midY)) else { throw SkyTarget.lost }
        if request.kind == .search {
            guard Desktop.get(item,kAXSubroleAttribute) as? String != "AXSecureTextField" else { throw LiveFocus.changed }
            try check()
            try MacWork.focus(hit.action.ref)
        } else {
            let actual = [kAXTitleAttribute,kAXValueAttribute,kAXDescriptionAttribute].compactMap { Desktop.get(label,$0) as? String }.first(where:{!$0.trimmed.isEmpty}) ?? ""
            guard matches(actual,request), MacWorkRequest.safeLabel(request.name) else { throw LiveFocus.changed }
            if hit.sidebar != nil, initial.contains(where:{ other in
                other.enabled && other.role == "AXStaticText" && matches(other.label,request) &&
                initial.contains(where:{$0.ref == other.parent && $0.role == "AXToolbar" && $0.enabled})
            }) {
                try check()
                return "工具栏已显示「" + request.name + "」，未重复点击"
            }
            if hit.action.selected && Desktop.get(item,kAXSelectedAttribute) as? Bool == true {
                try check()
                return "已选中「" + request.name + "」"
            }
            let actions = try MacWork.actions(hit.action.ref)
            var writable:DarwinBoolean = false
            let selectable = hit.action.role == "AXRow" &&
                AXUIElementIsAttributeSettable(item,kAXSelectedAttribute as CFString,&writable) == .success && writable.boolValue
            try check()
            if selectable { try MacWork.select(hit.action.ref) }
            else if actions.contains(kAXPressAction) { try MacWork.press(hit.action.ref) }
            else if let pane = hit.sidebar {
                let scroll = try MacWork.element(pane.ref)
                let center = CGPoint(x:bounds.midX,y:bounds.midY)
                try live(scroll,pane)
                guard Desktop.element(item,kAXWindowAttribute) == target.window,
                      let column = Desktop.composerBounds(scroll), column.width <= window.width * 0.50,
                      column.midX < window.midX, column.contains(center),
                      (10...80).contains(bounds.height), bounds.width >= 8,
                      Desktop.composerBounds(item) == bounds, NSEvent.pressedMouseButtons == 0,
                      ComposerSubmission.containsHit(item,at:center,pid:pid)
                else {throw Notice("侧栏选项已变化或被遮挡，未点击")}
                try check()
                try MacWork.click(center)
            }
            else { throw Notice("应用未提供选择或点击操作，未发送按键") }
        }
        for attempt in 0...5 {
            if attempt > 0 { try await Task.sleep(for:.milliseconds(70)) }
            try check()
            if request.kind == .search {
                if let f = try MacWork.focused(pid:pid), Node(f).search, try MacWork.element(Node(f).ref) == item {
                    return "已聚焦搜索框"
                }
            } else {
                if Desktop.get(item,kAXSelectedAttribute) as? Bool == true {
                    try live(item,hit.action)
                    try live(label,hit.label)
                    let current = [kAXTitleAttribute,kAXValueAttribute,kAXDescriptionAttribute].lazy
                        .compactMap { Desktop.get(label,$0) as? String }.first(where:{!$0.trimmed.isEmpty})
                    guard let current, matches(current,request) else {throw LiveFocus.changed}
                    let verb = request.kind == .button ? "已点击" : "已选中"
                    return verb + "「" + request.name + "」"
                }
                if originalTitle != request.name, Desktop.get(target.window,kAXTitleAttribute) as? String == request.name {
                    return "已打开「" + request.name + "」"
                }
                // Detect synchronous selection immediately. Only re-scan
                // the whole window for controls confirmed by a new heading.
                guard attempt == 1 || attempt == 5 else {continue}
                let state = try read()
                if hit.sidebar != nil && state.contains(where:{ other in
                    other.enabled && other.role == "AXStaticText" && matches(other.label,request) &&
                    state.contains(where:{$0.ref == other.parent && $0.role == "AXToolbar" && $0.enabled})
                }) {return "工具栏已显示「" + request.name + "」"}
                if state.contains(where:{($0.role == "AXHeading" || $0.id == "current_chat_name_label") && matches($0.label,request)}) &&
                   !initial.contains(where:{($0.role == "AXHeading" || $0.id == "current_chat_name_label") && matches($0.label,request)}) {
                    return "已打开「" + request.name + "」"
                }
                if request.kind == .button { return "已请求点击「" + request.name + "」，请核对结果" }
            }
        }
        if hit.sidebar != nil {return "已请求选择「" + request.name + "」，请核对侧栏"}
        throw Notice("无法核实选中结果，已停止，不重复操作")
        #else
        throw Notice("此版本未包含本机导航")
        #endif
    }
}
