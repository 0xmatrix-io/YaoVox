// SPDX-License-Identifier: GPL-3.0-only
import AppKit
#if canImport(DiveSkyCore)
import DiveSkyCore
#endif

/// DiveSky resolves a complete navigation sequence. Only local navigation
/// actions cross the boundary into the pinned YaoVox window.
struct DiveSkyNavigation:Equatable {
    #if canImport(DiveSkyCore)
    static let available = true
    #else
    static let available = false
    #endif
    enum Step:Equatable {
        case arrow(ButtonCode)
        case press(String)
    }
    let steps:[Step]
    private init(_ steps:[Step]) { self.steps = steps }

    static func explicit(_ words:String) -> String? {
        guard let prefix = words.range(of:#"^\s*本\s*[机機]\s*[连連]\s*按[，,、\s]*"#,options:.regularExpression) else { return nil }
        return String(words[prefix.upperBound...])
    }

    /// Translate a narrow set of direction words, never drop an unknown clause.
    /// Let IntentRouter parse conjunctions, counts and action order.
    static func translate(_ words:String) -> String? {
        guard (1...120).contains(words.count), !words.contains(where:\.isNewline) else { return nil }
        let text = words.applyingTransform(.init("Traditional-Simplified"),reverse:false) ?? words
        if text.allSatisfy(\.isASCII) {
            let line = text.lowercased().trimmed
            guard line.range(of:#"^(?:go |move |press )?(?:up|down|left|right)\b"#,options:.regularExpression) != nil else {return nil}
            return line
        }
        var line = text.replacingOccurrences(of:" ",with:"").trimmingCharacters(in:CharacterSet(charactersIn:"。！."))
        line = line.replacingOccurrences(of:#"^(?:请帮我|帮我|请)?(?:先|依次)?"#,with:"",options:.regularExpression)
        // Apple can return a single uninterrupted sentence without commas.
        line = line.replacingOccurrences(of:#"(?<=[次格步下上左右])(?=向[上下左右]|往[上下左右]|点击)"#,
                                         with:",",options:.regularExpression)
        let parts = line.replacingOccurrences(of:#"(?:[，,、](?:然后再|然后|接着|最后再|最后|再)?|然后再|然后|接着|最后再|最后|再)"#,
                                              with:",",options:.regularExpression).components(separatedBy:",")
        var translated = [String]()
        for part in parts {
            if let m = part.wholeMatch(of:/(?:向|往|按)?([上下左右])(?:移|移动|按|键)?(?:([一二两三四五六七八1-8])(?:次|格|下|步)?)?/),
               let dir = ["上":"up","下":"down","左":"left","右":"right"][String(m.1)] {
                let count = m.2.map { ["一":1,"两":2,"二":2,"三":3,"四":4,"五":5,"六":6,"七":7,"八":8][String($0)] ?? Int($0) ?? 0 } ?? 1
                translated.append(dir + (count == 1 ? "" : " \(count) times"))
            } else if let m = part.wholeMatch(of:/(?:点击|点一下|点|选择)(预览|搜索|帮助)(?:按钮)?/) {
                translated.append("click "+m.1)
            } else { return nil }
        }
        return translated.joined(separator:" then ")
    }

    static func parse(_ words:String) -> Self? {
        #if canImport(DiveSkyCore)
        guard let text = translate(words),
              case .direct(let actions) = IntentRouter.route(text), (2...8).contains(actions.count) else { return nil }
        var steps = [Step]()
        for (i,action) in actions.enumerated() {
            switch action {
            case .key(.up): steps.append(.arrow(.up))
            case .key(.down): steps.append(.arrow(.down))
            case .key(.left): steps.append(.arrow(.left))
            case .key(.right): steps.append(.arrow(.right))
            case .press(let label) where i == actions.count - 1:
                guard let key = ["预览":"预览","搜索":"搜索","帮助":"帮助","preview":"预览","search":"搜索","help":"帮助"][label] else {return nil}
                steps.append(.press(key))
            default: return nil
            }
        }
        return Self(steps)
        #else
        return nil
        #endif
    }

    @MainActor func execute(in focus:LiveFocus,validate:() throws -> Void) async throws {
        let root = AXUIElementCreateApplication(focus.app.processIdentifier)
        AXUIElementSetMessagingTimeout(root,0.1)
        func check() throws {
            try Task.checkCancellation()
            try validate()
            try focus.checkWindow()
            guard let id = focus.app.bundleIdentifier, LiveFocus.safeApplication(id),
                  CGEventSource.flagsState(.combinedSessionState).intersection([.maskCommand,.maskControl,.maskAlternate,.maskShift]).isEmpty,
                  LiveFocus.focusedField(root) == nil,
                  let active = Desktop.element(root,kAXFocusedUIElementAttribute),
                  let role = Desktop.get(active,kAXRoleAttribute) as? String,
                  ["AXWindow","AXGroup","AXWebArea","AXScrollArea","AXTable","AXList","AXGrid","AXOutline",
                   "AXRow","AXCell","AXButton","AXListBox","AXListItem","AXBrowser","AXStaticText"].contains(role),
                  active == focus.window || Desktop.element(active,kAXWindowAttribute) == focus.window,
                  Desktop.get(active,"AXProtectedContent") as? Bool != true,
                  Desktop.get(active,"AXEditable") as? Bool != true,
                  Desktop.get(focus.window,kAXModalAttribute) as? Bool != true,
                  (Desktop.get(focus.window,"AXSheets") as? [AXUIElement] ?? []).isEmpty else {
                throw Notice("请松开组合键并聚焦目标列表，连续导航已停止")
            }
        }
        for (index,step) in steps.enumerated() {
            if index > 0 { try await Task.sleep(for:.milliseconds(85)) }
            try check()
            switch step {
            case .arrow(let direction):
                guard let (code,flags) = LiveFocus.moveKey(direction) else { throw LiveFocus.changed }
                try Desktop.sendKey(code,flags:flags,app:focus.app)
            case .press(let label):
                let buttons = try await LiveFocus.buttons(in:focus.window,validate:check)
                let matching = buttons.filter { LocalNavigation.buttonKey($0.name) == label }
                guard matching.count == 1, let match = matching.first,
                      let name = LiveFocus.buttonTitle(match.element), LocalNavigation.buttonKey(name) == label,
                      WindowCommand.safeComputerTarget(name,spoken:name) else {
                    throw Notice("没有唯一的「"+label+"」按钮，连续导航已停止")
                }
                try check()
                let target = SkyTarget(app:focus.app,window:focus.window,root:root)
                try target.pressNavigation(match.element)
            }
        }
    }
}
