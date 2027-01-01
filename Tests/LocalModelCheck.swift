import Foundation

@main struct LocalModelCheck {
    static func main() async throws {
        let dir = URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true).standardizedFileURL
        let root = URL(fileURLWithPath:CommandLine.arguments[2],isDirectory:true).standardizedFileURL
        let entry = LocalModel.packaged(root)
        precondition(entry.ready)
        precondition(LocalModel.identify(entry.model) == .sense)
        precondition(LocalModel.tokenFile(for:entry.model)?.path == entry.tokens.path)
        let models = LocalModel.discover(in:[entry.model.deletingLastPathComponent()])
        precondition(models.contains(where:{ $0.model.path == entry.model.path && $0.family == .sense }))
        for (name,digest) in RecommendedModel.files {
            try RecommendedModel.verify(name.hasSuffix("txt") ? entry.tokens : entry.model,digest:digest)
        }
        precondition((try? RecommendedModel.verify(entry.tokens,digest:"different")) == nil)
        try await SenseVoice.validate(entry,root:root)
        var profile = RemoteSetup()
        profile.localModel = entry
        profile.recognizer = .custom
        let decoded = try JSONDecoder().decode(RemoteSetup.self,from:JSONEncoder().encode(profile))
        precondition(decoded.localModel == entry && decoded.recognizer == .custom)
        let wave = try Data(contentsOf:dir.appendingPathComponent("voice.wav"))
        let words = try await SenseVoice.recognize(wav:wave,root:root,model:entry)
        precondition(!words.isEmpty)
        print("PASS: automatic model and vocabulary discovery, hashes, model probe, custom speech and saved selection")
        if CommandLine.arguments.contains("--download") {
            let copy = try await RecommendedModel.download(in:dir.appendingPathComponent("download-test"),root:root)
            precondition(copy.ready && LocalModel.identify(copy.model) == .sense)
            print("PASS: download, verify and atomic installation")
        }
    }
}
