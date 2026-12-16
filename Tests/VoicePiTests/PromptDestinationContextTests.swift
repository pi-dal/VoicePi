import Foundation
import Testing
@testable import VoicePi

struct PromptDestinationContextTests {
    @Test
    func normalizedAppBundleIDTrimsAndLowercases() {
        let raw = "  COM.Tinyspeck.SlackMacGap "
        #expect(
            PromptDestinationContext.normalizedAppBundleID(raw)
                == "com.tinyspeck.slackmacgap"
        )
    }

    @Test
    func normalizedWebsiteHostHandlesURLsAndPlainHosts() {
        #expect(
            PromptDestinationContext.normalizedWebsiteHost("https://mail.google.com/a/example")
                == "mail.google.com"
        )
        #expect(
            PromptDestinationContext.normalizedWebsiteHost("MAIL.Google.com")
                == "mail.google.com"
        )
        #expect(
            PromptDestinationContext.normalizedWebsiteHost("trello.com")
                == "trello.com"
        )
        #expect(
            PromptDestinationContext.normalizedWebsiteHost("  *.notion.so  ")
                == "*.notion.so"
        )
    }

    @Test
    func promptPresetMatchesBrowserHostWildcard() {
        let preset = PromptPreset(
            id: "user.notion",
            title: "Notion Reply",
            body: "Use quick notetaking style.",
            source: .user,
            websiteHosts: ["*.notion.so"]
        )
        let destination = PromptDestinationContext(
            appBundleID: "com.google.Chrome",
            websiteHost: "app.notion.so"
        )

        #expect(preset.matches(destination: destination))
    }

    @Test
    func promptPresetMatchesAppBundleID() {
        let preset = PromptPreset(
            id: "user.slack",
            title: "Slack Reply",
            body: "Short Slack tone.",
            source: .user,
            appBundleIDs: ["com.tinyspeck.slackmacgap"]
        )
        let destination = PromptDestinationContext(appBundleID: "COM.TINYSPECK.SLACKMACGAP")

        #expect(preset.matches(destination: destination))
    }

    @Test
    func inspectorSkipsBrowserURLReaderWhenWebsiteLookupIsDisabled() {
        final class CountingBrowserURLReader: BrowserURLReading {
            private(set) var calls = 0
            func currentURL(for bundleID: String) -> URL? {
                calls += 1
                return URL(string: "https://example.com")
            }
        }

        let reader = CountingBrowserURLReader()
        let inspector = PromptDestinationInspector(browserURLReader: reader)
        _ = inspector.currentDestinationContext(includeWebsiteHost: false)

        #expect(reader.calls == 0)
    }

    @Test
    @MainActor
    func websiteHostQueryGatingSkipsWhenStrictModeOffOrAppAlreadyBound() {
        let suiteName = "VoicePiTests.PromptGating.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let model = AppModel(defaults: defaults)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        #expect(model.hasWebsitePromptBindings == false)
        #expect(model.shouldQueryWebsiteHostForDestination(bundleID: "com.google.chrome") == false)

        _ = model.createUserPromptPreset(
            title: "Docs",
            body: "Docs prompt",
            appBundleIDs: ["com.apple.notes"],
            websiteHosts: ["docs.example.com"]
        )
        #expect(model.hasWebsitePromptBindings == true)
        #expect(model.shouldQueryWebsiteHostForDestination(bundleID: "com.google.chrome") == true)
        // App already matches an app-bound preset -> skip AppleScript browser query!
        #expect(model.shouldQueryWebsiteHostForDestination(bundleID: "com.apple.notes") == false)

        model.setPromptStrictModeEnabled(false)
        #expect(model.hasWebsitePromptBindings == false)
        #expect(model.shouldQueryWebsiteHostForDestination(bundleID: "com.google.chrome") == false)
    }

    @Test
    func websiteHostWildcardDoesNotMatchBareDomainOrFalseSuffix() {
        let preset = PromptPreset(
            id: "user.notion",
            title: "Notion",
            body: "Body",
            source: .user,
            websiteHosts: ["*.notion.so"]
        )
        #expect(preset.matchesWebsiteHost("app.notion.so") == true)
        #expect(preset.matchesWebsiteHost("notion.so") == false)
        #expect(preset.matchesWebsiteHost("evilnotion.so") == false)
    }
}
