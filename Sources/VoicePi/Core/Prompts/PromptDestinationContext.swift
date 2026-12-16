import AppKit
import Foundation
import os

struct PromptDestinationContext: Equatable {
    let appBundleID: String?
    let websiteHost: String?

    init(
        appBundleID: String? = nil,
        websiteHost: String? = nil,
        websiteURL: URL? = nil
    ) {
        self.appBundleID = Self.normalizedAppBundleID(appBundleID)
        self.websiteHost = Self.normalizedWebsiteHost(websiteHost) ?? websiteURL.flatMap(Self.normalizedHost(from:))
    }

    static func normalizedAppBundleID(_ value: String?) -> String? {
        guard let value, !value.isEmpty else { return nil }
        let normalized = DictionaryNormalization.normalized(value)
        return normalized.isEmpty ? nil : normalized
    }

    private static let dotCharacterSet = CharacterSet(charactersIn: ".")

    static func normalizedWebsiteHost(_ value: String?) -> String? {
        guard let value, !value.isEmpty else { return nil }

        // Fast path for plain ASCII hostnames (no scheme, path, port, query, fragment, or whitespace).
        var copy = value
        if let fastHost: String = copy.withUTF8({ buf in
            let count = buf.count
            guard count > 0, let base = buf.baseAddress else { return "" }
            var start = 0
            while start < count {
                let b = base[start]
                if b >= 0x80 { return nil }
                if !DictionaryScalarClassifier.isASCIIWhitespace(b) { break }
                start += 1
            }
            var end = count
            while end > start {
                let b = base[end - 1]
                if b >= 0x80 { return nil }
                if !DictionaryScalarClassifier.isASCIIWhitespace(b) { break }
                end -= 1
            }
            if start == end { return "" }
            while start < end && base[start] == 0x2E { start += 1 }
            while end > start && base[end - 1] == 0x2E { end -= 1 }
            if start == end { return "" }

            var hasUpper = false
            var i = start
            while i < end {
                let b = base[i]
                if b >= 0x80 || b <= 0x20 || b == 0x3A || b == 0x2F || b == 0x3F || b == 0x23
                    || b == 0x40 || b == 0x25 || b == 0x5B || b == 0x5D {
                    return nil
                }
                if b >= 0x41 && b <= 0x5A { hasUpper = true }
                i += 1
            }
            let len = end - start
            if !hasUpper && start == 0 && end == count {
                return value
            }
            return String(unsafeUninitializedCapacity: len) { dst in
                let dstBase = dst.baseAddress!
                for k in 0..<len {
                    dstBase[k] = DictionaryScalarClassifier.asciiLowercased(base[start + k])
                }
                return len
            }
        }) {
            return fastHost.isEmpty ? nil : fastHost
        }

        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return nil }

        if let url = URL(string: trimmed), let host = normalizedHost(from: url) {
            return host
        }

        if let url = URL(string: "https://\(trimmed)"), let host = normalizedHost(from: url) {
            return host
        }

        return trimmed
            .split(separator: "/")
            .first
            .map(String.init)?
            .trimmingCharacters(in: Self.dotCharacterSet)
    }

    private static func normalizedHost(from url: URL) -> String? {
        guard let rawHost = url.host, !rawHost.isEmpty else { return nil }
        let host = rawHost.trimmingCharacters(in: Self.dotCharacterSet).lowercased()
        return host.isEmpty ? nil : host
    }
}

protocol BrowserURLReading {
    func currentURL(for bundleID: String) -> URL?
}

struct AppleScriptBrowserURLReader: BrowserURLReading {
    private final class CompiledScriptBox: @unchecked Sendable {
        let script: NSAppleScript
        init(_ script: NSAppleScript) { self.script = script }
    }

    private static let compiledScriptCache = OSAllocatedUnfairLock<[String: CompiledScriptBox]>(initialState: [:])

    func currentURL(for bundleID: String) -> URL? {
        guard let normalizedID = PromptDestinationContext.normalizedAppBundleID(bundleID),
              let style = BrowserScriptStyle(normalizedBundleID: normalizedID) else {
            return nil
        }

        guard let script = compiledScript(for: normalizedID, rawBundleID: bundleID, style: style) else {
            return nil
        }

        var error: NSDictionary?
        guard
            let result = script.executeAndReturnError(&error).stringValue,
            error == nil
        else {
            return nil
        }

        let trimmed = DictionaryNormalization.trimmed(result)
        return trimmed.isEmpty ? nil : URL(string: trimmed)
    }

    private func compiledScript(
        for normalizedID: String,
        rawBundleID: String,
        style: BrowserScriptStyle
    ) -> NSAppleScript? {
        if let cached = Self.compiledScriptCache.withLock({ $0[normalizedID] }) {
            return cached.script
        }

        let source: String
        switch style {
        case .safari:
            source = #"tell application id "\#(rawBundleID)" to return URL of front document"#
        case .chromium:
            source = #"tell application id "\#(rawBundleID)" to return URL of active tab of front window"#
        }

        guard let script = NSAppleScript(source: source) else {
            return nil
        }
        var compileError: NSDictionary?
        _ = script.compileAndReturnError(&compileError)
        let box = CompiledScriptBox(script)
        Self.compiledScriptCache.withLock { $0[normalizedID] = box }
        return script
    }

    private enum BrowserScriptStyle {
        case safari
        case chromium

        init?(normalizedBundleID: String) {
            switch normalizedBundleID {
            case "com.apple.safari", "com.apple.safaritechnologypreview":
                self = .safari
            case
                "com.google.chrome",
                "com.google.chrome.canary",
                "org.chromium.chromium",
                "com.brave.browser",
                "com.microsoft.edgemac",
                "company.thebrowser.browser",
                "com.vivaldi.vivaldi":
                self = .chromium
            default:
                return nil
            }
        }
    }
}

struct PromptDestinationInspector {
    var workspace: NSWorkspace
    var browserURLReader: BrowserURLReading

    init(
        workspace: NSWorkspace = .shared,
        browserURLReader: BrowserURLReading = AppleScriptBrowserURLReader()
    ) {
        self.workspace = workspace
        self.browserURLReader = browserURLReader
    }

    func currentDestinationContext(includeWebsiteHost: Bool = true) -> PromptDestinationContext {
        currentDestinationContext { _ in includeWebsiteHost }
    }

    func currentDestinationContext(
        shouldIncludeWebsiteHost: (String?) -> Bool
    ) -> PromptDestinationContext {
        let rawBundleID = workspace.frontmostApplication?.bundleIdentifier
        let bundleID = PromptDestinationContext.normalizedAppBundleID(rawBundleID)
        let websiteURL: URL?
        if let rawBundleID, shouldIncludeWebsiteHost(bundleID) {
            websiteURL = browserURLReader.currentURL(for: rawBundleID)
        } else {
            websiteURL = nil
        }

        return PromptDestinationContext(
            appBundleID: bundleID,
            websiteURL: websiteURL
        )
    }
}
