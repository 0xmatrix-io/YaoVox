// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import ApplicationServices

/// Follow the window on an actual D-pad press. Never move focus on activation alone.
@MainActor enum ListNavigation {
    enum Route:Equatable { case keyboard, options }
    static let lists:Set<String> = ["AXOutline","AXTable","AXList","AXListBox","AXBrowser","AXGrid"]

    // When more than one view could own the arrows, require a unique
    // sidebar or a single view with a selection. Never guess by AX order.
    static func best(_ ranks:[Int]) -> Int? {
        guard let top = ranks.max(),ranks.firstIndex(of:top) == ranks.lastIndex(of:top) else { return nil }
        return ranks.firstIndex(of:top)
    }
    static func fallback(role:String,editable:Bool) -> Route {
        if editable || ["AXWebArea","AXGroup","AXWindow","AXScrollArea","AXSplitGroup","AXStaticText","AXButton","AXLink",""].contains(role) {
            return .options
        }
        return .keyboard
    }
    static func listAncestor(_ start:AXUIElement?) -> AXUIElement? {
        var item = start
        for _ in 0..<10 {
            guard let node = item, let role = Desktop.get(node,kAXRoleAttribute) as? String,
                  !["AXWindow","AXApplication","AXWebArea"].contains(role) else { break }
            if lists.contains(role) { return node }
            item = Desktop.element(node,kAXParentAttribute)
        }
        return nil
    }
    // Some lists hold focus on the container while their selection changes.
    // Confirm only a single identified row. Never press Return on the window.
    static func confirmRow(in list:AXUIElement,focus:LiveFocus) throws -> String {
        func selected() -> AXUIElement? {
            for attribute in [kAXSelectedRowsAttribute,kAXSelectedChildrenAttribute] {
                if let rows = Desktop.get(list,attribute) as? [AXUIElement], !rows.isEmpty {
                    return rows.count == 1 ? rows[0] : nil
                }
            }
            return nil
        }
        let root = AXUIElementCreateApplication(focus.app.processIdentifier)
        var pid:pid_t = 0
        guard let row = selected(), let role = Desktop.get(row,kAXRoleAttribute) as? String,
              ["AXRow","AXCell","AXListItem"].contains(role),
              let title = LiveFocus.buttonTitle(row), WindowCommand.safeComputerTarget(title,spoken:title),
              AXUIElementGetPid(row,&pid) == .success, pid == focus.app.processIdentifier,
              Desktop.element(row,kAXWindowAttribute) == focus.window, listAncestor(row) == list,
              Desktop.get(row,kAXEnabledAttribute) as? Bool != false, Desktop.get(row,"AXHidden") as? Bool != true,
              Desktop.element(root,kAXFocusedUIElementAttribute) == list, selected() == row else {
            throw Notice("请在列表中确认当前选项")
        }
        try focus.checkWindow()
        guard AXUIElementPerformAction(row,kAXPressAction as CFString) == .success else {
            throw Notice("未能确认列表操作，未重复执行")
        }
        return title
    }
    private static func candidate(in window:AXUIElement) -> AXUIElement? {
        let deadline = ProcessInfo.processInfo.systemUptime + 0.14
        var queue = [(window,false)], read = 0, seen = Set<AXUIElement>()
        var views = [AXUIElement](), ranks = [Int]()
        while read < queue.count {
            guard read < 140, ProcessInfo.processInfo.systemUptime < deadline else { return nil }
            let (node,inSidebar) = queue[read]
            read += 1
            guard seen.insert(node).inserted,
                  let role = Desktop.get(node,kAXRoleAttribute) as? String else { continue }
            let sidebar = inSidebar || (role != "AXWindow" && Sidebar.marked(role:role,
                subrole:Desktop.get(node,kAXSubroleAttribute) as? String ?? "",
                id:Desktop.get(node,kAXIdentifierAttribute) as? String ?? ""))
            if lists.contains(role) {
                var writable:DarwinBoolean = false
                guard Desktop.get(node,"AXHidden") as? Bool != true,
                      Desktop.get(node,kAXEnabledAttribute) as? Bool != false,
                      Desktop.element(node,kAXWindowAttribute) == window,
                      AXUIElementIsAttributeSettable(node,kAXFocusedAttribute as CFString,&writable) == .success,
                      writable.boolValue else { continue }
                let selected = [kAXSelectedRowsAttribute,kAXSelectedChildrenAttribute].contains {
                    (Desktop.get(node,$0) as? [AXUIElement])?.isEmpty == false
                }
                views.append(node)
                ranks.append((sidebar ? 2 : 0) + (selected ? 1 : 0))
                continue
            }
            guard ["AXWindow","AXGroup","AXSplitGroup","AXScrollArea","AXTabGroup","AXWebArea","AXLayoutArea","AXNavigation","AXLandmarkNavigation"].contains(role) else { continue }
            let visible = Desktop.get(node,kAXVisibleChildrenAttribute) as? [AXUIElement] ?? []
            let children = visible.isEmpty ? (Desktop.get(node,kAXChildrenAttribute) as? [AXUIElement] ?? []) : visible
            guard queue.count + children.count <= 140 else { return nil }
            let split = role == "AXSplitGroup" ? Sidebar.firstPane(children.prefix(16).map {
                Desktop.get($0,kAXRoleAttribute) as? String ?? ""
            }) : nil
            for (index,child) in children.enumerated() {
                queue.append((child,sidebar || index == split))
            }
        }
        return best(ranks).map { views[$0] }
    }
    static func route(in focus:LiveFocus) throws -> Route {
        try focus.checkWindow()
        let root = AXUIElementCreateApplication(focus.app.processIdentifier)
        AXUIElementSetMessagingTimeout(root,0.06)
        let original = Desktop.element(root,kAXFocusedUIElementAttribute)
        let role = original.flatMap { Desktop.get($0,kAXRoleAttribute) as? String } ?? ""
        let field = LiveFocus.focusedField(root)
        for node in [original,field].compactMap({$0}) {
            if Desktop.get(node,"AXProtectedContent") as? Bool == true ||
               (Desktop.get(node,kAXSubroleAttribute) as? String ?? "").lowercased().contains("secure") {
                throw Notice("密码框中不使用方向键导航")
            }
        }
        if field == nil, listAncestor(original) != nil || ["AXRow","AXCell","AXMenu","AXMenuItem","AXRadioButton","AXTabGroup"].contains(role) {
            return .keyboard
        }
        // Prefer a proven sidebar in every app. Preserve the native keyboard
        // handler when a custom conversation list doesn't expose AX focus.
        let fallback:Route = focus.app.bundleIdentifier == ComposerSubmission.bundle ? .keyboard : fallback(role:role,editable:field != nil)
        guard let target = candidate(in:focus.window) else { return fallback }
        try focus.checkWindow()
        guard original == Desktop.element(root,kAXFocusedUIElementAttribute),
              Desktop.element(target,kAXWindowAttribute) == focus.window else { throw LiveFocus.changed }
        let changed = AXUIElementSetAttributeValue(target,kAXFocusedAttribute as CFString,kCFBooleanTrue)
        try focus.checkWindow()
        let current = Desktop.element(root,kAXFocusedUIElementAttribute)
        guard changed == .success, listAncestor(current) == target, LiveFocus.focusedField(root) == nil else { return .options }
        return .keyboard
    }
}
