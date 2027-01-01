import AppKit

enum Catalog {
    static var search: String {
        let user = FileManager.default.homeDirectoryForCurrentUser.path
        let dirs = ["/opt/homebrew/bin", "/usr/local/bin", user+"/.local/bin", user+"/bin", "/usr/bin","/bin","/usr/sbin","/sbin"]
        return dirs.joined(separator:":")
    }
    static func which(_ name:String) -> String? {
        search.split(separator:":").map { String($0)+"/"+name }.first(where:FileManager.default.isExecutableFile(atPath:))
    }
    // Retain supported targets when migrating from a release with other kinds.
    static func savedTargets(_ data:Data?) -> [Destination] {
        guard let data, let rows = try? JSONSerialization.jsonObject(with:data) as? [[String:Any]] else { return [] }
        var seen = Set<UUID>()
        return rows.compactMap { item in
            guard let entry = try? JSONSerialization.data(withJSONObject:item),
                  let target = try? JSONDecoder().decode(Destination.self,from:entry),
                  !target.name.normalized.isEmpty, target.path.hasPrefix("/"),
                  seen.insert(target.id).inserted else { return nil }
            return target
        }
    }
}

actor Shells {
    private let root: URL
    private var panes = [UUID:String]()
    init() {
        root = URL(fileURLWithPath:NSTemporaryDirectory()).appendingPathComponent("ar-" + UUID().uuidString.prefix(12))
    }
    private func run(_ args:[String], input:Data? = nil) throws -> String {
        guard let tmux = Catalog.which("tmux") else { throw Notice("使用命令行助手需要 tmux") }
        let p = Process()
        p.executableURL = URL(fileURLWithPath:tmux)
        p.arguments = ["-u","-S",root.appendingPathComponent("t").path,"-f","/dev/null"] + args
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = Catalog.search
        env["LANG"] = "en_US.UTF-8"
        env["TMUX"] = nil; env["TMUX_PANE"] = nil
        p.environment = env
        let output = Pipe(), pipe = Pipe()
        p.standardInput = input == nil ? FileHandle.nullDevice : pipe.fileHandleForReading
        p.standardOutput = output; p.standardError = output
        try p.run()
        if let input {
            try pipe.fileHandleForWriting.write(contentsOf:input)
            try pipe.fileHandleForWriting.close()
        }
        let bytes = output.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let text = String(decoding:bytes,as:UTF8.self)
        guard p.terminationStatus == 0 else { throw Notice("命令行会话不可用，检查程序和目录后重新打开") }
        return text
    }
    private func name(_ id: UUID) -> String { "ar" + id.uuidString.replacingOccurrences(of:"-",with:"") }
    func attach(_ id: UUID) throws -> String {
        _ = try current(id)
        let path = root.appendingPathComponent("t").path
        return "tmux -S '" + path.replacingOccurrences(of:"'",with:"'\\''") + "' attach -t " + name(id)
    }
    func start(_ dest: Destination) throws {
        guard dest.kind == .cli, !dest.directory.isEmpty, dest.path.hasPrefix("/"),
              FileManager.default.isExecutableFile(atPath:dest.path) else { throw Notice("请先选择 CLI 项目文件夹和可执行程序") }
        if (try? current(dest.id)) != nil { return }
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let name = name(dest.id)
        // Multiple argv entries force tmux to launch the selected executable directly.
        let pane = try run(["new-session","-d","-s",name,"-x","84","-y","22","-P","-F","#{pane_id}",
                            "-c",dest.directory,"--","/usr/bin/env", dest.path] + dest.args).trimmed
        guard pane.hasPrefix("%"), let number = Int(pane.dropFirst()), number >= 0 else { throw Notice("无法建立独立终端") }
        panes[dest.id] = pane
    }
    private func current(_ id: UUID) throws -> String {
        guard let pane = panes[id], try run(["display-message","-p","-t",pane,"#{session_name}:#{pane_id}"]).trimmed == name(id)+":"+pane else {
            throw Notice("请先打开这个 CLI，再检查登录或信任提示")
        }
        return pane
    }
    func screen(_ id:UUID) throws -> String {
        let pane = try current(id)
        return try run(["capture-pane","-t",pane,"-p"]).trimmingCharacters(in:.newlines)
    }
    func fill(_ id:UUID, text:String) throws -> String {
        guard !text.trimmed.isEmpty, text.utf8.count <= 8192, !text.unicodeScalars.contains(where:CharacterSet.controlCharacters.contains)
        else { throw Notice("命令行指令仅支持单行，最多 8192 字节") }
        let pane = try current(id)
        let tag = "text" + UUID().uuidString
        _ = try run(["load-buffer","-b",tag,"-"], input:Data(text.utf8))
        do { _ = try run(["paste-buffer","-p","-d","-b",tag,"-t",pane]) }
        catch { _ = try? run(["delete-buffer","-b",tag]); throw error }
        return pane
    }
    func confirm(_ id:UUID, pane:String, text:String) throws {
        guard try current(id) == pane else { throw Notice("终端已更换，请在窗口里确认") }
        let flat = { (v:String) in v.filter { !$0.isWhitespace } }
        guard try flat(screen(id)).contains(flat(text)) else { throw Notice("未在终端找到完整指令，未按回车。请检查预览") }
        _ = try run(["send-keys","-t",pane,"Enter"])
    }
    func close(_ id:UUID) {
        if let pane = try? current(id) { _ = try? run(["kill-pane","-t",pane]) }
        panes[id] = nil
    }
    func shutdown() {
        guard FileManager.default.fileExists(atPath:root.path) else { return }
        _ = try? run(["kill-server"])
        panes.removeAll()
        let socket = root.appendingPathComponent("t").path
        _ = unlink(socket)
        _ = rmdir(root.path)
    }
}
