// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import ApplicationServices

/// Validate a pinned local window without using the current focus.
enum SkyWindow {
    private static func value(_ e:AXUIElement,_ attribute:String) -> CFTypeRef? {
        var result:CFTypeRef?
        guard AXUIElementCopyAttributeValue(e,attribute as CFString,&result) == .success else { return nil }
        return result
    }
    static func windows(_ root:AXUIElement) -> [AXUIElement] {
        value(root,kAXWindowsAttribute) as? [AXUIElement] ?? []
    }
    static func isUsable(_ window:AXUIElement,pid:pid_t) -> Bool {
        var owner:pid_t = 0
        return AXUIElementGetPid(window,&owner) == .success && owner == pid &&
            value(window,kAXRoleAttribute) as? String == kAXWindowRole &&
            (value(window,kAXSubroleAttribute) as? String ?? kAXStandardWindowSubrole) == kAXStandardWindowSubrole &&
            value(window,kAXModalAttribute) as? Bool != true
    }

}

/// For a direct Settings page request, only the named sidebar item is in
/// scope. A similarly named switch, device or search result is never a match.
enum SkySettingsPane:String,Codable {
    case bluetooth, wifi, general, appearance
    var name:String {
        switch self {
        case .bluetooth: "蓝牙"
        case .wifi: "Wi-Fi"
        case .general: "通用"
        case .appearance: "外观"
        }
    }
    private var aliases:[String] {
        switch self {
        case .bluetooth: ["蓝牙","bluetooth"]
        case .wifi: ["wifi","无线局域网"]
        case .general: ["通用","一般","general"]
        case .appearance: ["外观","appearance"]
        }
    }
    private static func fold(_ text:String) -> String {
        let s = text.applyingTransform(.init("Traditional-Simplified"),reverse:false) ?? text
        return s.lowercased().components(separatedBy:CharacterSet.alphanumerics.inverted).joined()
    }
    func matches(_ label:String) -> Bool { aliases.contains(Self.fold(label)) }
    static func request(_ text:String,bundle:String) -> Self? {
        guard bundle == "com.apple.systempreferences" else { return nil }
        // Speech recognition can render 跳到 as 调到. Only accept the entire
        // utterance when the destination is one known sidebar page.
        let pattern = #"^(?:麻烦你帮我|麻烦帮我|请你帮我|请帮我|帮我|麻烦你|请你|请)?(?:在后台|后台)?(?:打开|启动|切换到|切到|进入|在|把)?系统设[置定](?:里面|里|中|的)?(?:然后|再|并)?(?:帮我)?(?:找到|查找|看到|查看|进入|点击|选择|打开|切到|切换到|切换至|调到|跳到|转到|跳转到)?(.+?)(?:的?(?:页面|界面|介面|设置|页|面板))?$"#
        let s = fold(text).replacingOccurrences(of:#"打开系统(?=调到|跳到|切到|切换到|找到|进入)"#,with:"打开系统设置",options:.regularExpression)
        guard let match = try? NSRegularExpression(pattern:pattern).firstMatch(in:s,range:NSRange(s.startIndex...,in:s)),
              let range = Range(match.range(at:1),in:s) else { return nil }
        let label = String(s[range])
        return [Self.bluetooth,.wifi,.general,.appearance].first { $0.aliases.contains(label) }
    }
    private func get(_ e:AXUIElement,_ key:String) -> CFTypeRef? {
        var result:CFTypeRef?
        guard AXUIElementCopyAttributeValue(e,key as CFString,&result) == .success else { return nil }
        return result
    }
    typealias Item = (button:AXUIElement,row:AXUIElement)
    func item(in window:AXUIElement) -> Item? {
        func children(_ e:AXUIElement) -> [AXUIElement] { get(e,kAXChildrenAttribute) as? [AXUIElement] ?? [] }
        var queue = [window]
        var outline:AXUIElement?
        for _ in 0..<200 {
            guard !queue.isEmpty else { break }
            let node = queue.removeFirst()
            if get(node,kAXIdentifierAttribute) as? String == "com.apple.settings.sidebar.collectionView",
               get(node,kAXRoleAttribute) as? String == kAXOutlineRole {
                outline = node
                break
            }
            queue += children(node)
        }
        guard let outline else { return nil }
        let expected = "com.apple.settings." + rawValue
        var match:(AXUIElement,AXUIElement)?
        for row in children(outline) where get(row,kAXRoleAttribute) as? String == kAXRowRole {
            for cell in children(row) {
                for button in children(cell) {
                    let id = get(button,kAXIdentifierAttribute) as? String
                    guard id == expected || (self == .appearance && id?.hasPrefix("com.apple.settings.") == true &&
                        matches((get(button,kAXDescriptionAttribute) as? String) ?? (get(button,kAXTitleAttribute) as? String) ?? "")) else { continue }
                    guard match == nil, get(button,kAXRoleAttribute) as? String == kAXButtonRole else { return nil }
                    match = (button,row)
                }
            }
        }
        return match
    }
    // Reuse the exact sidebar element while waiting for the page to load.
    // Validate the element's identity and ownership on each check.
    func selected(in window:AXUIElement,matching cached:Item? = nil) -> Bool {
        guard let item = cached ?? item(in:window),
              let id = get(item.button,kAXIdentifierAttribute) as? String,
              let owner = get(item.button,kAXWindowAttribute), CFEqual(owner,window),
              get(item.row,kAXSelectedAttribute) as? Bool == true,
              let title = get(window,kAXTitleAttribute) as? String,
              let label = (get(item.button,kAXDescriptionAttribute) as? String) ?? (get(item.button,kAXTitleAttribute) as? String)
        else { return false }
        if self == .appearance { return id.hasPrefix("com.apple.settings.") && matches(label) && matches(title) }
        guard id == "com.apple.settings." + rawValue else { return false }
        // General on macOS 26 can have a permanently blank AX window title.
        // In that case require a single matching selection on the sidebar itself.
        if self == .general, title.isEmpty, matches(label),
           let parent = get(item.row,kAXParentAttribute), CFGetTypeID(parent) == AXUIElementGetTypeID() {
            let outline = parent as! AXUIElement
            guard get(outline,kAXIdentifierAttribute) as? String == "com.apple.settings.sidebar.collectionView",
                  let rows = get(outline,kAXSelectedRowsAttribute) as? [AXUIElement] else { return false }
            return rows.count == 1 && CFEqual(rows[0],item.row)
        }
        return !label.isEmpty && Self.fold(label) == Self.fold(title)
    }
}
