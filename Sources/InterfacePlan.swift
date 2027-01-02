// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// A sequence of spoken goals, never a sequence of cached clicks.
struct InterfacePlan:Equatable {
    enum Zone:Equatable { case toolbar, sidebar, tabs, list, search, button, disclosure }
    enum Position:Equatable { case index(Int), last, offset(Int), left, right }
    struct Step:Equatable {
        let words:String
        let zone:Zone
        let position:Position?
        let label:String
        let expanded:Bool?
    }
    let steps:[Step]
    var named = false

    @MainActor static func canConsult(_ words:String) -> Bool {
        let key = WindowCommand.name(words)
        guard safe(words), !Sidebar.requested(words), !["联系人","会话","聊天","发给","微信","系统设置","文件夹","打开应用","切换应用","桌面","打字","翻页","往下翻","往上翻"].contains(where:key.contains)
        else {return false}
        return !key.hasPrefix("打开") || key.contains("工具栏") || key.contains("按钮") || key.contains("窗口")
    }

    @MainActor static func safe(_ text:String) -> Bool {
        let key = WindowCommand.name(text)
        guard MacWorkRequest.safeLabel(text), !SpokenTarget.cancelled(text),
              text.range(of:#"\d{6,}|[a-zA-Z0-9_-]{24,}|[@:/\\]"#,options:.regularExpression) == nil else {return false}
        return !["取消","禁止","先别","不要","别","不想","不用","或者","还是","不是","并且","顺便","同时",
                 "消息","发给","导出","编辑","写入","剪切","复制","粘贴","应用更改","重启","关机","清除","下载",
                 "移动到","移至","归档","授权","批准","退出","许可","忽略","脚本","指令","密码","账号","验证码",
                 "锁定","连接设备","断开","购买","加入","呼叫","打电话","邀请","启动","拒绝","接受","合并","录制",
                 "reset","record","export","publish","approve","synchronize","archive","connect","reject","call",
                 "invite","signout","signin","grant","disconnect","merge","unlock","token","apikey","ignore"].contains(where:key.contains)
    }

    @MainActor static func parse(_ request:ScreenCommand,origin:String,previous:Step? = nil) -> Self? {
        guard request.draft == nil, request.appearance == nil, !request.keepBackground,
              request.preferredBundle == nil || request.preferredBundle == origin,
              LiveFocus.safeApplication(origin), origin != Bundle.main.bundleIdentifier,
              !origin.isEmpty, request.words.count <= 5000, !request.words.contains(where:\.isNewline),
              !SpokenTarget.cancelled(request.words) else {return nil}
        let parts = request.words.replacingOccurrences(of:#"(?:然后|然後|接着|接著|之后|再(?=选|切|点|按|展开|收起|打开|聚焦))"#,
                                                       with:"\n",options:.regularExpression).components(separatedBy:"\n")
        guard !parts.isEmpty else {return nil}
        var steps:[Step] = []
        for part in parts {
            let words = part.trimmingCharacters(in:.whitespacesAndNewlines.union(.punctuationCharacters))
            guard safe(words), let step = step(words,previous:steps.last ?? previous) else {return nil}
            steps.append(step)
        }
        if steps.count == 1, let only = steps.first, only.zone == .sidebar, only.position == nil {
            return nil // Keep the existing sidebar and flat-pane matcher.
        }
        return Self(steps:steps)
    }

    static func position(in key:String) -> Position? {
        func has(_ terms:[String]) -> Bool { terms.contains(where:key.contains) }
        var position:Position?
        if let match = key.firstMatch(of:#/第([一二两三四五六七八九十]|[1-9][0-9]?)(?:个|项|行|条|格|栏|列|张|页)/#) {
            let number = String(match.1)
            let index = Int(number) ?? ["一":1,"二":2,"两":2,"三":3,"四":4,"五":5,"六":6,"七":7,"八":8,"九":9,"十":10][number]
            if let index {position = .index(index-1)}
        } else if has(["最后一个","最后一项","最后一行"]) { position = .last }
        else if has(["下一个","下一项","下一行","后一项","右边一个"]) {position = .offset(1)}
        else if has(["上一个","上一项","上一行","前一项","左边一个"]) {position = .offset(-1)}
        else if has(["最左边","最左侧"]) {position = .left}
        else if has(["最右边","最右侧"]) {position = .right}
        return position
    }

    private static func step(_ words:String,previous:Step?) -> Step? {
        let key = WindowCommand.name(words)
        func has(_ terms:[String]) -> Bool { terms.contains(where:key.contains) }
        let expansion:Bool? = has(["展开","显示","打开侧","打开左","拉开"]) ? true :
            has(["折叠","收起","收拢","隐藏","收起来"]) ? false : nil
        let side = has(["侧边栏","侧栏","左边栏","导航栏","侧边列"])
        let position = position(in:key)
        let zone:Zone
        if side, expansion != nil,position == nil {zone = .button}
        else if has(["标签页","选项卡","页签","分页标签","标签栏"]) {zone = .tabs}
        else if has(["工具栏","工具条","toolbar"]) {zone = .toolbar}
        else if side {zone = .sidebar}
        else if has(["列表","结果栏","结果里","第几行"]) {zone = .list}
        else if has(["搜索框","搜索栏","查找框","搜寻栏"]) {zone = .search}
        else if has(["按钮","右上角","左上角","右下角","左下角","放大镜"]) ||
                   (position == nil && (key.hasPrefix("点击") || key.hasPrefix("点一下"))) {
            zone = .button
        } else if expansion != nil, has(["展开","收起","折叠"]) {zone = .disclosure}
        else if position != nil, let previous {
            // An unqualified "next" stays in the last collection. A newly
            // named collection takes precedence in the branches above.
            switch previous.zone {
            case .tabs,.sidebar,.list: zone = previous.zone
            case .button where previous.expanded == true: zone = .sidebar
            default: zone = .list
            }
        } else if position != nil,has(["选","切到","这一行","一项","二项","一行","二行"]) {zone = .list}
        else {return nil}
        let leading = #"^(?:请你帮我|麻烦帮我|请帮我|帮我|麻烦|请)?(?:先|再)?(?:在|把)?(?:这个窗口里|这个窗口|当前窗口|当前页面|当前应用)?(?:点击一下|点击|点一下|点开|打开|按一下|按下|选择|选中|切换到|切到|点|按|选|聚焦|定位|展开|折叠|收起|显示|隐藏)?(?:一下)?(?:这个|那个)?"#
        var name = key.replacingOccurrences(of:leading,with:"",options:.regularExpression)
        let scope = #"^(?:工具栏|工具条|侧边栏|侧栏|左边栏|导航栏|右上角|左上角|右下角|左下角|列表|选项卡|标签页|页签)(?:里|中|上|里面)?(?:的)?(?:那个|这个)?(?:选择|点击|点一下|选中|选|切到|点)?"#
        if !side || expansion == nil {name = name.replacingOccurrences(of:scope,with:"",options:.regularExpression)}
        name = name.replacingOccurrences(of:#"(?:的)?(?:按钮|选项卡|标签页|页签|选项|这一项|一下)?(?:吧|啊|就行)?$"#,with:"",options:.regularExpression)
        if position != nil {
            let extra = name.replacingOccurrences(of:#"(?:第(?:[一二两三四五六七八九十]|[1-9][0-9]?)|最后一|下一|上一|前一|后一|最左边|最右边|最左侧|最右侧)(?:个|项|行|条|格|栏|列|张|页)?(?:的|那个|这个)?"#,with:"",options:.regularExpression)
            guard extra.isEmpty || ["项","一项","项目","行","标签","一个"].contains(extra) else {return nil}
            name = ""
        }
        if side, let expansion {
            name = expansion ? "显示侧边栏" : "隐藏侧边栏"
        }
        if name == "放大镜" {name = "搜索"}
        if zone == .search {name = "搜索框"}
        guard position != nil || !name.isEmpty && !SpokenTarget.unresolved(name) else {return nil}
        return Step(words:words,zone:zone,position:position,label:name,expanded:expansion)
    }
}

/// The only UI data a model may see. References are scoped to one observation.
struct ToolbarHint:Encodable,Equatable,Sendable {
    let id:String
    let label:String
    let type:String
    let selected:Bool
}
