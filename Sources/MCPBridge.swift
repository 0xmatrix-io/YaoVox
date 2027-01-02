// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import Security
import Darwin

/// The stdio process never requests Accessibility. Both ends of this
/// user-private socket must be the same signed build of YaoVox.
enum MCPBridge {
    static let directory = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Caches/\(Bundle.main.bundleIdentifier ?? "YaoVox").mcp")
    static let path = directory.appendingPathComponent("ipc").path
    static let down = AgentMCP.Result.error("请启动同一版本的遥声，在电脑操作中打开「遥声原生控制 · MCP」并重连服务")
    static func address(_ action:(UnsafePointer<sockaddr>,socklen_t) -> Int32) -> Int32 {
        var addr = sockaddr_un()
        let chars = path.utf8CString
        guard chars.count <= MemoryLayout.size(ofValue:addr.sun_path) else {return -1}
        addr.sun_family = sa_family_t(AF_UNIX)
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of:&addr.sun_path) { $0.copyBytes(from:chars.map(UInt8.init(bitPattern:))) }
        return withUnsafePointer(to:&addr) { p in
            p.withMemoryRebound(to:sockaddr.self,capacity:1) {action($0,socklen_t(MemoryLayout<sockaddr_un>.size))}
        }
    }
    static func socketFD() -> Int32 {
        let fd = socket(AF_UNIX,SOCK_STREAM,0)
        if fd >= 0 {_ = fcntl(fd,F_SETFD,FD_CLOEXEC)}
        return fd
    }
    static func hash(_ code:SecCode?) -> Data? {
        guard let code else {return nil}
        var info:CFDictionary?
        var file:SecStaticCode?
        guard SecCodeCopyStaticCode(code,SecCSFlags(),&file) == errSecSuccess,let file,
              SecCodeCopySigningInformation(file,SecCSFlags(),&info) == errSecSuccess else {return nil}
        return (info as? [String:Any])?[kSecCodeInfoUnique as String] as? Data
    }
    static let ownHash:Data? = {
        var code:SecCode?
        guard SecCodeCopySelf(SecCSFlags(),&code) == errSecSuccess else {return nil}
        return hash(code)
    }()
    static func trust(_ fd:Int32,seconds:Int) -> Bool {
        var flag:Int32 = 1
        var timeout = timeval(tv_sec:seconds,tv_usec:0)
        var token = audit_token_t()
        var length = socklen_t(MemoryLayout.size(ofValue:token))
        var uid:uid_t = 0,gid:gid_t = 0
        guard setsockopt(fd,SOL_SOCKET,SO_NOSIGPIPE,&flag,4) == 0,
              setsockopt(fd,SOL_SOCKET,SO_RCVTIMEO,&timeout,socklen_t(MemoryLayout<timeval>.size)) == 0,
              setsockopt(fd,SOL_SOCKET,SO_SNDTIMEO,&timeout,socklen_t(MemoryLayout<timeval>.size)) == 0,
              getpeereid(fd,&uid,&gid) == 0,uid == geteuid(),
              getsockopt(fd,SOL_LOCAL,LOCAL_PEERTOKEN,&token,&length) == 0,
              length == MemoryLayout.size(ofValue:token),let ownHash else {return false}
        let attrs = [kSecGuestAttributeAudit as String:withUnsafeBytes(of:token) {Data($0)}] as CFDictionary
        var peer:SecCode?
        guard SecCodeCopyGuestWithAttributes(nil,attrs,SecCSFlags(),&peer) == errSecSuccess,let peer,
              SecCodeCheckValidity(peer,SecCSFlags(),nil) == errSecSuccess else {return false}
        return hash(peer) == ownHash
    }
    static func read<T:Decodable>(_ fd:Int32) -> T? {
        var buffer = [UInt8](repeating:0,count:4096)
        var data = Data()
        while data.count < 16384 {
            let n = recv(fd,&buffer,4096,0)
            if n < 0 && errno == EINTR {continue}
            guard n > 0 else {return nil}
            data.append(contentsOf:buffer.prefix(n))
            if data.last == 10 {return try? JSONDecoder().decode(T.self,from:data)}
        }
        return nil
    }
    static func write(_ fd:Int32,_ value:some Encodable) -> Bool {
        guard var data = try? JSONEncoder().encode(value),data.count < 16384 else {return false}
        data.append(10)
        return data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else {return false}
            var offset = 0
            while offset < raw.count {
                let n = send(fd,base.advanced(by:offset),raw.count-offset,0)
                if n < 0 && errno == EINTR {continue}
                guard n > 0 else {return false}
                offset += n
            }
            return true
        }
    }
    static func connected(_ fd:Int32) -> Bool {
        var byte:UInt8 = 0
        return recv(fd,&byte,1,MSG_DONTWAIT | MSG_PEEK) == -1 && errno == EAGAIN
    }
    static func call(_ request:AgentMCP.Request,fd:Int32) -> AgentMCP.Result {
        guard address({connect(fd,$0,$1)}) == 0,trust(fd,seconds:16) else {return down}
        guard write(fd,request),let result:AgentMCP.Result = read(fd) else {
            return .error("遥声连接中断，操作结果未知，请核对窗口，勿重复执行")
        }
        return result
    }
}

@MainActor final class MCPListener {
    private var source:DispatchSourceRead?
    private var clients = 0
    private var generation = UUID()
    func stop() {
        generation = UUID()
        if let source {
            source.cancel()
            self.source = nil
            unlink(MCPBridge.path)
        }
    }
    func start(_ controller:Controller) throws {
        guard source == nil else {return}
        let dir = MCPBridge.directory
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let failed = Notice("不能启动本机 MCP，请检查遥声是否已在运行")
        var info = stat()
        guard lstat(dir.path,&info) == 0,info.st_uid == geteuid(),info.st_mode & S_IFMT == S_IFDIR,
              info.st_mode & 0o077 == 0 else {throw failed}
        let fd = MCPBridge.socketFD()
        guard fd >= 0 else {throw failed}
        var ready = false
        defer {if !ready {close(fd)}}
        if lstat(MCPBridge.path,&info) == 0 {
            guard info.st_mode & S_IFMT == S_IFSOCK,info.st_uid == geteuid() else {throw failed}
            let probe = MCPBridge.socketFD()
            guard probe >= 0 else {throw failed}
            defer {close(probe)}
            guard MCPBridge.address({connect(probe,$0,$1)}) != 0,errno == ECONNREFUSED,
                  unlink(MCPBridge.path) == 0 else {throw failed}
        }
        guard MCPBridge.address({bind(fd,$0,$1)}) == 0,listen(fd,8) == 0,fcntl(fd,F_SETFL,O_NONBLOCK) == 0 else {throw failed}
        let source = DispatchSource.makeReadSource(fileDescriptor:fd,queue:.main)
        source.setCancelHandler {close(fd)}
        let ticket = generation
        source.setEventHandler { [weak self,weak controller] in
            guard let self,self.generation == ticket,let controller else {return}
            let client = accept(fd,nil,nil)
            guard client >= 0 else {return}
            guard self.clients < 6 else {close(client);return}
            self.clients += 1
            _ = fcntl(client,F_SETFD,FD_CLOEXEC)
            _ = fcntl(client,F_SETFL,0)
            Task {
                defer {self.clients -= 1;close(client)}
                guard let request = await Self.receive(client),self.generation == ticket,
                      MCPBridge.connected(client) else {return}
                let result = await controller.runMCP(request,alive:{
                    self.generation == ticket && MCPBridge.connected(client)
                })
                _ = MCPBridge.write(client,result)
            }
        }
        self.source = source
        ready = true
        source.resume()
    }
    @concurrent private static func receive(_ fd:Int32) async -> AgentMCP.Request? {
        guard MCPBridge.trust(fd,seconds:1) else {return nil}
        return MCPBridge.read(fd)
    }
}
