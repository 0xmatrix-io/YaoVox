import AppKit

/// Never assume that an AX value is the entire draft just because its last
/// characters look familiar. Account for the old document on *both* sides.
struct UnconfirmedInput:LocalizedError {
    var errorDescription:String? { "已识别，无法确认输入框是否写全。按主页查看全文" }
}

extension LiveFocus {
    @MainActor struct Remainder {
        let original:LiveFocus
        let current:LiveFocus
        let fullText:String
        let tail:String

        func complete() async throws -> Edit {
            _ = try current.checkCaret()
            let edit = try await current.insert(tail,assistant:true,direct:true)
            guard original.remaining(fullText,at:edit.after) == "" else { throw UnconfirmedInput() }
            return Edit(before:original,after:edit.after,time:Date())
        }
    }
    /// A nil result means that the document is unrelated or was edited.
    /// A zero-length remainder means that the entire dictation is present.
    static func missingSuffix(original:String,offset:Int,words:String,current:String,caret:Int,webEditor:Bool = false) -> String? {
        let old = original.utf16, new = current.utf16
        // A contenteditable <p><br></p> can add/drop one placeholder LF.
        // Only allow a complete, normalized match in an initially blank editor.
        // Never infer a missing suffix from the placeholder exception.
        if webEditor, offset == 0, original.isEmpty || original == "\n", !words.isEmpty,
           (caret == new.count || (caret == new.count - 1 && current.hasSuffix("\n"))) {
            let inserted = String(decoding:new.prefix(caret),as:UTF16.self)
            if missingSuffix(original:"",offset:0,words:words,current:inserted,caret:caret) == "" { return "" }
        }
        guard !words.isEmpty, (0...old.count).contains(offset), caret >= offset,
              caret <= new.count, new.count - caret == old.count - offset,
              new.prefix(offset).elementsEqual(old.prefix(offset)),
              new.suffix(new.count-caret).elementsEqual(old.suffix(old.count-offset)) else { return nil }
        let actual = String(decoding:new.dropFirst(offset).prefix(caret-offset),as:UTF16.self)
        func space(_ c:Character) -> Character {
            switch c {
            case "\u{00a0}", "\u{202f}": " "
            case "\r", "\r\n", "\u{2028}": "\n"
            default: c
            }
        }
        var i = words.startIndex
        for ch in actual {
            guard i < words.endIndex, space(ch) == space(words[i]) else { return nil }
            words.formIndex(after:&i)
        }
        return String(words[i...])
    }
    func remaining(_ words:String,at current:LiveFocus) -> String? {
        guard let before = caret, let after = current.caret, sameWindow(current),
              CFEqual(before.field,after.field) else { return nil }
        return Self.missingSuffix(original:before.text,offset:before.offset,words:words,
                                  current:after.text,caret:after.offset,
                                  webEditor:app.bundleIdentifier == ComposerSubmission.codex ||
                                    (before.text == "\n" && isWebEditor(before.field)))
    }
    func stableRemainder(_ words:String) async throws -> Remainder {
        try checkWindow()
        guard let now = Self.capture(), let tail = remaining(words,at:now) else { throw UnconfirmedInput() }
        try await Task.sleep(for:.milliseconds(240))
        _ = try now.checkCaret()
        return Remainder(original:self,current:now,fullText:words,tail:tail)
    }
}

extension Controller {
    /// A long paste may yield a stable prefix, or the next short literal can go
    /// missing in a web editor. Do not send a second paste or retry an empty write.
    func writeSpeech(_ text:String,into original:LiveFocus,assistant:Bool,allowResume:Bool) async throws -> LiveFocus.Edit? {
        do { return try await original.insert(text,assistant:assistant) }
        catch is UnconfirmedInput {
            guard allowResume, liveMode, remote.exclusive else { throw UnconfirmedInput() }
            var repair = try await original.stableRemainder(text)
            guard liveMode,remote.exclusive,!Task.isCancelled else { throw UnconfirmedInput() }
            if !repair.tail.isEmpty && repair.tail != text {
                status = "正在补写剩余 \(repair.tail.count) 字"
                live.hud.show(status,icon:"text.append")
                do { return try await repair.complete() }
                catch is UnconfirmedInput { repair = try await original.stableRemainder(text) }
            }
            if repair.tail.isEmpty { return LiveFocus.Edit(before:original,after:repair.current,time:Date()) }
            guard liveMode, remote.exclusive else { throw UnconfirmedInput() }
            speechTiming += " · 待补 \(repair.tail.count) 字"
            require(.resume(repair),"还有 \(repair.tail.count) 字未写入",sendHint:"中键补写，返回取消")
            return nil
        }
    }
}
