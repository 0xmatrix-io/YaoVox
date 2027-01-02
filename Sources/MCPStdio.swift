// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Synchronization

/// The host launches the app executable with --mcp. It has no UI, never
/// claims the remote and doesn't run another model. stdout is JSON-RPC only.
final class MCPStdio:Sendable {
    typealias Object = [String:Any]
    enum ID:Sendable,Hashable {
        case string(String),number(Int)
        init?(_ raw:Any?) {
            if let str = raw as? String {self = .string(str)}
            else if let n = raw as? NSNumber,CFGetTypeID(n) != CFBooleanGetTypeID(),let i = raw as? Int {self = .number(i)}
            else {return nil}
        }
        var value:Any {switch self {case .string(let s):return s;case .number(let n):return n}}
    }
    private let inflight = Mutex<[ID:Int32]>([:])
    private let output = Mutex<Void>(())
    private func respond(_ id:ID?,_ result:Object,code:Int? = nil) {
        var message:Object = ["jsonrpc":"2.0","id":id?.value ?? NSNull()]
        if let code {message["error"] = ["code":code,"message":result["message"] ?? "Invalid request"]}
        else {message["result"] = result}
        guard var data = try? JSONSerialization.data(withJSONObject:message) else {return}
        data.append(10)
        output.withLock { _ in FileHandle.standardOutput.write(data) }
    }
    private func tool(_ id:ID,_ reply:AgentMCP.Result) {
        respond(id,["content":[["type":"text","text":reply.text]],"isError":reply.failed])
    }
    private func start(_ id:ID,_ request:AgentMCP.Request) {
        let fd = MCPBridge.socketFD()
        guard fd >= 0 else {tool(id,MCPBridge.down);return}
        guard inflight.withLock({ pending in
            guard pending.count < 4,pending[id] == nil else {return false}
            pending[id] = fd
            return true
        }) else {close(fd);tool(id,.error("已有请求在执行"));return}
        DispatchQueue.global(qos:.userInitiated).async { [self] in
            defer {close(fd)}
            guard inflight.withLock({$0[id] == fd}) else {return}
            let result = MCPBridge.call(request,fd:fd)
            if inflight.withLock({ pending in
                guard pending[id] == fd else {return false}
                pending[id] = nil
                return true
            }) {tool(id,result)}
        }
    }
    private func receive(_ line:String) {
        guard line.utf8.count <= 262144,let obj = (try? JSONSerialization.jsonObject(with:Data(line.utf8))) as? Object
        else {respond(nil,["message":"Parse error"],code:-32700);return}
        let id = ID(obj["id"])
        guard obj["jsonrpc"] as? String == "2.0",let method = obj["method"] as? String else {
            respond(id,[:],code:-32600);return
        }
        let params = obj["params"] as? Object ?? [:]
        if obj["id"] == nil {
            if method == "notifications/cancelled",let key = ID(params["requestId"]) {
                inflight.withLock { pending in
                    if let fd = pending.removeValue(forKey:key) {_ = shutdown(fd,SHUT_RDWR)}
                }
            }
            return
        }
        guard let id else {respond(nil,[:],code:-32600);return}
        switch method {
        case "initialize":
            let requested = params["protocolVersion"] as? String ?? ""
            let versions = ["2024-11-05","2025-03-26","2025-06-18","2025-11-25"]
            respond(id,["protocolVersion":versions.contains(requested) ? requested : "2025-11-25",
                        "serverInfo":["name":"yaovox","title":"YaoVox Native","version":"1.1.0"],
                        "capabilities":["tools":["listChanged":false]],
                        "instructions":"YaoVox Native is optional. Choose native macOS navigation or your own Computer Use to fit the task. For known controls you can batch steps directly. For visual work or unsupported actions choose other tools. Never replay verified or uncertain actions."])
        case "ping":respond(id,[:])
        case "tools/list":respond(id,["tools":AgentMCP.catalog])
        case "tools/call":
            guard let name = params["name"] as? String,
                  let args = (params["arguments"] ?? Object()) as? Object,let request = AgentMCP.parse(name,args)
            else {respond(id,["message":"Invalid YaoVox tool or parameters"],code:-32602);return}
            start(id,request)
        default:respond(id,["message":"Method not found"],code:-32601)
        }
    }
    static func serve() {
        let server = MCPStdio()
        while let line = readLine() {
            if !line.isEmpty {autoreleasepool {server.receive(line)}}
        }
        server.inflight.withLock { pending in
            for fd in pending.values {_ = shutdown(fd,SHUT_RDWR)}
            pending.removeAll()
        }
    }
}
