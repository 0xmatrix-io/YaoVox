// SPDX-License-Identifier: GPL-3.0-only
import AppKit

/// Voice-only web destinations. The model supplies a spoken name, never
/// an address, a path or a browser command. All URLs are local constants.
enum BrowserSite:String,CaseIterable {
    case gmail = "Gmail"
    case searchConsole = "Google Search Console"

    var aliases:[String] {
        switch self {
        case .gmail:["gmail","谷歌邮箱"]
        case .searchConsole:["googlesearchconsole","谷歌搜索控制台","searchconsole"]
        }
    }
    var url:URL {
        switch self {
        case .gmail:URL(string:"https://mail.google.com/")!
        case .searchConsole:URL(string:"https://search.google.com/search-console")!
        }
    }
    static let browsers = ["com.google.Chrome","com.apple.Safari","com.microsoft.edgemac","org.mozilla.firefox"]
    static func named(_ name:String) -> Self? {
        let key = WindowCommand.name(name)
        return allCases.first{$0.aliases.contains(key)}
    }
    func requested(in words:String,browser:String) -> Bool {
        guard Self.browsers.contains(browser),!SpokenTarget.cancelled(words),
              !words.contains("://"),!words.contains("@"),
              words.range(of:#"[A-Za-z0-9][.][A-Za-z0-9]"#,options:.regularExpression) == nil else {return false}
        let key = WindowCommand.name(words)
        if (key.contains("谷歌浏览器") || key.contains("chrome")) && browser != "com.google.Chrome" {return false}
        if key.contains("safari") && browser != "com.apple.Safari" {return false}
        return aliases.contains(where:key.contains)
    }

    @MainActor func open(in app:NSRunningApplication,words:String) async throws {
        guard let id = app.bundleIdentifier,requested(in:words,browser:id),
              let target = NavigationConsent.App.installed(id),let location = app.bundleURL,
              location.resolvingSymlinksInPath().path == target.path,
              Desktop.foreground(app) else {throw LiveFocus.changed}
        try Task.checkCancellation()
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        config.createsNewApplicationInstance = false
        let result = try await NSWorkspace.shared.open([url],withApplicationAt:location,configuration:config)
        guard result.bundleIdentifier == id else {throw LiveFocus.changed}
    }
}
