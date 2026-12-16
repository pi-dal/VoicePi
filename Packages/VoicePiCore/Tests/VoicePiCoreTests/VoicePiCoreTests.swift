import XCTest
@testable import VoicePiCore

final class VoicePiCoreTests: XCTestCase {

    // MARK: - ProfileModels Tests

    func testPromptProfileDefaults() {
        let profile = PromptProfile(
            title: "Test Profile",
            promptBody: "Clean up this text."
        )

        XCTAssertEqual(profile.title, "Test Profile")
        XCTAssertEqual(profile.promptBody, "Clean up this text.")
        XCTAssertFalse(profile.isDefault)
        XCTAssertFalse(profile.id.isEmpty)
    }

    func testPromptProfileBuiltInDefault() {
        let defaultProfile = PromptProfile.builtInDefault

        XCTAssertEqual(defaultProfile.id, "default")
        XCTAssertEqual(defaultProfile.title, "Default")
        XCTAssertTrue(defaultProfile.isDefault)
    }

    // MARK: - VoicePiSharedConfig (new model)

    func testDefaultConfigShape() {
        let config = VoicePiSharedConfig()

        XCTAssertEqual(config.profiles.count, 1)
        XCTAssertEqual(config.profiles.first?.id, "default")
        XCTAssertEqual(config.keyboardActiveProfileIDs.count, 5)
        XCTAssertEqual(config.keyboardActiveProfileIDs[0], "default")
        XCTAssertNil(config.keyboardActiveProfileIDs[1])
        XCTAssertEqual(config.selectedKeyboardActiveIndex, 0)
        XCTAssertEqual(config.asrConfig.provider, .openAICompatible)
        XCTAssertEqual(config.refinementConfig.model, "gpt-4o-mini")
    }

    func testActiveProfile() {
        let config = VoicePiSharedConfig()

        let active = config.activeProfile
        XCTAssertNotNil(active)
        XCTAssertEqual(active?.id, "default")
    }

    func testCreateProfile() {
        var config = VoicePiSharedConfig()
        let newProfile = PromptProfile(title: "Custom", promptBody: "Custom prompt")

        config.createProfile(newProfile)

        XCTAssertEqual(config.profiles.count, 2)
        XCTAssertTrue(config.profiles.contains(where: { $0.title == "Custom" }))
    }

    func testUpdateProfile() {
        var config = VoicePiSharedConfig()
        let original = config.profiles[0]

        var updated = original
        updated.title = "Updated Title"
        config.updateProfile(updated)

        XCTAssertEqual(config.profiles[0].title, "Updated Title")
        XCTAssertEqual(config.profiles.count, 1)
    }

    func testUpdateProfileCreatesIfNotFound() {
        var config = VoicePiSharedConfig()
        let newProfile = PromptProfile(id: "new-id", title: "Brand New", promptBody: "Test")

        config.updateProfile(newProfile)

        XCTAssertEqual(config.profiles.count, 2)
        XCTAssertTrue(config.profiles.contains(where: { $0.id == "new-id" }))
    }

    func testDeleteProfile() {
        var config = VoicePiSharedConfig()
        let p1 = PromptProfile(id: "p1", title: "Profile 1", promptBody: "Test1")
        let p2 = PromptProfile(id: "p2", title: "Profile 2", promptBody: "Test2")
        config.createProfile(p1)
        config.createProfile(p2)

        config.deleteProfile(by: "p1")

        XCTAssertEqual(config.profiles.count, 2) // default + p2 remain
        XCTAssertFalse(config.profiles.contains(where: { $0.id == "p1" }))
    }

    func testDeleteProfileCleansUpKeyboardActiveSet() {
        var config = VoicePiSharedConfig()
        let p1 = PromptProfile(id: "p1", title: "P1", promptBody: "T")
        let p2 = PromptProfile(id: "p2", title: "P2", promptBody: "T")
        config.createProfile(p1)
        config.createProfile(p2)
        config.assignProfileToKeyboard(id: "p1", at: 1)
        config.assignProfileToKeyboard(id: "p2", at: 2)
        config.markKeyboardActiveIndex(1) // p1 is "in use"

        config.deleteProfile(by: "p1")

        // p1 should be gone from both library and keyboard active set
        XCTAssertEqual(config.keyboardActiveProfileIDs[1], nil)
        // selectedKeyboardActiveIndex should have converged to first valid active slot (0 = default)
        XCTAssertEqual(config.selectedKeyboardActiveIndex, 0)
    }

    func testDeleteProfileCleansUpAllKeyboardSlots() {
        var config = VoicePiSharedConfig()
        let p1 = PromptProfile(id: "p1", title: "P1", promptBody: "T")
        config.createProfile(p1)
        config.assignProfileToKeyboard(id: "p1", at: 1)
        config.assignProfileToKeyboard(id: "p1", at: 3) // same profile, different slot (should be deduped by assignProfileToKeyboard)

        // After assign at slot 3, the slot 1 ref should have been cleared
        XCTAssertNil(config.keyboardActiveProfileIDs[1])
        XCTAssertEqual(config.keyboardActiveProfileIDs[3], "p1")

        config.deleteProfile(by: "p1")
        XCTAssertNil(config.keyboardActiveProfileIDs[3])
    }

    func testAssignProfileToKeyboard() {
        var config = VoicePiSharedConfig()
        let p1 = PromptProfile(id: "p1", title: "P1", promptBody: "T")
        config.createProfile(p1)

        config.assignProfileToKeyboard(id: "p1", at: 2)

        XCTAssertEqual(config.keyboardActiveProfileIDs[2], "p1")
        // Slot 0 still has default — assign only targets one slot
    }

    func testAssignProfileDedupesAcrossSlots() {
        var config = VoicePiSharedConfig()
        let p1 = PromptProfile(id: "p1", title: "P1", promptBody: "T")
        config.createProfile(p1)
        config.assignProfileToKeyboard(id: "p1", at: 1)
        config.assignProfileToKeyboard(id: "p1", at: 4)

        // Should have moved from slot 1 to slot 4
        XCTAssertNil(config.keyboardActiveProfileIDs[1])
        XCTAssertEqual(config.keyboardActiveProfileIDs[4], "p1")
    }

    func testRemoveProfileFromKeyboard() {
        var config = VoicePiSharedConfig()
        config.keyboardActiveProfileIDs = ["default", "p1", nil, nil, nil]
        config.selectedKeyboardActiveIndex = 1

        config.removeProfileFromKeyboard(at: 1)

        XCTAssertNil(config.keyboardActiveProfileIDs[1])
        // Next valid slot is 0 (default)
        XCTAssertEqual(config.selectedKeyboardActiveIndex, 0)
    }

    func testRemoveProfileConvergesWhenNoValidRemain() {
        var config = VoicePiSharedConfig()
        config.keyboardActiveProfileIDs = [nil, nil, nil, nil, nil]
        config.selectedKeyboardActiveIndex = 2

        // Remove from slot 0 (already nil — should no-op the slot change and keep index where it is)
        config.removeProfileFromKeyboard(at: 2)

        XCTAssertNil(config.keyboardActiveProfileIDs[2])
        // No valid active profiles remain — index stays
        // (exact behavior: index unchanged since there's no valid slot to converge to)
    }

    func testMarkKeyboardActiveIndex() {
        var config = VoicePiSharedConfig()
        let p1 = PromptProfile(id: "p1", title: "P1", promptBody: "T")
        config.createProfile(p1)
        config.assignProfileToKeyboard(id: "p1", at: 3)

        config.markKeyboardActiveIndex(3)

        XCTAssertEqual(config.selectedKeyboardActiveIndex, 3)
        XCTAssertEqual(config.activeProfile?.id, "p1")
    }

    func testMarkKeyboardActiveIndexRejectsEmptySlot() {
        var config = VoicePiSharedConfig()
        config.selectedKeyboardActiveIndex = 0

        // Slot 2 is nil — marking it should no-op
        config.markKeyboardActiveIndex(2)

        XCTAssertEqual(config.selectedKeyboardActiveIndex, 0) // unchanged
    }

    func testKeyboardActiveProfilesHelper() {
        var config = VoicePiSharedConfig()
        let p1 = PromptProfile(id: "p1", title: "P1", promptBody: "T")
        config.createProfile(p1)
        config.assignProfileToKeyboard(id: "p1", at: 3)

        let active = config.keyboardActiveProfiles

        XCTAssertEqual(active.count, 5)
        XCTAssertEqual(active[0].profile?.id, "default")
        XCTAssertNil(active[1].profile)
        XCTAssertNil(active[2].profile)
        XCTAssertEqual(active[3].profile?.title, "P1")
        XCTAssertNil(active[4].profile)
    }

    // MARK: - Keyboard Shift Mode

    func testKeyboardShiftModeCyclesToCapsLockAndResetsAfterLetter() {
        var shiftMode = KeyboardShiftMode.off

        shiftMode.handleShiftTap()
        XCTAssertEqual(shiftMode, .shifted)
        XCTAssertTrue(shiftMode.shouldUppercaseLetters)
        XCTAssertFalse(shiftMode.isCapsLocked)

        shiftMode.handleShiftTap()
        XCTAssertEqual(shiftMode, .capsLocked)
        XCTAssertTrue(shiftMode.shouldUppercaseLetters)
        XCTAssertTrue(shiftMode.isCapsLocked)

        shiftMode.handleLetterPress()
        XCTAssertEqual(shiftMode, .capsLocked)

        shiftMode.handleShiftTap()
        XCTAssertEqual(shiftMode, .off)
        XCTAssertFalse(shiftMode.shouldUppercaseLetters)
        XCTAssertFalse(shiftMode.isCapsLocked)
    }

    func testKeyboardShiftModeResetsAfterSingleShiftLetter() {
        var shiftMode = KeyboardShiftMode.off

        shiftMode.handleShiftTap()
        shiftMode.handleLetterPress()

        XCTAssertEqual(shiftMode, .off)
    }

    // MARK: - Codable Serialization

    func testPromptProfileCodable() throws {
        let profile = PromptProfile(title: "Test", promptBody: "Body", isDefault: false)
        let data = try JSONEncoder().encode(profile)
        let decoded = try JSONDecoder().decode(PromptProfile.self, from: data)

        XCTAssertEqual(profile.id, decoded.id)
        XCTAssertEqual(profile.title, decoded.title)
        XCTAssertEqual(profile.promptBody, decoded.promptBody)
        XCTAssertEqual(profile.isDefault, decoded.isDefault)
    }

    func testVoicePiSharedConfigCodable() throws {
        var config = VoicePiSharedConfig()
        config.asrConfig.apiKey = "sk-test-key"
        let p1 = PromptProfile(id: "p1", title: "Test Profile", promptBody: "Test")
        config.createProfile(p1)

        let data = try JSONEncoder().encode(config)
        let decoded = try JSONDecoder().decode(VoicePiSharedConfig.self, from: data)

        XCTAssertEqual(decoded.asrConfig.apiKey, "sk-test-key")
        XCTAssertEqual(decoded.profiles.count, 2)
        XCTAssertEqual(decoded.keyboardActiveProfileIDs.count, 5)
    }

    // MARK: - Migration from old slots model

    func testMigrationFromOldSlotsPayload() throws {
        let json = """
        {
            "slots": [
                {"slotIndex": 0, "profile": {"id": "default", "title": "Default", "promptBody": "Test", "isDefault": true}, "isActive": true},
                {"slotIndex": 1, "profile": {"id": "p1", "title": "Meeting", "promptBody": "Meeting prompt", "isDefault": false}, "isActive": false},
                {"slotIndex": 2, "profile": null, "isActive": false},
                {"slotIndex": 3, "profile": null, "isActive": false},
                {"slotIndex": 4, "profile": null, "isActive": false}
            ],
            "selectedSlotIndex": 0,
            "asrConfig": {"provider": "openai", "baseURL": "https://api.openai.com", "apiKey": "", "model": "whisper-1"},
            "refinementConfig": {"provider": "openai", "baseURL": "https://api.openai.com", "apiKey": "", "model": "gpt-4o-mini", "enabled": true, "autoCommitDelaySeconds": 1},
            "usageStats": {"commitCount": 0, "recordingCount": 0, "totalAudioSeconds": 0}
        }
        """.data(using: .utf8)!

        let config = try JSONDecoder().decode(VoicePiSharedConfig.self, from: json)

        // Migrated profiles
        XCTAssertEqual(config.profiles.count, 2)
        XCTAssertTrue(config.profiles.contains(where: { $0.id == "default" }))
        XCTAssertTrue(config.profiles.contains(where: { $0.id == "p1" }))

        // Migrated keyboard active IDs
        XCTAssertEqual(config.keyboardActiveProfileIDs.count, 5)
        XCTAssertEqual(config.keyboardActiveProfileIDs[0], "default")
        XCTAssertEqual(config.keyboardActiveProfileIDs[1], "p1")
        XCTAssertNil(config.keyboardActiveProfileIDs[2])
        XCTAssertNil(config.keyboardActiveProfileIDs[3])
        XCTAssertNil(config.keyboardActiveProfileIDs[4])

        // Migrated selection
        XCTAssertEqual(config.selectedKeyboardActiveIndex, 0)
        XCTAssertEqual(config.activeProfile?.id, "default")
    }

    func testMigrationNoProfilesInLegacySlots() throws {
        let json = """
        {
            "slots": [
                {"slotIndex": 0, "profile": null, "isActive": false},
                {"slotIndex": 1, "profile": null, "isActive": false},
                {"slotIndex": 2, "profile": null, "isActive": false},
                {"slotIndex": 3, "profile": null, "isActive": false},
                {"slotIndex": 4, "profile": null, "isActive": false}
            ],
            "selectedSlotIndex": 0
        }
        """.data(using: .utf8)!

        let config = try JSONDecoder().decode(VoicePiSharedConfig.self, from: json)

        // Falls back to built-in default in library, but all keyboard slots map to nil
        XCTAssertEqual(config.profiles.count, 1)
        XCTAssertEqual(config.profiles.first?.id, "default")
        // All 5 keyboard slots are nil — legacy config had no profiles assigned
        XCTAssertNil(config.keyboardActiveProfileIDs[0])
    }

    // MARK: - ASRConfig Tests

    func testASRConfig() {
        let config = ASRConfig(
            provider: "openai",
            baseURL: "https://api.openai.com",
            apiKey: "sk-test",
            model: "whisper-1"
        )

        XCTAssertEqual(config.provider, .openAICompatible)
        XCTAssertEqual(config.baseURL, "https://api.openai.com")
        XCTAssertEqual(config.apiKey, "sk-test")
        XCTAssertEqual(config.model, "whisper-1")
    }

    func testASRConfigDefaults() {
        let config = ASRConfig()

        XCTAssertEqual(config.provider, .openAICompatible)
        XCTAssertEqual(config.baseURL, "https://api.openai.com")
        XCTAssertEqual(config.apiKey, "")
        XCTAssertEqual(config.model, "whisper-1")
        XCTAssertEqual(config.volcengineAppID, "")
    }

    func testASRConfigCodable() throws {
        let config = ASRConfig(provider: "deepgram", baseURL: "https://api.deepgram.com", model: "base")
        let data = try JSONEncoder().encode(config)
        let decoded = try JSONDecoder().decode(ASRConfig.self, from: data)

        XCTAssertEqual(decoded.provider, .openAICompatible)
        XCTAssertEqual(decoded.model, "base")
    }

    // MARK: - RefinementConfig Tests

    func testRefinementConfig() {
        let config = RefinementConfig(
            provider: "openai",
            baseURL: "https://api.openai.com",
            apiKey: "sk-test",
            model: "gpt-4o-mini",
            enabled: true,
            autoCommitDelaySeconds: 2.0
        )

        XCTAssertEqual(config.provider, "openai")
        XCTAssertEqual(config.model, "gpt-4o-mini")
        XCTAssertTrue(config.enabled)
        XCTAssertEqual(config.autoCommitDelaySeconds, 2.0)
    }

    func testRefinementConfigDefaults() {
        let config = RefinementConfig()

        XCTAssertEqual(config.provider, "openai")
        XCTAssertEqual(config.baseURL, "https://api.openai.com")
        XCTAssertEqual(config.apiKey, "")
        XCTAssertEqual(config.model, "gpt-4o-mini")
        XCTAssertTrue(config.enabled)
        XCTAssertEqual(config.autoCommitDelaySeconds, 1.0)
    }

    func testRefinementConfigCodable() throws {
        var config = RefinementConfig()
        config.enabled = false

        let data = try JSONEncoder().encode(config)
        let decoded = try JSONDecoder().decode(RefinementConfig.self, from: data)

        XCTAssertFalse(decoded.enabled)
    }

    // MARK: - SharedProfileDefaults

    func testSharedProfileDefaultsReadWrite() {
        let defaults = SharedProfileDefaults(suiteName: "group.com.pidal.voicepi.shared")

        var config = defaults.sharedConfig
        config.asrConfig.apiKey = "test-key-123"
        defaults.sharedConfig = config

        XCTAssertEqual(defaults.sharedConfig.asrConfig.apiKey, "test-key-123")
    }

    func testCreateAndUpdateProfileViaDefaults() {
        let defaults = SharedProfileDefaults(suiteName: "group.com.pidal.voicepi.shared")
        let p1 = PromptProfile(id: "test-p1", title: "Test", promptBody: "Body")

        defaults.createProfile(p1)
        XCTAssertTrue(defaults.sharedConfig.profiles.contains(where: { $0.id == "test-p1" }))

        let updated = PromptProfile(id: "test-p1", title: "Updated", promptBody: "New Body")
        defaults.updateProfile(updated)
        XCTAssertEqual(defaults.sharedConfig.profiles.first(where: { $0.id == "test-p1" })?.title, "Updated")
    }

    func testActiveProfileViaDefaults() {
        let defaults = SharedProfileDefaults(suiteName: "group.com.pidal.voicepi.shared")
        defaults.resetToDefaults()

        // Default: built-in default at index 0
        XCTAssertNotNil(defaults.activeProfile)
        XCTAssertEqual(defaults.activeProfile?.id, "default")
    }

    // MARK: - P1: ASRConfig Decode Compatibility

    func testLegacyOpenAIProviderDecodesToOpenAICompatible() throws {
        let json = """
        {
            "provider": "openai",
            "baseURL": "https://api.openai.com",
            "apiKey": "sk-legacy",
            "model": "whisper-1"
        }
        """.data(using: .utf8)!

        let config = try JSONDecoder().decode(ASRConfig.self, from: json)

        XCTAssertEqual(config.provider, .openAICompatible)
        XCTAssertEqual(config.baseURL, "https://api.openai.com")
        XCTAssertEqual(config.apiKey, "sk-legacy")
        XCTAssertEqual(config.model, "whisper-1")
        XCTAssertEqual(config.volcengineAppID, "", "Missing key defaults to empty string")
    }

    func testNewConfigRoundTrips() throws {
        let original = ASRConfig(
            provider: .volcengine,
            baseURL: "wss://openspeech.bytedance.com/api/v3/sauc/bigmodel",
            apiKey: "sk-volc",
            model: "bigmodel",
            volcengineAppID: "1234567890"
        )

        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(ASRConfig.self, from: data)

        XCTAssertEqual(decoded.provider, .volcengine)
        XCTAssertEqual(decoded.baseURL, original.baseURL)
        XCTAssertEqual(decoded.apiKey, original.apiKey)
        XCTAssertEqual(decoded.model, original.model)
        XCTAssertEqual(decoded.volcengineAppID, "1234567890")
    }

    func testMissingVolcengineAppIDKeyDecodesAsEmpty() throws {
        let json = """
        {
            "provider": "volcengine",
            "baseURL": "wss://example.com",
            "apiKey": "sk-test",
            "model": "bigmodel"
        }
        """.data(using: .utf8)!

        let config = try JSONDecoder().decode(ASRConfig.self, from: json)

        XCTAssertEqual(config.provider, .volcengine)
        XCTAssertEqual(config.volcengineAppID, "", "Missing volcengineAppID key must not crash")
    }

    func testUnknownProviderFallsBackToOpenAICompatible() throws {
        let json = """
        {
            "provider": "some-future-provider",
            "baseURL": "https://example.com",
            "apiKey": "sk-test",
            "model": "future-model"
        }
        """.data(using: .utf8)!

        let config = try JSONDecoder().decode(ASRConfig.self, from: json)

        XCTAssertEqual(config.provider, .openAICompatible, "Unknown provider must fall back to openAICompatible")
        XCTAssertEqual(config.model, "future-model")
    }
}
