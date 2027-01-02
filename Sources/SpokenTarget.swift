// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// One explicit destination, expressed as a noun phrase instead of a command.
/// Preserve the original spelling for the final, exact AX comparison.
enum SpokenTarget {
    static func cancelled(_ words:String) -> Bool {
        let key = WindowCommand.name(words)
        return ["算了","当我没说","取消操作","别动了","停在这里","别翻","不要翻","别点","不要点","别找",
                "不要找","别打开","不要打开","先等等","不要操作","暂时不","不用了"].contains(where:key.contains)
            || key.hasSuffix("取消") || key.hasSuffix("停下") || key.hasSuffix("停这儿")
    }

    static func unresolved(_ label:String) -> Bool {
        let key = WindowCommand.name(label)
        return key.isEmpty || ["他","她","它","这个","那个","一个","某个","这个人","那个人","叫什么","上次那个",
            "联系人","会话","聊天","一个人","第一个","第二个","上一个","下一个","叫","叫做","名字是","叫啥","谁",
            "刚才那个","刚刚那个","某某","朋友","一下","哪个","那一项","这一项","聊天框"].contains(key) ||
            ["上次说的","刚才说的","那个叫","那个谁","不知道","哪个","没说完","还是那个"].contains(where:key.contains)
    }

    @MainActor static func shorthand(_ words:String,resolve:(String)->String?) -> MacWorkRequest? {
        guard words.count <= 80, !words.contains(where:\.isNewline),
              !cancelled(words), WindowCommand.safeComputerTarget(words,spoken:words) else {return nil}
        let key = WindowCommand.name(words)
        guard !["然后","接着","再帮","顺便","第一个","第二个","说错","不是","先别","不要","还是","或者","和那个","之后",
                "上次","刚才","刚刚","前面那个","后面那个","发给","发个","发一","发条","告诉","回复","转发","发消息","打电话",
                "还有","改成","截图","聊天记录","朋友圈","公众号","小程序","搜索记录"].contains(where:key.contains) else {return nil}
        let line = words.trimmed.trimmingCharacters(in:CharacterSet(charactersIn:"。！!"))
            .replacingOccurrences(of:#"^(?:(?:嗯|呃|啊|那个|请帮我|帮我|麻烦你|请)[，,\s]*)+"#,with:"",options:.regularExpression)
        func target(_ name:String, kind:MacWorkRequest.Kind, bundle:String?) -> MacWorkRequest? {
            let label = name.trimmed
            guard label.count <= 54, !unresolved(label), MacWorkRequest.safeLabel(label),
                  !["那个","这个","一下","叫做","名为","找到","联系人"].contains(where:label.hasPrefix)
            else { return nil }
            return MacWorkRequest(bundle:bundle,kind:kind,name:label)
        }
        func parse(_ body:String, bundle:String?) -> MacWorkRequest? {
            let text = body.trimmed
            if text.wholeMatch(of:#/(?:那个|这个|(?:把)?光标(?:放到|放在|回到|移到|放|回))?(?:那个|这个)?(?:搜索框|搜索栏|搜尋框|搜尋欄|查找框|搜寻栏)/#) != nil {
                return .init(bundle:bundle,kind:.search,name:"搜索框")
            }
            let leading = #/(?:选中|选|找|打开|去)?(?:那个|这个)?(侧边栏|侧栏|側邊欄|左边栏|左侧栏|导航栏|列表|会话|會話|联系人|聯絡人|对话|聊天)(?:里面|里|裡|中)?(?:的)?(?:选中|选择|选|点击|打开|找)?(?:那个|这个)?(?:叫做|叫|名为)?\s*[「“"]?([\p{L}\p{N}\p{Zs}_.·-]{1,54}?)[」”"]?(?:那一项|这一项)?/#
            if let match = text.wholeMatch(of:leading) {
                let isList = ["侧边栏","侧栏","左边栏","左侧栏","导航栏","列表"].contains(WindowCommand.name(String(match.1)))
                return target(String(match.2),kind:isList ? .row : .conversation,bundle:bundle)
            }
            let named = #/(?:那个|这个)?(?:叫做|叫|名为)?\s*[「“"]?([\p{L}\p{N}\p{Zs}_.·-]{1,54}?)[」”"]?(?:的|那条|这个|那个)?(会话|會話|对话|聊天|按钮|按鈕)(?:[，, ]*(?:点一下|打开|选一下)(?:吧|呗)?)?/#
            if let match = text.wholeMatch(of:named) {
                let name = String(match.1).trimmed
                let button = WindowCommand.name(String(match.2)) == "按钮"
                if button && !WindowCommand.immediate(name) &&
                    !["首页","历史记录","书签","偏好设置","收藏"].contains(LocalNavigation.buttonKey(name)) {return nil}
                return target(name,kind:button ? .button : .conversation,bundle:bundle)
            }
            return nil
        }
        // A named application must resolve uniquely. Never retry an unresolved
        // scope as a label inside the current application.
        let scope = #/(?:在|去|打开|用)?([\p{L}\p{N}\p{Zs}_.-]{1,28}?)(里面|里头|里|裡|[，,、])[\s，,、]*(?:(?:嗯|呃|啊)[\s，,、]+)?(.+)/#
        if let parts = line.wholeMatch(of:scope) {
            let application = String(parts.1).trimmed
            if !["侧边栏","侧栏","左边栏","左侧栏","导航栏","列表"].contains(WindowCommand.name(application)) {
                let body = String(parts.3).trimmed
                let wechat = ["微信","wechat"].contains(WindowCommand.name(application))
                let scoped = parse(body,bundle:nil)
                guard scoped != nil || wechat else {return nil}
                guard let id = wechat ? ComposerSubmission.bundle : resolve(application),
                      LiveFocus.safeApplication(id), id != Bundle.main.bundleIdentifier else {return nil}
                if let scoped { return .init(bundle:id,kind:scoped.kind,name:scoped.name) }
                // Only this explicit app + single name form can start a search.
                guard ["，",",","、"].contains(String(parts.2)), body.count <= 26,
                      !["上一页","下一页","侧边栏","列表"].contains(WindowCommand.name(body)),
                      body.wholeMatch(of:#/[\p{L}\p{N}\p{Zs}_.·-]{2,26}/#) != nil,
                      !["找","搜","点","选","切","打开","去","发","把","给","和","打","帮","看","别","不","叫","设置","消息","操作","按钮","输入框","再","查看","加好友","重启","电脑","翻页","翻一页","启动","关机","查找"].contains(where:body.contains)
                else {return nil}
                return target(body,kind:.conversation,bundle:id)
            }
        }
        return parse(line,bundle:nil)
    }
}
