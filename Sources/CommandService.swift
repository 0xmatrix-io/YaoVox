// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Security

struct CommandService:Codable,Equatable,Sendable {
    enum API:String,Codable,CaseIterable {
        case chat, responses
        var title:String { self == .chat ? "Chat Completions" : "Responses" }
        var path:String { self == .chat ? "chat/completions" : "responses" }
    }
    var address = ""
    var api:API = .chat
    var model = ""
    var noReasoning = false
    var usesKey = false
    // Optional for old profiles. Editing the destination resets this consent.
    var shareToolbar:Bool? = nil

    func baseURL() throws -> URL {
        guard !address.isEmpty, address.count < 1024, !address.contains("\\"),
              !address.contains(where:\.isWhitespace),
              let parts = URLComponents(string:address), let url = parts.url,
              let host = parts.host?.lowercased(), !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              !parts.path.split(separator:"/").contains(".."),
              parts.scheme == "https" || (parts.scheme == "http" && ["127.0.0.1","localhost","[::1]","::1"].contains(host)),
              !["/chat/completions","/responses","/models"].contains(where:parts.path.hasSuffix)
        else {throw Notice("请填写 API 基础地址。仅本机可用 HTTP，其他地址需用 HTTPS。")}
        return url
    }
    func validate() throws {
        _ = try baseURL()
        guard !model.isEmpty, model.count <= 256, model == model.trimmed, !model.contains(where:\.isNewline)
        else {throw Notice("请选择模型或填入模型 ID")}
    }
    func isMatch(_ reported:String) -> Bool {
        // Compatible servers may report a fully qualified or normalized alias.
        let expected = model.normalized
        return !expected.isEmpty && (reported == model || reported.normalized == expected ||
            reported.split(separator:"/").last.map{String($0).normalized} == expected ||
            (reported.hasPrefix(model + "-") && reported.dropFirst(model.count+1).wholeMatch(of:#/[0-9]{4}-[0-9]{2}-[0-9]{2}/#) != nil))
    }
}

/// Secrets are never part of RemoteSetup. An edited server, including a
/// different base path on the same host, must not receive a stored secret.
enum CommandKey {
    private static func query(_ address:String) -> [String:Any] {
        [kSecClass as String:kSecClassGenericPassword,
         kSecAttrService as String:(Bundle.main.bundleIdentifier ?? "io.github.0xmatrix-io.YaoVox") + ".command-model",
         kSecAttrAccount as String:address,kSecAttrSynchronizable as String:false]
    }
    static func validate(_ key:String) throws {
        guard !key.isEmpty,key.utf8.count <= 4096,key.utf8.allSatisfy({(33...126).contains($0)}) else {
            throw Notice("请检查 API Key 格式")
        }
    }
    @concurrent static func read(_ address:String) async throws -> String {
        var q = query(address)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item:CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary,&item) == errSecSuccess,
              let bytes = item as? Data, let key = String(data:bytes,encoding:.utf8)
        else {throw Notice("无法读取模型密钥，请重新配置")}
        try validate(key)
        return key
    }
    @concurrent static func save(_ key:String,for address:String) async throws {
        try validate(key)
        var q = query(address)
        q[kSecValueData as String] = Data(key.utf8)
        q[kSecAttrLabel as String] = "YaoVox · 口令模型"
        var code = SecItemAdd(q as CFDictionary,nil)
        if code == errSecDuplicateItem {
            code = SecItemUpdate(query(address) as CFDictionary,[kSecValueData as String:Data(key.utf8)] as CFDictionary)
        }
        guard code == errSecSuccess else {throw Notice("无法保存模型密钥")}
    }
    @concurrent static func remove(_ address:String) async throws {
        let code = SecItemDelete(query(address) as CFDictionary)
        guard code == errSecSuccess || code == errSecItemNotFound else {throw Notice("无法清除模型密钥")}
    }
}
