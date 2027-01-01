import AppKit
import ApplicationServices

// Raising a window changes its z-order. Keep each surviving window in its old slot.
struct WindowCycle<ID:Hashable> {
    private(set) var order:[ID] = []
    mutating func target(in frontToBack:[ID],current:ID?,step:Int) -> ID? {
        let present = Set(frontToBack)
        order.removeAll { !present.contains($0) }
        var known = Set(order)
        for item in frontToBack where known.insert(item).inserted { order.append(item) }
        guard !order.isEmpty, step == 1 || step == -1 else { return nil }
        guard let current, let index = order.firstIndex(of:current) else {
            return step > 0 ? order.first : order.last
        }
        guard order.count > 1 else { return nil }
        return order[(index + step + order.count) % order.count]
    }
}

extension ButtonCode {
    var windowStep:Int? {
        switch self {
        case .left: -1
        case .right: 1
        default: nil
        }
    }
}

@MainActor final class WindowSwitch {
    private var cycle = WindowCycle<AXUIElement>()
    private struct Target {
        let app:NSRunningApplication
        let root:AXUIElement
        let window:AXUIElement
        let rank:Int
    }
    func reset() { cycle = WindowCycle() }

    // Only use window geometry and ownership. No image capture or window titles.
    private static func visibleFrames() -> [pid_t:[(rank:Int,frame:CGRect)]] {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID)
            as? [[String:Any]] ?? []
        var frames:[pid_t:[(rank:Int,frame:CGRect)]] = [:]
        for (rank,row) in windows.enumerated() {
            guard let pid = row[kCGWindowOwnerPID as String] as? pid_t,
                  pid != ProcessInfo.processInfo.processIdentifier,
                  row[kCGWindowLayer as String] as? Int == 0,
                  (row[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let bounds = row[kCGWindowBounds as String] as? [String:Any],
                  let frame = CGRect(dictionaryRepresentation:bounds as CFDictionary), !frame.isEmpty else { continue }
            frames[pid,default:[]].append((rank,frame))
        }
        return frames
    }

    static func matches(_ frame:CGRect,_ onScreen:CGRect) -> Bool {
        abs(frame.minX - onScreen.minX) <= 4 && abs(frame.minY - onScreen.minY) <= 4 &&
        abs(frame.maxX - onScreen.maxX) <= 4 && abs(frame.maxY - onScreen.maxY) <= 4
    }

    static func normalFrame(_ window:AXUIElement) -> CGRect? {
        let attributes = [kAXRoleAttribute,kAXSubroleAttribute,kAXMinimizedAttribute,kAXModalAttribute,
                          kAXPositionAttribute,kAXSizeAttribute]
        var values:CFArray?
        guard AXUIElementCopyMultipleAttributeValues(window,attributes as CFArray,[],&values) == .success,
              let fields = values as? [AnyObject], fields.count == attributes.count,
              fields[0] as? String == kAXWindowRole,
              (fields[1] as? String ?? kAXStandardWindowSubrole) == kAXStandardWindowSubrole,
              fields[2] as? Bool != true, fields[3] as? Bool != true,
              CFGetTypeID(fields[4]) == AXValueGetTypeID(), CFGetTypeID(fields[5]) == AXValueGetTypeID()
        else { return nil }
        var origin = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(fields[4] as! AXValue,.cgPoint,&origin),
              AXValueGetValue(fields[5] as! AXValue,.cgSize,&size) else { return nil }
        return CGRect(origin:origin,size:size)
    }

    private static func targets() async throws -> [Target] {
        let frames = visibleFrames()
        var result:[Target] = []
        for app in NSWorkspace.shared.runningApplications {
            guard app.activationPolicy == .regular, !app.isHidden, !app.isTerminated,
                  var candidates = frames[app.processIdentifier] else { continue }
            try Task.checkCancellation()
            await Task.yield()
            let root = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(root,0.10)
            guard let windows = Desktop.get(root,kAXWindowsAttribute) as? [AXUIElement] else { continue }
            for win in windows {
                if candidates.isEmpty { break }
                guard let frame = normalFrame(win),
                      let i = candidates.firstIndex(where:{matches(frame,$0.frame)}) else { continue }
                let slot = candidates.remove(at:i)
                result.append(Target(app:app,root:root,window:win,rank:slot.rank))
            }
        }
        return result.sorted { $0.rank < $1.rank }
    }

    func move(_ step:Int) async throws -> String {
        guard AXIsProcessTrusted() else { throw Notice("请先开启辅助功能") }
        guard let origin = NSWorkspace.shared.frontmostApplication else { throw LiveFocus.changed }
        let source = AXUIElementCreateApplication(origin.processIdentifier)
        AXUIElementSetMessagingTimeout(source,0.10)
        let current = Desktop.element(source,kAXFocusedWindowAttribute)
        let windows = try await Self.targets()
        guard let next = cycle.target(in:windows.map(\.window),current:current,step:step),
              let chosen = windows.first(where:{CFEqual($0.window,next)}) else {
            throw Notice(windows.isEmpty ? "当前桌面没有可切换的窗口" : "当前桌面只有这一个窗口")
        }
        try Task.checkCancellation()
        var pid:pid_t = 0
        guard !chosen.app.isTerminated, !chosen.app.isHidden, Self.normalFrame(next) != nil,
              AXUIElementGetPid(next,&pid) == .success, pid == chosen.app.processIdentifier,
              Desktop.foreground(origin), current == Desktop.element(source,kAXFocusedWindowAttribute) else {
            throw LiveFocus.changed
        }
        if !Desktop.foreground(chosen.app) {
            if AXUIElementSetAttributeValue(chosen.root,kAXFrontmostAttribute as CFString,kCFBooleanTrue) != .success {
                _ = chosen.app.activate(options:[])
            }
        }
        AXUIElementSetAttributeValue(next,kAXMainAttribute as CFString,kCFBooleanTrue)
        AXUIElementPerformAction(next,kAXRaiseAction as CFString)
        for _ in 0..<10 {
            if Desktop.foreground(chosen.app),
               let focused = Desktop.element(chosen.root,kAXFocusedWindowAttribute), CFEqual(next,focused) {
                let index = cycle.order.firstIndex(of:next) ?? 0
                return (chosen.app.localizedName ?? "窗口") + "  ·  \(index+1) / \(cycle.order.count)"
            }
            try await Task.sleep(for:.milliseconds(45))
        }
        throw Notice("未能确认切换到目标窗口")
    }
}

extension WindowSwitch {
    /// OpenSkydive retains the original AX window. Native Computer Use can
    /// finish in another window, so only that mode uses the final focus.
    static func raiseAfterComputerUse(_ id:String,pinned:SkyTarget? = nil) async throws -> Bool {
        guard AXIsProcessTrusted(), !id.isEmpty, id != Bundle.main.bundleIdentifier else { return false }
        for attempt in 0..<18 {
            try Task.checkCancellation()
            try pinned?.validate()
            if let pinned, pinned.app.bundleIdentifier != id { return false }
            let matches = pinned.map { [$0.app] } ?? NSRunningApplication.runningApplications(withBundleIdentifier:id).filter { !$0.isTerminated && $0.activationPolicy == .regular }
            guard matches.count <= 1 else { return false }
            if let app = matches.first {
                let root = AXUIElementCreateApplication(app.processIdentifier)
                AXUIElementSetMessagingTimeout(root,0.18)
                if app.isHidden { _ = app.unhide() }
                if let pinned {
                    AXUIElementSetAttributeValue(pinned.window,kAXMainAttribute as CFString,kCFBooleanTrue)
                }
                if !Desktop.foreground(app), attempt % 5 == 0 {
                    _ = app.activate(options:[])
                    AXUIElementSetAttributeValue(root,kAXFrontmostAttribute as CFString,kCFBooleanTrue)
                }
                var target = pinned?.window ?? Desktop.element(root,kAXFocusedWindowAttribute) ?? Desktop.element(root,kAXMainWindowAttribute)
                if target == nil, let windows = Desktop.get(root,kAXWindowsAttribute) as? [AXUIElement], windows.count == 1 {
                    target = windows.first
                }
                var pid:pid_t = 0
                if let target, AXUIElementGetPid(target,&pid) == .success, pid == app.processIdentifier {
                    if (Desktop.get(target,kAXMinimizedAttribute) as? Bool) == true {
                        AXUIElementSetAttributeValue(target,kAXMinimizedAttribute as CFString,kCFBooleanFalse)
                    }
                    AXUIElementSetAttributeValue(target,kAXMainAttribute as CFString,kCFBooleanTrue)
                    AXUIElementPerformAction(target,kAXRaiseAction as CFString)
                    try await Task.sleep(for:.milliseconds(85))
                    if Desktop.foreground(app), let focused = Desktop.element(root,kAXFocusedWindowAttribute),
                       CFEqual(target,focused), (Desktop.get(target,kAXMinimizedAttribute) as? Bool) != true,
                       !app.isHidden { return true }
                    continue
                }
            }
            try await Task.sleep(for:.milliseconds(75))
        }
        return false
    }
}
