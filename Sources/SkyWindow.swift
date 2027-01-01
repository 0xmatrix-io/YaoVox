// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import ApplicationServices

/// Local hand-off to the separate MCP process. Resolve exactly once, then
/// retain the AX element on each side. Never select by the current focus.
struct SkyWindow:Codable,Equatable {
    let bundle:String
    let pid:pid_t
    let launch:Date?
    let frame:CGRect
    let identifier:String?
    let title:String?
    var pane:SkySettingsPane? = nil

    private static func value(_ e:AXUIElement,_ attribute:String) -> CFTypeRef? {
        var result:CFTypeRef?
        guard AXUIElementCopyAttributeValue(e,attribute as CFString,&result) == .success else { return nil }
        return result
    }
    private static func bounds(_ e:AXUIElement) -> CGRect? {
        var p = CGPoint.zero, s = CGSize.zero
        guard let pos = value(e,kAXPositionAttribute), let size = value(e,kAXSizeAttribute),
              CFGetTypeID(pos) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID(),
              AXValueGetValue(pos as! AXValue,.cgPoint,&p), AXValueGetValue(size as! AXValue,.cgSize,&s),
              s.width > 0, s.height > 0 else { return nil }
        return CGRect(origin:p,size:s)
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
    func resolve(in windows:[AXUIElement]) -> AXUIElement? {
        let candidates = windows.filter {
            Self.bounds($0) == frame &&
            (identifier == nil || Self.value($0,kAXIdentifierAttribute) as? String == identifier) &&
            (title == nil || Self.value($0,kAXTitleAttribute) as? String == title)
        }
        guard candidates.count == 1, let result = candidates.first, Self.isUsable(result,pid:pid) else { return nil }
        return result
    }
    static func bind(bundle:String,pid:pid_t,launch:Date?,window:AXUIElement,windows:[AXUIElement]) -> Self? {
        guard let frame = bounds(window) else { return nil }
        let identity = value(window,kAXIdentifierAttribute) as? String
        // Only include a window title when two windows have matching geometry
        // and identifiers. This file stays in the task's private directory.
        for title in [nil, value(window,kAXTitleAttribute) as? String] {
            let key = Self(bundle:bundle,pid:pid,launch:launch,frame:frame,identifier:identity,title:title)
            if let unique = key.resolve(in:windows), CFEqual(unique,window) { return key }
        }
        return nil
    }
}

/// For a direct Settings page request, only the named sidebar item is in
/// scope. A similarly named switch, device or search result is never a match.
enum SkySettingsPane:String,Codable {
    case bluetooth, wifi, general
    var name:String {
        switch self {
        case .bluetooth: "蓝牙"
        case .wifi: "Wi-Fi"
        case .general: "通用"
        }
    }
    private var aliases:[String] {
        switch self {
        case .bluetooth: ["蓝牙","bluetooth"]
        case .wifi: ["wifi","无线局域网"]
        case .general: ["通用","一般","general"]
        }
    }
    private static func fold(_ text:String) -> String {
        let s = text.applyingTransform(.init("Traditional-Simplified"),reverse:false) ?? text
        return s.lowercased().components(separatedBy:CharacterSet.alphanumerics.inverted).joined()
    }
    func matches(_ label:String) -> Bool { aliases.contains(Self.fold(label)) }
    static func request(_ text:String,bundle:String) -> Self? {
        guard bundle == "com.apple.systempreferences" else { return nil }
        let pattern = #"^(?:麻烦你帮我|麻烦帮我|请你帮我|请帮我|帮我|麻烦你|请你|请)?(?:在后台|后台)?(?:打开|启动|切换到|切到|进入|在)?系统设[置定](?:里面|里|中|的)?(?:然后|再|并)?(?:找到|查找|看到|查看|进入|点击|选择|打开|切到|切换到)?(.+?)(?:页面|设置|页|面板)?$"#
        let s = fold(text)
        guard let match = try? NSRegularExpression(pattern:pattern).firstMatch(in:s,range:NSRange(s.startIndex...,in:s)),
              let range = Range(match.range(at:1),in:s) else { return nil }
        let label = String(s[range])
        return [Self.bluetooth,.wifi,.general].first { $0.aliases.contains(label) }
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
                for button in children(cell) where get(button,kAXIdentifierAttribute) as? String == expected {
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
              get(item.button,kAXIdentifierAttribute) as? String == "com.apple.settings." + rawValue,
              let owner = get(item.button,kAXWindowAttribute), CFEqual(owner,window),
              get(item.row,kAXSelectedAttribute) as? Bool == true,
              let title = get(window,kAXTitleAttribute) as? String,
              let label = (get(item.button,kAXDescriptionAttribute) as? String) ?? (get(item.button,kAXTitleAttribute) as? String)
        else { return false }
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
