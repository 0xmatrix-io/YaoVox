import Foundation
import Security

/// Never serialize the credential with remote profiles or include it in a log.
enum SpeechKey {
    private static var query:[String:Any] {
        [kSecClass as String:kSecClassGenericPassword,
         kSecAttrService as String:(Bundle.main.bundleIdentifier ?? "io.github.0xmatrix-io.YaoVox") + ".doubao",
         kSecAttrAccount as String:"speech-realtime",
         kSecAttrSynchronizable as String:false]
    }
    @concurrent static func read() async throws -> String {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item:CFTypeRef?
        let code = SecItemCopyMatching(q as CFDictionary,&item)
        guard code == errSecSuccess,let bytes = item as? Data,let key = String(data:bytes,encoding:.utf8),
              DoubaoProtocol.validKey(key) else { throw Notice("无法读取语音密钥，请在听写设置中重新验证") }
        return key
    }
    @concurrent static func save(_ key:String) async throws {
        let bytes = Data(key.utf8)
        var add = query
        add[kSecAttrLabel as String] = "YaoVox · 豆包语音"
        add[kSecValueData as String] = bytes
        var code = SecItemAdd(add as CFDictionary,nil)
        if code == errSecDuplicateItem {
            code = SecItemUpdate(query as CFDictionary,[kSecValueData as String:bytes] as CFDictionary)
        }
        guard code == errSecSuccess else { throw Notice("无法写入登录钥匙串（\(code)），未切换听写模型") }
        guard try await read() == key else { throw Notice("钥匙串校验未通过，未切换听写模型") }
    }
}

extension Controller {
    func installSpeechKey(_ raw:String) async {
        let key = raw.trimmed
        guard configuring,!busy,DoubaoProtocol.validKey(key) else { return }
        if let reason = speechBudget.stopReason() { cloudMessage = reason; return }
        busy = true
        defer { busy = false }
        cloudMessage = "正在验证豆包 2.5，不上传录音…"
        do {
            try await DoubaoStream.verify(DoubaoSocket(key:key),mode:dailyMode)
            try Task.checkCancellation()
            guard configuring else { return }
            try await SpeechKey.save(key)
            dailyKey = key
            cloudConfigured = true
            setup.recognizer = .doubao
            saveSetup()
            cloudMessage = "已验证并存入本机钥匙串 · 已启用豆包 2.5"
        } catch {
            cloudMessage = error.localizedDescription
        }
    }
    func loadSpeechKey() async {
        guard dailyKey == nil else { return }
        let value = try? await SpeechKey.read()
        guard dailyKey == nil else { return }
        dailyKey = value
        cloudConfigured = value != nil
        if value == nil { cloudMessage = "未读取到可用 Key，请填入后验证。当前使用本机识别" }
    }
}
