// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// A final, explicit self-correction belongs only to the current dictation.
/// Never search the editor, send a shortcut, or turn revised text into a command.
enum SpokenRevision {
    static func apply(_ raw:String) -> String? {
        guard raw.count <= 12000 else {return nil}
        let token = #"(?:[「“"]([^「」“”"\n]{1,32})[」”"]|([\p{L}\p{N}_.-]{1,14}))"#
        let separator = #"[\s，,。！？!、；;…]*"#
        let cue = #"(?:这个|這個|刚才那个|刚才的|剛才的|前面那个|前面这个|前面這個|前面那個|前面的)"#
        let verb = #"(?:是)?(?:要)?(?:改成|改为|改為|换成|換成)"#
        let lead = #"(?:请你|請你|请|請|你)?(?:帮我|幫我)?(?:把|将|將)\s*(?:我(?:说的|說的)?)?\s*"#
        let forward = "(?:" + lead + ")?" + cue + #"\s*"# + token + #"\s*"# + verb + #"\s*"# + token
        let reverse = cue + #"\s*"# + verb + #"\s*"# + token + #"[\s，,。；;…]+"# + cue + #"\s*"# + token
        for (pattern,reversed) in [(reverse,true),(forward,false)] {
            guard let regex = try? NSRegularExpression(pattern:pattern + separator + "$"),
                  let match = regex.firstMatch(in:raw,range:NSRange(raw.startIndex...,in:raw)),
                  let scope = Range(match.range,in:raw),scope.lowerBound != raw.startIndex else {continue}
            func part(_ n:Int) -> String {
                [n,n+1].compactMap {Range(match.range(at:$0),in:raw)}.map {String(raw[$0]).trimmed}.first ?? ""
            }
            let old = part(reversed ? 3 : 1)
            let new = part(reversed ? 1 : 3)
            var base = String(raw[..<scope.lowerBound]).trimmed
            guard !old.isEmpty, !new.isEmpty, !base.isEmpty else {return nil}
            let cueText = raw[scope]
            guard (old.count == 1 && new.count == 1) || cueText.contains("刚才") ||
                cueText.contains("剛才") || cueText.contains("前面") || match.range(at:reversed ? 3 : 1).location != NSNotFound else {return nil}
            // Drop a preceding false start only if it names the very same term.
            // Keep the original recording intact when the actual target is ambiguous.
            if !reversed && cueText.contains("前面") {
                let redo = #"(?<![^，,。！？!?])\s*(?:我(?:想|要|想要))?把"# + cue + #"\s*"# +
                    NSRegularExpression.escapedPattern(for:old) + #"\s*(?:给|給)?改了"# + separator + "$"
                if let start = base.range(of:redo,options:.regularExpression) {
                    base.removeSubrange(start)
                }
            }
            let aliases = ["零":"0","一":"1","二":"2","三":"3","四":"4","五":"5","六":"6","七":"7","八":"8","九":"9"]
            let digit = aliases[old] ?? old
            let candidates = Set([old,digit] + aliases.filter { $0.value == digit }.map(\.key))
            var found:[Range<String.Index>] = []
            for word in candidates {
                var start = base.startIndex
                while start < base.endIndex, let r = base.range(of:word,options:[.caseInsensitive,.widthInsensitive],range:start..<base.endIndex) {
                    let before = base[..<r.lowerBound].last
                    let after = base[r.upperBound...].first
                    func joined(_ c:Character?) -> Bool {
                        guard let c else {return false}
                        if word.first?.isNumber == true && c.isNumber {return true}
                        return word.first?.isASCII == true && c.isASCII && (c.isNumber || c.isLetter || c == "_")
                    }
                    if !joined(before) && !joined(after) {found.append(r)}
                    if found.count > 1 {return raw}
                    start = base.index(after:r.lowerBound)
                }
            }
            guard let range = found.first else {return raw}
            let shortcut = base[..<range.lowerBound].range(of:#"(?i)(?:command|cmd|⌘)\s*[+＋]\s*(?:shift|⇧)\s*[+＋]\s*$"#,options:.regularExpression)
            if let shortcut,new.count == 1,new.first?.isASCII == true {
                base.replaceSubrange(shortcut.lowerBound..<range.upperBound,with:"Command + Shift + " + new.uppercased())
            } else {
                base.replaceSubrange(range,with:new)
            }
            return base.trimmingCharacters(in:CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn:"，,、")))
        }
        return nil
    }
}
