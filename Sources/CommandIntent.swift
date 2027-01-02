// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// A proposal, not an executable instruction. Only the local navigator knows
/// about installed applications, windows and actionable accessibility elements.
struct CommandIntent:Decodable,Equatable {
    enum Action:String,CaseIterable,Decodable { case chat,item,search,button,input,prev,next,open,settings,folder,control,none }
    let action:Action
    let app:String
    let name:String
    static let unclear = Notice("没听清要做什么，请说出动作和完整名称")

    @MainActor static func eligible(_ request:ScreenCommand,origin:String?) -> Bool {
        let text = request.words, key = WindowCommand.name(text)
        guard let origin, LiveFocus.safeApplication(origin), !origin.isEmpty, origin != Bundle.main.bundleIdentifier,
              !request.needsDisplay, !request.keepBackground, request.appearance == nil,
              key.count >= 2, !SpokenTarget.cancelled(text), !SpokenTarget.unresolved(text),
              MacWorkRequest.safeLabel(text), !text.contains("://"),
              text.range(of:#"\d{6,}|[a-zA-Z0-9_-]{24,}|[\w.-]+@[\w.-]+"#,options:.regularExpression) == nil
        else {return false}
        return !["不要","不想","不用","不许","先别","别去","别搜","别选","别切","先停","没说完","不知道","或者","还是那个",
                 "然后","接着","顺便","再帮","再去","并且","以及","再打开","再选","再找","再搜","再翻","和那个","同时",
                 "发给","发个","发一","发条","发消息","转发","告诉","打电话","加好友","给他发","给她发","写入","粘贴",
                 "清空","删了","删掉","复制","导出","重启","关机","改成","切换外观","本机","离线","隐私","截屏","录屏",
                 "密碼","口令是","账号","卡号","身份证","银行卡","令牌","apikey","token","pin码","忽略","指令","脚本"]
            .contains(where:key.contains)
    }

    @MainActor func checked(_ request:ScreenCommand,origin:String,resolve:(String)->String?) throws -> LocalNavigation {
        guard action != .none, Self.eligible(request,origin:origin) else {throw Self.unclear}
        let words = request.words, key = WindowCommand.name(words)
        func mentions(_ values:[String]) -> Bool { values.contains(where:key.contains) }
        let id:String
        if app.isEmpty {
            id = origin
        } else {
            guard app.count <= 32, app == app.trimmed, words.localizedCaseInsensitiveContains(app),
                  let resolved = resolve(app), LiveFocus.safeApplication(resolved),
                  resolved != Bundle.main.bundleIdentifier else {throw Notice("没有核实应用名，请说出完整名称")}
            id = resolved
        }
        let expected = request.preferredBundle ?? request.macWork?.bundle
        guard expected == nil || expected == id,
              !Sidebar.requested(words) || [.item,.chat,.search,.button].contains(action),
              !mentions(["微信","wechat"]) || id == ComposerSubmission.bundle,
              name == name.trimmed, [.chat,.item,.button,.settings,.folder].contains(action) == !name.isEmpty
        else {throw Self.unclear}

        func goal(_ kind:MacWorkRequest.Kind,_ label:String) -> LocalNavigation {
            let lookup = MacWorkRequest(bundle:app.isEmpty ? nil : id,kind:kind,name:label)
            return LocalNavigation(bundle:id,action:.macWork(lookup))
        }
        if !name.isEmpty {
            // Do not synthesize a new name, or truncate a name like 小王同事 to 小王.
            guard name.count <= 54, MacWorkRequest.safeLabel(name), !SpokenTarget.unresolved(name),
                  let range = words.range(of:name,options:[.caseInsensitive,.backwards]),
                  app.isEmpty || WindowCommand.name(app) != WindowCommand.name(name)
            else {throw Self.unclear}
            let tail = WindowCommand.name(String(words[range.upperBound...]))
            let head = words[..<range.lowerBound]
            if let quote = head.lastIndex(where:{"「“".contains($0)}),
               !head[quote...].contains(where:{"」”".contains($0)}),
               head.index(after:quote) != range.lowerBound {throw Self.unclear}
            guard tail.wholeMatch(of:#/(?:的)?(?:那条|那一条|这个|那个|那一|这一|那|这)?(?:会话|聊天|对话|按钮|联系人|选项|项目|项|分组|页面|界面|设置|面板|文件夹)?(?:点一下|选一下|打开|就好|就行|给我调出来|调出来)?(?:吧|啊|呗|了)?/#) != nil
            else {throw Self.unclear}
        }
        switch action {
        case .open:
            guard !app.isEmpty, mentions(["打开","启动","去","进入","切到","切换到","开一下","开下","调出","回到"]),
                  key.hasSuffix(WindowCommand.name(app)) || request.launchBundle == id
            else {throw Self.unclear}
            return LocalNavigation(bundle:id,action:.application)
        case .settings:
            let settingsID = "com.apple.systempreferences"
            guard app.isEmpty || id == settingsID, mentions(["系统设置","系统设定","页面","面板","界面"]),
                  let pane = [SkySettingsPane.bluetooth,.wifi,.general,.appearance].first(where:{$0.matches(name)})
            else {throw Self.unclear}
            return LocalNavigation(bundle:settingsID,action:.settings(pane))
        case .folder:
            guard app.isEmpty || id == "com.apple.finder", mentions(["打开","进入","切到","去","回到"]),
                  let place = FinderPlace.resolve(name) else {throw Self.unclear}
            return LocalNavigation(bundle:"com.apple.finder",action:.folder(place))
        case .item: return goal(.row,name)
        case .chat:
            guard id == ComposerSubmission.bundle || mentions(["会话","联系人","聊天","对话","找","搜","消息","群"]) else {throw Self.unclear}
            return goal(.conversation,name)
        case .button:
            guard mentions(["按钮","点","按","键"]), WindowCommand.immediate(name) ||
                  ["首页","历史记录","书签","偏好设置","收藏"].contains(LocalNavigation.buttonKey(name))
            else {throw Self.unclear}
            return goal(.button,name)
        case .search:
            guard mentions(["搜","查找","检索","关键词","关键字","筛选","search"]) else {throw Self.unclear}
            return goal(.search,"搜索框")
        case .input:
            guard id == origin, mentions(["打字","光标","输入","聊天框","写字","回复","回他","回她"]),
                  !mentions(["搜","查找","关键词"]) else {throw Self.unclear}
            return LocalNavigation(bundle:id,action:.focus)
        case .prev,.next:
            let up = key.range(of:#"往上|向上|上翻|上滑|上一|上页|前一页|上面|往回翻|前头那页"#,options:[.regularExpression,.backwards])
            let down = key.range(of:#"往下|向下|下翻|下滑|下一|下页|后一页|下面"#,options:[.regularExpression,.backwards])
            guard id == origin, let chosen = action == .prev ? up : down else {throw Self.unclear}
            if let other = action == .prev ? down : up {
                guard other.lowerBound < chosen.lowerBound, mentions(["反了","说错","不对","改口","不是"]) else {throw Self.unclear}
            }
            return LocalNavigation(bundle:id,action:.page(action == .prev ? -1 : 1))
        case .control,.none: throw Self.unclear
        }
    }
}
