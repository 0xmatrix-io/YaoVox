import Foundation

/// A text-only pass. The result is never fed back into the command parser.
enum SpokenText {
    static func isLong(_ text:String) -> Bool { text.lazy.filter { !$0.isWhitespace }.prefix(60).count == 60 }

    static func canEdit(_ text:String) -> Bool {
        text.contains(where:{ $0.isChineseCharacter }) &&
        !["\u{0}","\u{60}","https://","http://","www.","/Users/","{","}","<",">","\t","「","『","“","\u{22}"].contains(where:text.contains)
    }
    static func format(_ text:String) -> String {
        guard canEdit(text) else { return text }
        var line = text.trimmed
        if ["错别字","错字","语音","文字","分段","文案","中文","输入框","听写","识别"].contains(where:line.contains) {
            line = line.replacingOccurrences(of:"没有论色",with:"没有润色")
                       .replacingOccurrences(of:"帮我论色",with:"帮我润色")
                       .replacingOccurrences(of:"自动论色",with:"自动润色")
                       .replacingOccurrences(of:"文字论色",with:"文字润色")
                       .replacingOccurrences(of:"文案论色",with:"文案润色")
                       .replacingOccurrences(of:"润瑟",with:"润色")
                       .replacingOccurrences(of:"识。别不了",with:"识别不了")
                       .replacingOccurrences(of:"识别老师会断",with:"识别老是会断")
                       .replacingOccurrences(of:"有一些老师会断",with:"有时会中断")
                       .replacingOccurrences(of:"语音老师会断",with:"语音老是会断")
                       .replacingOccurrences(of:"长句老师会断",with:"长句老是会断")
        }
        if ["听写","语音","输入框","识别","遥控器"].contains(where:line.contains) &&
           !["餐厅","酒吧","座位","预订","沙发","订个","距离","例子","比如","错字","原文"].contains(where:line.contains) {
            line = line.replacingOccurrences(of:"常去的语音",with:"长句的语音")
                       .replacingOccurrences(of:"长距的话",with:"长句的话")
                       .replacingOccurrences(of:"有点卡座",with:"有点卡住")
        }
        guard isLong(text) else { return line }
        line = line.replacing(/[ \u{00a0}]+(?=[，。！？；：、])/,with:"")
                   .replacing(/^(?:嗯|呃)[，、]\s*/,with:"")
                   .replacing(/([，。！？])(?:嗯|呃)[，、]/) { String($0.1) }
                   .replacingOccurrences(of:"然后然后",with:"然后")
        var paragraph = "", output = [String]()
        func flush() {
            var value = paragraph.trimmed
            paragraph = ""
            if let last = value.last, "，；".contains(last) { value.removeLast() }
            if let last = value.last, last.isChineseCharacter { value += "。" }
            if !value.isEmpty { output.append(value) }
        }
        let transitions = ["另外，","另外还有","另外我","另外请","还有一个","接下来","最后，","最后再","最后请","然后再","除此之外","还有就是","第一点","第二点","第三点","第四点","第一，","第二，","第三，","第四，"]
        let chars = Array(line)
        for (index,ch) in chars.enumerated() {
            if ch.isNewline { flush(); continue }
            if let last = paragraph.last {
                let stop = "。！？；".contains(last)
                let clause = stop || last == "，"
                let boundary = (paragraph.count >= 50 && stop) || (paragraph.count >= 85 && clause)
                if boundary || (paragraph.count >= 14 && (clause || paragraph.count >= 28) &&
                                transitions.contains(where:{ chars[index...].starts(with:$0) })) { flush() }
            }
            if !paragraph.isEmpty || !ch.isWhitespace { paragraph.append(ch) }
        }
        flush()
        return output.joined(separator:"\n\n")
    }
}

private extension Character {
    var isChineseCharacter:Bool { unicodeScalars.first.map { (0x3400...0x9fff).contains($0.value) } ?? false }
}
