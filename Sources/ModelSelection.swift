import AppKit
import UniformTypeIdentifiers

extension Controller {
    func detectModels() async {
        senseInstalled = SpeechEngine.sense.installed()
        systemReady = await Voice.installed()
        let folder = LocalModel.folder
        let installed = LocalModel.recommended()
        var roots = [folder]
        if let previous = setup.localModel?.model.deletingLastPathComponent(), !roots.contains(previous) {
            roots.append(previous)
        }
        let places = roots
        let models = await Task.detached(priority:.utility) { LocalModel.discover(in:places) }.value
        detectedModels = models.filter { $0 != installed }
        if let current = setup.localModel,current.ready,!detectedModels.contains(current) { detectedModels.insert(current,at:0) }
    }
    func selectEngine(_ engine:SpeechEngine) {
        guard !busy,recording.isEmpty else { return }
        setup.recognizer = engine
        saveSetup()
        if engine == .doubao && dailyKey == nil && persistent { Task { await loadSpeechKey() } }
    }
    func installModel(_ model:LocalModel? = nil) {
        guard !busy,configuring,recording.isEmpty else { return }
        modelStatus = model == nil ? "正在下载并校验 SenseVoice Small…" : "正在本机试运行模型…"
        busy = true
        modelTask = Task {
            defer { busy = false; modelTask = nil }
            do {
                if let model {
                    try await SenseVoice.validate(model)
                    try Task.checkCancellation()
                    setup.localModel = model
                    setup.recognizer = .custom
                    modelStatus = "已验证并启用 " + model.title
                } else {
                    if LocalModel.recommended() == nil { _ = try await RecommendedModel.download() }
                    senseInstalled = SpeechEngine.sense.installed()
                    guard senseInstalled else { throw Notice("本机缺少识别组件") }
                    if !cloudSelected { setup.recognizer = .sense }
                    modelStatus = "SenseVoice Small 已就绪"
                }
                saveSetup()
                await detectModels()
            } catch {
                modelStatus = Task.isCancelled ? "已取消，保留原设置" : error.localizedDescription + "。原设置已保留"
            }
        }
    }
}
