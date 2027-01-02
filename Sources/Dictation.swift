import Foundation

/// The transcript is final. Only explicit local control phrases can override typing.
enum DictationRoute {
    static func smart(original:String,edited:String) -> MacAction? {
        guard case .type(let raw) = classify(original,editing:true,polish:false),
              raw == original, !original.trimmed.isEmpty else { return nil }
        if let corrected = SpokenRevision.apply(original) {return .type(corrected)}
        guard !edited.trimmed.isEmpty else { return .invalid("整理结果为空，未写入。原稿已保留") }
        return .type(edited)
    }
    static func classify(_ line:String, editing:Bool,polish:Bool = true,targets:[String] = []) -> MacAction {
        let words = line.trimmed
        func strip(_ prefix:String) -> String? {
            guard words.hasPrefix(prefix) else { return nil }
            return String(words.dropFirst(prefix.count).drop(while:{ $0.isWhitespace || "，,：:、。".contains($0) })).trimmed
        }
        if let literal = strip("听写") ?? strip("聽寫") ?? strip("原样输入") ?? strip("原樣輸入") {
            return literal.isEmpty ? .invalid("请在「听写」后说出内容") : .type(literal)
        }
        if let command = strip("口令") ?? strip("遥控指令") ?? strip("控制电脑") {
            let action = MacAction.parse(command,targets:targets)
            if case .type(let text) = action, text != "\n", text != "\n\n" {
                return .invalid("没有匹配到口令，未执行")
            }
            return action
        }
        let action = MacAction.parse(words,targets:targets)
        switch action {
        case .undo, .cancel: return action
        case .type(let text) where text == "\n" || text == "\n\n": return action
        default: return editing ? .type(polish ? SpokenText.format(line) : line) : action
        }
    }
}
