// SPDX-License-Identifier: GPL-3.0-only
import AppKit
#if canImport(MacWorkAX)
import MacWorkAX
#endif

/// Keep literal message text on the device after transcription. The planner
/// gets the lookup only. The recipient must agree with the original words.
struct SpokenDraft:Equatable {
    let lookup:String
    let recipient:String
    let body:String

    @MainActor static func parse(_ speech:String) -> Self? {
        guard speech.count <= 500,!speech.contains(where:\.isNewline),!SpokenTarget.cancelled(speech),
              let split = speech.firstMatch(of:#/[\s，,、。]*(?:然后|再)?(?:给他|给她)?(?:发送一句|发一句|发送一条消息|发一条消息|发送消息|发送|發送一句|發送)[\s：:，,]*/#)
        else {return nil}
        let lookup = String(speech[..<split.range.lowerBound]).trimmed
        var body = String(speech[split.range.upperBound...]).trimmed
        guard let target = ConversationLookup.parse(lookup,resolve:{_ in nil}),
              target.bundle == ComposerSubmission.bundle, !SpokenTarget.unresolved(target.name),
              MacWorkRequest.safeLabel(target.name), !body.isEmpty,
              !["不要","先别","别发","不用","取消","发给","转账","再发","然后","验证码","密码","密钥"].contains(where:speech.contains)
        else {return nil}
        if let quoted = body.wholeMatch(of:#/[「“"](.+?)[」”"]。?/#) {body = String(quoted.1).trimmed}
        guard !WindowCommand.name(body).isEmpty, !body.unicodeScalars.contains(where:CharacterSet.controlCharacters.contains)
        else {return nil}
        return Self(lookup:lookup,recipient:target.name,body:body)
    }

    @MainActor func accepts(_ plan:LocalNavigation) -> Bool {
        guard plan.bundle == ComposerSubmission.bundle,case .macWork(let goal) = plan.action else {return false}
        return goal.kind == .conversation && goal.name == recipient
    }

    @MainActor func verify(_ focus:LiveFocus) throws {
        #if canImport(MacWorkAX)
        try focus.checkWindow()
        guard focus.app.bundleIdentifier == ComposerSubmission.bundle, SearchNavigation.capture() == nil,
              let nodes = try? MacWork.snapshot(window:focus.window).map(MacWorkContact.Node.init),
              MacWorkContact.current(nodes) == recipient
        else {throw Notice("未核实收件人，未发送")}
        _ = try MacWorkContact.match(in:nodes,name:recipient,results:false)
        try focus.checkWindow()
        #else
        throw LiveFocus.changed
        #endif
    }
}

extension Controller {
    func stageDraft(_ draft:SpokenDraft,window:AXUIElement,validate:() throws -> Void) async throws -> String {
        try validate()
        guard let original = LiveFocus.capture(readText:false),original.window == window else {throw LiveFocus.changed}
        try draft.verify(original)
        let input = try await original.focusInput()
        try validate()
        try draft.verify(input)
        guard let caret = input.caret, caret.text.isEmpty, input.isComposer,
              Desktop.get(caret.field,kAXIdentifierAttribute) as? String == "chat_input_field"
        else {throw Notice("未找到空白聊天框，未覆盖草稿")}
        let edit = try await input.insert(draft.body,direct:true)
        try validate()
        try draft.verify(edit.after)
        guard edit.after.caret?.text == draft.body else {throw Notice("请核对草稿，未发送")}
        live.remember(edit)
        let hint = "已写入「" + draft.recipient + "」的草稿"
        guard canSubmit(edit.after), confirmKeyName != "未分配" else {return hint + "，请手动发送"}
        require(.message(edit.after,draft),hint,sendHint:"核对后按中键发送")
        return status
    }
}
