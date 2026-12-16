import AppKit
import Foundation

@MainActor
enum VoicePiBrandIcon {
    private static var cachedRawAppIcon: NSImage?
    private static var didAttemptRawAppIconLoad = false
    private static var cachedStatusBarImage: NSImage?
    private static var cachedFallbackIdleImage: NSImage?
    private static var cachedFallbackRecordingImage: NSImage?

    static func appIconImage() -> NSImage? {
        if !didAttemptRawAppIconLoad {
            didAttemptRawAppIconLoad = true
            if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
               let image = NSImage(contentsOf: url) {
                cachedRawAppIcon = image
            }
        }
        return cachedRawAppIcon ?? NSApp?.applicationIconImage
    }

    static func settingsBrandIcon() -> NSImage? {
        if let appIcon = NSApp?.applicationIconImage, appIcon.size.width > 0 {
            return appIcon
        }
        return appIconImage() ?? NSImage(systemSymbolName: "waveform", accessibilityDescription: "VoicePi")
    }

    static func statusBarImage(isRecording: Bool) -> NSImage? {
        if let cachedStatusBarImage {
            return cachedStatusBarImage
        }

        if let raw = appIconImage(), cachedRawAppIcon != nil {
            let sized = (raw.copy() as? NSImage) ?? raw
            sized.size = NSSize(width: 18, height: 18)
            sized.isTemplate = false
            cachedStatusBarImage = sized
            return sized
        }

        if isRecording {
            if let cachedFallbackRecordingImage {
                return cachedFallbackRecordingImage
            }
            let image = NSImage(
                systemSymbolName: "mic.circle.fill",
                accessibilityDescription: "VoicePi"
            )
            cachedFallbackRecordingImage = image
            return image
        } else {
            if let cachedFallbackIdleImage {
                return cachedFallbackIdleImage
            }
            let image = NSImage(
                systemSymbolName: "waveform.circle",
                accessibilityDescription: "VoicePi"
            )
            cachedFallbackIdleImage = image
            return image
        }
    }
}
