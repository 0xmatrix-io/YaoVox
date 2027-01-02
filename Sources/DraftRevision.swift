// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import ApplicationServices

/// A separate utterance may refer to the pinned draft. Never send that draft to
/// a service, replace the whole field, or treat a failed edit as dictation.
struct DraftRevision:Equatable {
    enum Source:Equatable { case exact(String), selection, weekday }
    let source:Source
    let replacement:String
    struct Change:Equatable {
        let range:NSRange
        let old:String
        let result:String
    }

    static func parse(_ raw:String,selected:Bool) -> Self? {
        let s = raw.trimmed.trimmingCharacters(in:CharacterSet(charactersIn:"，,。！!？?"))
        guard s.count <= 120 else {return nil}
        // Two adjacent weekday corrections can be a spoken restart. Require
        // both phrases to name the same new day, with no intervening prose.
        if let split = s.firstIndex(where:{"。！？".contains($0)}) {
            let left = String(s[..<split]), right = String(s[s.index(after:split)...])
            guard !right.contains(where:{"。！？".contains($0)}),
                  let first = parse(left,selected:selected),first.source == .weekday,
                  parse(right,selected:selected) == first else {return nil}
            return first
        }
        let lead = #/^(?:请你|请|你)?(?:帮我)?(?:把|将)(?:我(?:说的)?)?(?:这段话)?(?:输入框(?:中|里)?的?|草稿里的?|前面的|前面这个|前面那个|刚才的|刚才那个|刚才输入的|刚才写的)\s*/#
        if let hit = s.prefixMatch(of:lead) {
            let rest = String(s[hit.range.upperBound...])
            if let match = rest.wholeMatch(of:#/[「“"]?([^「」“”"\n，,。！!？?]{1,40}?)[」”"]?\s*(?:给我)?(?:改成|改为|换成|替换成)\s*[「“"]?([^「」“”"\n，,。！!？?]{1,40})[」”"]?/#) {
                let old = String(match.1).trimmed, new = String(match.2).trimmed
                guard !old.isEmpty,!new.isEmpty else {return nil}
                return Self(source:.exact(old),replacement:new)
            }
            if let match = rest.wholeMatch(of:#/(?:改成|换成)?((?:周|星期)[一二三四五六日天])吧?/#) {
                return Self(source:.weekday,replacement:String(match.1))
            }
        }
        if selected,let m = s.wholeMatch(of:#/(?:请|帮我)?(?:把选中的(?:文字|词)?)?(?:改成|换成|替换成|改为)\s*(.{1,40})/#) {
            return Self(source:.selection,replacement:String(m.1).trimmed)
        }
        return nil
    }

    @MainActor func resolve(in text:String,selection:NSRange) throws -> Change {
        guard !replacement.isEmpty, replacement.utf16.count <= 80,
              replacement.rangeOfCharacter(from:LiveFocus.unsafeKeys) == nil,
              let selected = Range(selection,in:text) else {throw Notice("无法核对选区，未改动")}
        let area = selected.isEmpty ? text.startIndex..<text.endIndex : selected
        let range:Range<String.Index>
        switch source {
        case .selection:
            guard !selected.isEmpty,selection.length <= 256 else {throw Notice("请先选中要修改的短语")}
            range = selected
        case .weekday:
            let hits = text[area].matches(of:#/(?:周|星期)[一二三四五六日天](?![一二三四五六七八九十])/#)
            guard hits.count == 1 else {throw Notice("请选中要修改的星期，再说「改成周六」")}
            range = hits[0].range
        case .exact(let old):
            guard let first = text.range(of:old,options:.literal,range:area),text.indices.contains(first.lowerBound)
            else {throw Notice("没有找到「\(old)」，未改动")}
            guard text.range(of:old,options:.literal,range:text.index(after:first.lowerBound)..<area.upperBound) == nil else {
                throw Notice("有多处「\(old)」，请选中一处再说「改成…」")
            }
            range = first
        }
        guard selected.isEmpty || range == selected else {throw Notice("选区与原词不一致，未改动")}
        guard range.lowerBound < range.upperBound,text.indices.contains(range.lowerBound),
              range.upperBound == text.endIndex || text.indices.contains(range.upperBound) else {throw Notice("无法核对原词")}
        return Change(range:NSRange(range,in:text),old:String(text[range]),result:text.replacingCharacters(in:range,with:replacement))
    }
}

extension LiveFocus {
    /// Re-read the selected range as well as the text. A duplicate word elsewhere
    /// in a web composer must never pass just because its spelling is the same.
    func revise(_ request:DraftRevision) async throws -> (LiveFocus,String) {
        guard let pin = caret ?? marked else {throw Self.unavailable}
        let range = NSRange(location:pin.offset,length:pin.length)
        let change = try request.resolve(in:pin.text,selection:range)
        guard change.old != request.replacement else {throw Notice("原文已经是「\(change.old)」")}
        func snapshot() throws -> Caret {
            try Task.checkCancellation()
            try checkWindow()
            guard let current = Self.focusedField(AXUIElementCreateApplication(app.processIdentifier)),
                  CFEqual(pin.field,current), let value = Self.readCaret(current,app,includingSelection:true)
            else {throw Self.changed}
            return value
        }
        func verify(_ selection:NSRange) throws {
            let current = try snapshot()
            guard current.text.utf16.elementsEqual(pin.text.utf16),current.offset == selection.location,
                  current.length == selection.length else {throw Self.changed}
        }
        let literal = app.bundleIdentifier == ComposerSubmission.codex || isWebEditor(pin.field)
        var writable:DarwinBoolean = false
        let native = !literal && AXUIElementIsAttributeSettable(pin.field,kAXSelectedTextAttribute as CFString,&writable) == .success && writable.boolValue
        guard native || (CGPreflightPostEventAccess() && request.replacement.utf16.count <= Self.unicodeLimit) else {
            throw Notice("当前输入框不支持这次替换，草稿已保留")
        }
        try verify(range)
        if change.range != range {
            guard selectRange(pin.field,change.range.location,change.range.length) else {throw Self.unavailable}
            try await Task.sleep(for:.milliseconds(65))
        }
        try verify(change.range)
        if native {
            guard AXUIElementSetAttributeValue(pin.field,kAXSelectedTextAttribute as CFString,
                                               request.replacement as CFString) == .success else {throw Self.unavailable}
        } else {
            try sendLiteral(request.replacement,validate:{try verify(change.range)})
        }
        // Read only after delivery. A stale AX response must never trigger another write.
        var last:Caret?
        for ms in [35,65,100,170,250,360] {
            try await Task.sleep(for:.milliseconds(ms))
            let current = try snapshot()
            if current.length == 0,current.text.utf16.elementsEqual(change.result.utf16),
               last?.same(current) == true {
                return (LiveFocus(app:app,window:window,caret:current,field:current.field),change.old)
            }
            last = current
        }
        throw Notice("未能核对替换结果，请查看输入框，不会重复写入")
    }
}
