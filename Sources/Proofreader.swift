import Foundation

/// Only explicit local substitutions. One pass, longest match wins, no replacement chains.
struct PersonalWords:Equatable,Sendable {
    private(set) var entries = [String:String]()
    init(_ lines:String = "") {
        for line in lines.split(whereSeparator: \.isNewline).prefix(150) {
            let parts = line.components(separatedBy:"=").map { $0.trimmed }
            guard parts.count == 2, parts.allSatisfy({ (1...40).contains($0.count) &&
                !$0.contains(where:{ "<>|\u{0}\t".contains($0) }) }),parts[0] != parts[1] else { continue }
            entries[parts[0]] = parts[1]
        }
    }
    func apply(_ text:String) -> String {
        guard !entries.isEmpty else { return text }
        let keys = entries.keys.sorted { $0.count > $1.count }
        var input = text[...], result = ""
        while !input.isEmpty {
            if let key = keys.first(where:{input.hasPrefix($0)}), let replacement = entries[key] {
                result += replacement
                input = input.dropFirst(key.count)
            } else { result.append(input.removeFirst()) }
        }
        return result
    }
}

/// Run only on an already classified Chinese dictation. Output stays literal.
enum Proofreader {
    struct Context:Sendable {
        let assistant:Bool
        let previous:String
        let lexicon:PersonalWords
        init(assistant:Bool = false,previous:String = "",lexicon:PersonalWords = PersonalWords()) {
            self.lexicon = lexicon
            self.assistant = assistant
            self.previous = String(previous.suffix(80))
        }
        func prepare(_ input:String) -> String {
            var line = input.replacing(/[ \u{00a0}]+(?=[，。！？；：、])/,with:"")
            line = line.replacing(/([\u{4e00}-\u{9fff}]), *(?=[\u{4e00}-\u{9fff}])/) { String($0.1) + "，" }
                .replacing(/([\u{4e00}-\u{9fff}])\?(?=$|[\u{4e00}-\u{9fff}])/) { String($0.1) + "？" }
            let topic = previous + " " + input
            let speaking = ["听写","聊天","语音","纠错","会话","输入框","口音","语音识别","转文字"].contains(where:topic.contains)
            let art = ["画作","作画","美术","插画","画画","油画","绘图","水彩","画布","图像","图片","画笔","笔刷","素描","色彩","风格","绘画课","绘画能力","绘画功能","画家","画面","绘画技巧","测试绘画的","动漫"].contains(where:topic.contains)
            if !art && (speaking || assistant) {
                // Limit homophone fixes to constructions used for chat sessions.
                line = line.replacing(/((?:测试|对话|聊天|语音|多轮|新建|开启|恢复|删除|切换|历史|当前|上一个|新的|这个|这次))绘画(?=$|[，。！？、；\s]|没有纠错|没纠错|的记录|的消息|没有识别|中断|断了|里有)/) { match in
                    let prefix = String(match.1)
                    if ["这个","这次","新的","当前"].contains(prefix) && !speaking { return String(match.0) }
                    return prefix + "会话"
                }
                line = line.replacingOccurrences(of:"一个测试会话",with:"一次测试会话")
                           .replacingOccurrences(of:"这个会话没有纠错",with:"这次会话没有纠错")
                if ["语音","识别","听写","纠错"].contains(where:topic.contains) {
                    if ["纠错","语音输入","听写","转文字"].contains(where:topic.contains) &&
                       !["看法","观点","理解","认识到","认识的","对这","对此"].contains(where:topic.contains) {
                        line = line.replacing(/(你的|它的|这个)认识呢(?=[？?。！]|$)/) { String($0.1) + "语音识别呢" }
                    }
                    line = line.replacing(/语音认识(?=呢|怎么|出错|有问题|错误|功能|[，。！？]|$)/,with:"语音识别")
                }
            }
            if ["纠错","语音","听写","文案","润色","错别字"].contains(where:topic.contains), !art {
                line = line.replacing(/(?:论色|润瑟)(?=呢|一下|功能|[，。！？]|$)/,with:"润色")
            }
            // Restrict fixes to the relevant sense. A joke or a misused term is valid elsewhere.
            line = line.replacing(/((?:这个|这些|这几个|识别的|识别出来的|输入的|打出来的|打的|写的)?字)权(?=错(?:的|了|啦|啊|掉了|得|[，。！？]|$))/) { String($0.1) + "全" }
            if speaking || ["语音输入","听写","转写","模型","麦克风","遥控器"].contains(where:topic.contains) {
                line = line.replacing(/时别(?=很久|好久|太慢|速度|慢|不准|不出来|错了)/,with:"识别")
            }
            let speechTopic = speaking || ["转写","断字","漏字","断句","错别字","转录"].contains(where:topic.contains)
            if speechTopic || line.contains("老是段字") {
                if !["笑话","搞笑","脱口秀","讲段子","讲个段子","说段子","写段子","段子手","相声","笑点","幽默"].contains(where:topic.contains) {
                    line = line.replacing(/(老是|总是|经常|一直|偶尔|有时|又|会|容易)(?:有)?段(?:字|子)(?=呢|啊|了|的|吗|怎么办|[，。！？、；\s]|$)/) { String($0.1) + "断字" }
                    line = line.replacing(/(语音|听写|转写|输入|识别)段字/,with: { String($0.1) + "断字" })
                }
                line = line.replacing(/(没有|没什么|没|有|起到|起了|发挥|多大|什么)(很大|太大|多大|明显|实际|任何|什么)?(的)?错用(?=[，。！？、；\s]|呢|啊|吗|$)/) {
                    String($0.1) + String($0.2 ?? "") + String($0.3 ?? "") + "作用"
                }
                line = line.replacing(/(纠错|识别|功能|模型)(啊|呢)?[，,]?他(?=其实|好像|没有|有点|是不是|能不能)/) {
                    String($0.1) + String($0.2 ?? "") + "，它"
                }
                if topic.contains("模型") {
                    line = line.replacing(/他是跟模型有关吗/,with:"这跟模型有关吗")
                }
            }
            return lexicon.apply(line)
        }
    }
    static func candidate(_ words:String,editing:Bool,context:Context = Context()) -> String? {
        guard editing, !["原样输入","原樣輸入","听写","聽寫","口令","遥控指令","控制电脑"].contains(where:words.trimmed.hasPrefix),
              case .type(let line) = DictationRoute.classify(words,editing:true),
              !line.trimmed.isEmpty, line.count <= 4096, SpokenText.canEdit(line),
              !line.contains("<|"), !line.contains("|>") else { return nil }
        return context.prepare(line)
    }
}
