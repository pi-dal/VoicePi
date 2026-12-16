import Testing
@testable import VoicePi

struct StatusBarIconTests {
    @Test
    @MainActor
    func menuBarUsesBundledAppIconForIdleState() {
        #expect(StatusBarController.statusBarIconResourceName(isRecording: false) == "AppIcon")
    }

    @Test
    @MainActor
    func menuBarUsesBundledAppIconForRecordingState() {
        #expect(StatusBarController.statusBarIconResourceName(isRecording: true) == "AppIcon")
    }

    @Test
    @MainActor
    func brandIconCachesLoadedImagesAcrossCalls() {
        let first = VoicePiBrandIcon.statusBarImage(isRecording: false)
        let second = VoicePiBrandIcon.statusBarImage(isRecording: false)
        #expect(first === second)
    }
}
