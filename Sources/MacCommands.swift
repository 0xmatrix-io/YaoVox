import AppKit

enum MacAction: Equatable {
    case type(String), open(String), press(String), page(Int), handoff(String,String)
    case undo, cancel, send, panel, agent(Int), help, invalid(String)

    static func parse(_ raw:String,targets:[String] = []) -> MacAction {
        let line = raw.trimmed
        let key = line.normalized
        guard !line.isEmpty else { return .invalid("没听到内容") }
        // Strip only delimiters that belong to the spoken prefix. The body is literal.
        func suffix(_ prefix:String) -> String? {
            guard key.hasPrefix(prefix.normalized) else { return nil }
            var s = ""
            for i in line.indices {
                s += String(line[i])
                if s.normalized == prefix.normalized {
                    return String(line[line.index(after:i)...].drop(while: {
                        $0.isWhitespace || "，,：:、".contains($0)
                    })).trimmed
                }
            }
            return nil
        }
        for p in ["听写","聽寫","输入文字","输入","輸入"] {
            if let body = suffix(p) { return body.isEmpty ? .invalid("在「听写」后说出要写的内容") : .type(body) }
        }
        switch key {
        case "向下滚动","往下滚动","向下滾動","往下滾動","下翻","往下翻","向下翻","下一页","下一頁","下滑","向下滑","往下滑","下翻一页": return .page(1)
        case "向上滚动","往上滚动","向上滾動","往上滾動","上翻","往上翻","向上翻","上一页","上一頁","上滑","向上滑","往上滑","上翻一页": return .page(-1)
        case "下一个助手","下一個助手": return .agent(1)
        case "上一个助手","上一個助手": return .agent(-1)
        case "撤销听写","撤回听写","撤銷聽寫","撤回上一句": return .undo
        case "换行","換行","另起一行": return .type("\n")
        case "新段落","另起一段": return .type("\n\n")
        case "取消","取消操作","算了": return .cancel
        case "发送","發送","发送指令","确认发送","发送消息","发送给助手": return .send
        case "打开遥控器","回到遥控器","显示控制器","打开控制器": return .panel
        case "显示命令","查看命令","有哪些命令","语音帮助": return .help
        default: break
        }
        // A longer user alias (e.g. "笔记本") wins over a shorter prefix ("笔记").
        let named = targets.filter { !$0.normalized.isEmpty }.sorted { $0.normalized.count > $1.normalized.count }
        let routes = named.map { ("让"+$0, $0.normalized) } + [("让助手",""),("电脑操作",""),("電腦操作","")]
        for (p,target) in routes {
            if let body = suffix(p) {
                return body.normalized.isEmpty ? .invalid("请说出要交给助手的任务") : .handoff(target,body)
            }
        }
        for p in ["打开应用","切换到","切換到","切到","打开","打開","启动"] {
            if let body = suffix(p) {
                return body.normalized.isEmpty ? .invalid("请说出应用名称") : .open(body)
            }
        }
        for p in ["点击按钮","点击","點擊","点按","點按","按下按钮"] {
            if let body = suffix(p) {
                var name = body.normalized
                if name.hasSuffix("按钮") { name.removeLast(2) }
                return name.isEmpty ? .invalid("请说出按钮名称") : .press(name)
            }
        }
        return .type(line)
    }
}

@MainActor enum AppNames {
    nonisolated static let alias = [
        "备忘录":"notes","備忘錄":"notes","记事本":"textedit","文本编辑":"textedit","文字編輯":"textedit",
        "计算器":"calculator","計算機":"calculator","日历":"calendar","日曆":"calendar","提醒事项":"reminders",
        "访达":"finder","訪達":"finder","微信":"wechat","浏览器":"safari","谷歌浏览器":"googlechrome",
        "chrome":"googlechrome","系统设置":"systemsettings","系统设定":"systemsettings","系統設定":"systemsettings",
        "音乐":"music","邮件":"mail","地图":"maps","照片":"photos","信息":"messages"
    ]
    static func match(_ name:String, in choices:[Destination]) -> Destination? {
        let key = name.normalized
        let results = choices.filter { $0.kind == .application && $0.name.normalized == key }
        return results.count == 1 ? results.first : nil
    }
    /// Recover the spoken app spelling when the model expanded a localized
    /// alias. Never accept an unrelated model-provided bundle identifier.
    nonisolated static func spokenName(_ name:String,in words:String) -> String? {
        let key = WindowCommand.name(name)
        let phrase = WindowCommand.name(words)
        guard !key.isEmpty else {return nil}
        if (alias[key] ?? key) == "safari", phrase.contains("谷歌浏览器"),!phrase.contains("safari") {return nil}
        if key == "mail",phrase.contains("gmail"),!phrase.replacingOccurrences(of:"gmail",with:"").contains("mail") {return nil}
        if phrase.contains(key) {return name}
        let canonical = alias[key] ?? key
        return alias.keys.filter{alias[$0] == canonical && phrase.contains(WindowCommand.name($0))}
            .max(by:{$0.count < $1.count})
    }
    static func resolve(_ name:String, choices:[Destination]) throws -> Destination {
        if let direct = match(name,in:choices) { return direct }
        let key = alias[name.normalized] ?? name.normalized
        guard !key.isEmpty else { throw Notice("请说出应用名称") }
        let fm = FileManager.default
        // Never interpret spoken content as a path, URL, shell command or bundle identifier.
        var urls = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.compactMap(\.bundleURL)
        for path in ["/Applications","/System/Applications","/System/Applications/Utilities","/Applications/Utilities",
                     fm.homeDirectoryForCurrentUser.path + "/Applications"] {
            let folder = URL(fileURLWithPath:path,isDirectory:true)
            urls += (try? fm.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil,options:.skipsHiddenFiles)) ?? []
        }
        var results = [String:Destination]()
        for u in urls where u.pathExtension.lowercased() == "app" {
            let file = u.resolvingSymlinksInPath()
            let base = u.deletingPathExtension().lastPathComponent
            let display = (fm.displayName(atPath:u.path) as NSString).deletingPathExtension
            guard [base,display].contains(where:{ $0.normalized == key }),
                  let bundle = Bundle(url:file), let id = bundle.bundleIdentifier,
                  id != Bundle.main.bundleIdentifier else { continue }
            results[file.path] = Destination(name:display,kind:.application,path:file.path)
        }
        guard results.count == 1, let app = results.values.first else {
            throw Notice(results.isEmpty ? "没找到同名应用，请说完整名称" : "找到多个同名应用，请手动选择")
        }
        return app
    }
}

enum FinderPlace {
    static func resolve(_ name:String) -> FileManager.SearchPathDirectory? {
        switch name.normalized {
        case "下载","下載","下载文件夹","下載資料夾","downloads": .downloadsDirectory
        case "桌面","桌面文件夹","桌面資料夾","desktop": .desktopDirectory
        case "文稿","文档文件夹","文稿文件夹","文件資料夾","documents": .documentDirectory
        case "图片文件夹","圖片資料夾","pictures": .picturesDirectory
        default: nil
        }
    }
}
