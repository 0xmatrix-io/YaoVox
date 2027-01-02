// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

/// Only for presentation. The editor, clipboard and command parser use plain text.
struct CaptionRevision:Equatable {
    enum Kind { case unchanged, removed, added }
    struct Run:Equatable {
        let kind:Kind
        var text:String
    }
    let final:String
    let runs:[Run]

    init(original:String,final:String) {
        self.final = final
        guard original != final else { runs = [Run(kind:.unchanged,text:final)];return }
        let before = Self.tokens(original), after = Self.tokens(final)
        // Bound worst-case work for a wholesale rewrite of a very long recording.
        guard before.count <= 2800, after.count <= 2800 else {
            runs = [Run(kind:.unchanged,text:final)]
            return
        }
        let delta = after.difference(from:before)
        var removed = Set<Int>(), added = Set<Int>()
        for change in delta {
            switch change {
            case let .remove(i,_,_): removed.insert(i)
            case let .insert(i,_,_): added.insert(i)
            }
        }
        var result:[Run] = []
        func append(_ kind:Kind,_ text:String) {
            if result.last?.kind == kind { result[result.count-1].text += text }
            else { result.append(Run(kind:kind,text:text)) }
        }
        var i = 0, j = 0
        while i < before.count || j < after.count {
            if removed.contains(i) { append(.removed,before[i]);i += 1 }
            else if added.contains(j) { append(.added,after[j]);j += 1 }
            else { append(.unchanged,after[j]);i += 1;j += 1 }
        }
        runs = result
    }

    // Keep Latin words and quantities such as 80ms together. Chinese punctuation
    // and extended grapheme clusters can each be changed independently.
    private static func tokens(_ text:String) -> [String] {
        var result:[String] = [], word = ""
        for c in text {
            if c.isASCII && (c.isLetter || c.isNumber) { word.append(c);continue }
            if !word.isEmpty { result.append(word);word = "" }
            result.append(String(c))
        }
        if !word.isEmpty { result.append(word) }
        return result
    }

    func marked(dark:Bool,limit:Int? = nil) -> AttributedString {
        var result = AttributedString()
        var skip = limit.map { max(0,runs.reduce(0) { $0 + $1.text.count } - $0) } ?? 0
        for run in runs {
            if skip >= run.text.count { skip -= run.text.count;continue }
            var part = AttributedString(run.text.dropFirst(skip))
            skip = 0
            switch run.kind {
            case .unchanged: break
            case .removed:
                part.foregroundColor = (dark ? Color.white : Color.black).opacity(dark ? 0.56 : 0.41)
                part.strikethroughStyle = Text.LineStyle(pattern:.solid,color:dark
                    ? Color(red:1,green:0.61,blue:0.55) : Color(red:0.85,green:0.42,blue:0.38))
            case .added:
                part.backgroundColor = Color(red:1,green:0.89,blue:0.53)
                part.foregroundColor = Color(red:0.24,green:0.2,blue:0.09)
            }
            result.append(part)
        }
        return result
    }
}

/// The marked and clean versions share one footprint so the panel stays put.
struct VoiceCaption:View {
    let text:String
    let revision:CaptionRevision?
    let width:CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var clean = false

    var body:some View {
        ZStack(alignment:.topLeading) {
            if let revision {
                Text(revision.marked(dark:true,limit:150)).opacity(clean ? 0 : 1)
            }
            Text(verbatim:String(text.suffix(150))).opacity(clean || revision == nil ? 1 : 0)
        }
        .font(.system(size:15,weight:.medium)).foregroundStyle(.white)
        .lineLimit(revision == nil ? 3 : 5).truncationMode(.head).lineSpacing(4)
        .frame(width:width-28,alignment:.leading).padding(.horizontal,14).padding(.vertical,10)
        .voiceGlass(in:RoundedRectangle(cornerRadius:17,style:.continuous))
        .accessibilityElement(children:.ignore).accessibilityLabel(Text(verbatim:text))
        .task(id:revision) {
            clean = false
            guard revision != nil else { return }
            do { try await Task.sleep(for:.milliseconds(2150)) } catch { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration:0.20)) { clean = true }
        }
    }
}
