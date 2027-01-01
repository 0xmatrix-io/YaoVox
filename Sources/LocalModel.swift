import Foundation
import CryptoKit

struct LocalModel:Codable,Equatable,Sendable,Identifiable {
    enum Family:String,Codable,CaseIterable,Sendable {
        case sense = "SenseVoice", paraformer = "Paraformer"
    }
    var model:URL
    var tokens:URL
    var family:Family
    var id:URL { model }
    var title:String { family.rawValue + " · " + model.lastPathComponent }
    var ready:Bool { [model,tokens].allSatisfy { file in
        guard file.isFileURL,let info = try? file.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey]) else { return false }
        return info.isRegularFile == true && (info.fileSize ?? 0) > 0 && FileManager.default.isReadableFile(atPath:file.path)
    } }
    static var folder:URL { SpeechBudget.location.deletingLastPathComponent().appendingPathComponent("Models",isDirectory:true) }
    static func packaged(_ root:URL) -> Self {
        let dir = root.appendingPathComponent("Contents/Resources")
        return Self(model:dir.appendingPathComponent("SenseVoiceSmall.int8.onnx"),tokens:dir.appendingPathComponent("SenseVoiceSmall.tokens.txt"),family:.sense)
    }
    static func standard(_ dir:URL) -> Self {
        Self(model:dir.appendingPathComponent("model.int8.onnx"),tokens:dir.appendingPathComponent("tokens.txt"),family:.sense)
    }
    static func recommended(_ root:URL = Bundle.main.bundleURL) -> Self? {
        let bundled = packaged(root)
        if bundled.ready { return bundled }
        let downloaded = standard(folder.appendingPathComponent("SenseVoiceSmall-2024-07-17"))
        return downloaded.ready ? downloaded : nil
    }
    static func tokenFile(for file:URL) -> URL? {
        let parent = file.deletingLastPathComponent()
        let stem = file.deletingPathExtension()
        let names = [stem.lastPathComponent+".tokens.txt",stem.deletingPathExtension().lastPathComponent+".tokens.txt","tokens.txt"]
        return names.map { parent.appendingPathComponent($0) }.first { FileManager.default.isReadableFile(atPath:$0.path) }
    }
    // Model metadata is near the end of common sherpa-onnx exports. Only inspect a bounded tail.
    static func identify(_ file:URL) -> Family? {
        guard file.isFileURL,file.pathExtension.lowercased() == "onnx",let fh = try? FileHandle(forReadingFrom:file) else { return nil }
        defer { try? fh.close() }
        guard let size = try? fh.seekToEnd(),size > 0 else { return nil }
        do {
            try fh.seek(toOffset:size - min(size,131072))
            let tail = try fh.read(upToCount:131072) ?? Data()
            if let tag = tail.range(of:Data("model_type".utf8)) {
                let kind = String(decoding:tail[tag.upperBound...].prefix(42),as:UTF8.self).lowercased()
                if kind.contains("sense_voice") || kind.contains("sensevoice") { return .sense }
                if kind.contains("paraformer") && !kind.contains("streaming") { return .paraformer }
                return nil
            }
        } catch { return nil }
        let name = (file.deletingLastPathComponent().lastPathComponent + file.lastPathComponent).normalized
        if name.contains("sensevoice") { return .sense }
        if name.contains("paraformer") && !name.contains("streaming") { return .paraformer }
        return nil
    }
    static func discover(in roots:[URL]) -> [Self] {
        var result = [Self]()
        func contents(_ directory:URL) -> [URL] {
            (try? FileManager.default.contentsOfDirectory(at:directory,includingPropertiesForKeys:[.isDirectoryKey,.isSymbolicLinkKey],options:[.skipsHiddenFiles,.skipsPackageDescendants])) ?? []
        }
        for root in roots {
            let items = contents(root)
            let children = items.filter {
                guard let v = try? $0.resourceValues(forKeys:[.isDirectoryKey,.isSymbolicLinkKey]) else { return false }
                return v.isDirectory == true && v.isSymbolicLink != true
            }
            for url in items + children.prefix(32).flatMap(contents) where url.pathExtension.lowercased() == "onnx" {
                guard let vocab = tokenFile(for:url),let kind = identify(url) else { continue }
                let entry = Self(model:url,tokens:vocab,family:kind)
                if entry.ready && !result.contains(entry) { result.append(entry) }
            }
        }
        return result.sorted { $0.model.path < $1.model.path }
    }
}

enum RecommendedModel {
    static let source = "https://huggingface.co/csukuangfj/sherpa-onnx-sense-voice-zh-en-ja-ko-yue-2024-07-17/resolve/2365baeacb507f821a0c8120fcee3d484dba7a07/"
    static let files = [
        ("tokens.txt","f449eb28dc567533d7fa59be34e2abca8784f771850c78a47fb731a31429a1dc"),
        ("model.int8.onnx","c71f0ce00bec95b07744e116345e33d8cbbe08cef896382cf907bf4b51a2cd51")
    ]
    static func verify(_ url:URL,digest:String) throws {
        let file = try FileHandle(forReadingFrom:url)
        defer { try? file.close() }
        var hash = SHA256()
        while let bytes = try file.read(upToCount:1_048_576), !bytes.isEmpty {
            try Task.checkCancellation()
            hash.update(data:bytes)
        }
        guard hash.finalize().map({String(format:"%02x",$0)}).joined() == digest else { throw Notice("下载校验未通过，未安装模型") }
    }
    @concurrent static func download(in folder:URL = LocalModel.folder,root:URL = Bundle.main.bundleURL) async throws -> LocalModel {
        let dest = folder.appendingPathComponent("SenseVoiceSmall-2024-07-17",isDirectory:true)
        let temp = folder.appendingPathComponent(".install-"+UUID().uuidString,isDirectory:true)
        let fm = FileManager.default
        try fm.createDirectory(at:temp,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        defer { try? fm.removeItem(at:temp) }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForResource = 900
        let session = URLSession(configuration:config)
        defer { session.invalidateAndCancel() }
        for (name,digest) in files {
            try Task.checkCancellation()
            let (file,response) = try await session.download(from:URL(string:source+name)!)
            defer { try? fm.removeItem(at:file) }
            guard let http = response as? HTTPURLResponse,http.statusCode == 200,http.url?.scheme == "https" else { throw Notice("模型下载失败，请检查网络") }
            try verify(file,digest:digest)
            try fm.moveItem(at:file,to:temp.appendingPathComponent(name))
        }
        try await SenseVoice.validate(.standard(temp),root:root)
        try Task.checkCancellation()
        try fm.moveItem(at:temp,to:dest)
        return .standard(dest)
    }
}
