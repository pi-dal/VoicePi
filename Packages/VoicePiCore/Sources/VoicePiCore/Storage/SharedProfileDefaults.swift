import Foundation
import os
import OSLog

// MARK: - Shared Profile Defaults

/// Cross-process config persistence between Host App and Keyboard Extension.
///
/// **Why no cached UserDefaults / fileURL**: iOS UserDefaults caches per-process.
/// When the host app writes a new config and calls `synchronize()`, the keyboard
/// extension's previously-created `UserDefaults` instance may return stale cached
/// data.  Creating a fresh `UserDefaults(suiteName:)` on every read forces the
/// system to re-resolve from the backing store.
///
/// Similarly, `configFileURL` must be resolved fresh each time because the
/// `FileManager.containerURL` result is stable but the cached URL can go stale
/// across process lifecycle changes.
public final class SharedProfileDefaults: @unchecked Sendable {

    // MARK: - Constants

    public static let suiteName = "group.com.pidal.voicepi.shared"
    private static let configKey = "voicepi.shared.config"
    private static let configFileName = "voicepi_config.json"

    private struct FileFingerprint: Equatable, Sendable {
        let inode: UInt64
        let size: Int64
        let mtimeSec: Int
        let mtimeNsec: Int
    }

    private struct CacheState: Sendable {
        var config: VoicePiSharedConfig?
        var fingerprint: FileFingerprint?
    }

    // MARK: - Stored

    private let suiteName: String
    private let cacheLock = OSAllocatedUnfairLock(initialState: CacheState())

    private static func fileFingerprint(at url: URL) -> FileFingerprint? {
        var st = stat()
        guard stat(url.path, &st) == 0 else { return nil }
        return FileFingerprint(
            inode: st.st_ino,
            size: st.st_size,
            mtimeSec: st.st_mtimespec.tv_sec,
            mtimeNsec: st.st_mtimespec.tv_nsec
        )
    }

    // MARK: - Init

    public init(suiteName: String = SharedProfileDefaults.suiteName) {
        self.suiteName = suiteName
    }

    // MARK: - Fresh resolvers (called every access — never cached)

    /// Fresh `UserDefaults` instance for the App Group suite.
    private func freshDefaults() -> UserDefaults? {
        UserDefaults(suiteName: suiteName)
    }

    /// Fresh config file URL in the App Group container.
    private func freshFileURL() -> URL? {
        guard let containerURL = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: suiteName
        ) else {
            return nil
        }
        return containerURL.appendingPathComponent(SharedProfileDefaults.configFileName)
    }

    // MARK: - Config Read/Write (includes usageStats)

    /// Reads the shared config using file-first, UserDefaults-fallback strategy.
    ///
    /// **File-first**: Direct file I/O always hits the filesystem — no per-process
    /// cache. This is essential for keyboard extension ↔ host app config sync.
    ///
    /// **UserDefaults fallback**: Legacy installations / first-launch before any
    /// file write occurred.
    public var sharedConfig: VoicePiSharedConfig {
        get {
            // Primary: stat-validated file read (cross-process fresh, skips decode when unchanged)
            if let fileURL = freshFileURL() {
                if let fp = Self.fileFingerprint(at: fileURL),
                   let cached = cacheLock.withLock({ state -> VoicePiSharedConfig? in
                       state.fingerprint == fp ? state.config : nil
                   }) {
                    return cached
                }
                if let data = try? Data(contentsOf: fileURL),
                   let config = try? JSONDecoder().decode(VoicePiSharedConfig.self, from: data) {
                    let fp = Self.fileFingerprint(at: fileURL)
                    cacheLock.withLock { state in
                        state.config = config
                        state.fingerprint = fp
                    }
                    #if DEBUG
                    logConfigRead(config, source: "file", fileExists: true, defaultsHasData: nil)
                    #endif
                    return config
                }
            }

            // Fallback: fresh UserDefaults (legacy / first-launch migration)
            if let defaults = freshDefaults(),
               let data = defaults.data(forKey: SharedProfileDefaults.configKey),
               let config = try? JSONDecoder().decode(VoicePiSharedConfig.self, from: data) {
                #if DEBUG
                let fileExists = freshFileURL().map { FileManager.default.fileExists(atPath: $0.path) } ?? false
                logConfigRead(config, source: "defaults", fileExists: fileExists, defaultsHasData: true)
                #endif
                return config
            }

            #if DEBUG
            let fileExists = freshFileURL().map { FileManager.default.fileExists(atPath: $0.path) } ?? false
            let hasDefaultsData = freshDefaults()?.data(forKey: SharedProfileDefaults.configKey) != nil
            logConfigRead(.init(), source: "defaultInit", fileExists: fileExists, defaultsHasData: hasDefaultsData)
            #endif
            return .init()
        }
        set {
            guard let data = try? JSONEncoder().encode(newValue) else { return }

            // Primary: direct file write (atomic — never leaves partial file)
            if let fileURL = freshFileURL() {
                try? data.write(to: fileURL, options: .atomic)
                let fp = Self.fileFingerprint(at: fileURL)
                cacheLock.withLock { state in
                    state.config = newValue
                    state.fingerprint = fp
                }
                #if DEBUG
                if let parentDir = fileURL.deletingLastPathComponent().path as String?,
                   FileManager.default.fileExists(atPath: parentDir),
                   FileManager.default.fileExists(atPath: fileURL.path) == false {
                    assertionFailure("[SharedProfileDefaults] File write claimed success but file absent at \(fileURL.path)")
                }
                #endif
            }

            // Mirror: UserDefaults (legacy compatibility; no deprecated blocking synchronize())
            if let defaults = freshDefaults() {
                defaults.set(data, forKey: SharedProfileDefaults.configKey)
            }
        }
    }

    // MARK: - Convenience Accessors

    public var activeProfile: PromptProfile? {
        sharedConfig.activeProfile
    }

    /// Atomically increment commit count — writes through sharedConfig.
    public func incrementCommitCount() {
        var config = sharedConfig
        config.usageStats.commitCount += 1
        sharedConfig = config
    }

    /// Atomically record a recording session and its duration — writes through sharedConfig.
    public func recordRecording(audioSeconds: Double) {
        var config = sharedConfig
        config.usageStats.recordingCount += 1
        config.usageStats.totalAudioSeconds += audioSeconds
        sharedConfig = config
    }

    // MARK: Profile Library

    public func createProfile(_ profile: PromptProfile) {
        var config = sharedConfig
        config.createProfile(profile)
        sharedConfig = config
    }

    public func updateProfile(_ profile: PromptProfile) {
        var config = sharedConfig
        config.updateProfile(profile)
        sharedConfig = config
    }

    public func deleteProfile(by id: String) {
        var config = sharedConfig
        config.deleteProfile(by: id)
        sharedConfig = config
    }

    // MARK: Keyboard Active Set

    public func assignProfileToKeyboard(id: String, at slotIndex: Int) {
        var config = sharedConfig
        config.assignProfileToKeyboard(id: id, at: slotIndex)
        sharedConfig = config
    }

    public func removeProfileFromKeyboard(at slotIndex: Int) {
        var config = sharedConfig
        config.removeProfileFromKeyboard(at: slotIndex)
        sharedConfig = config
    }

    public func markKeyboardActiveIndex(_ index: Int) {
        var config = sharedConfig
        config.markKeyboardActiveIndex(index)
        sharedConfig = config
    }

    // MARK: - Reset

    public func resetToDefaults() {
        sharedConfig = .init()
    }

    // MARK: - DEBUG Instrumentation (task #34 runtime diagnostics)

    #if DEBUG
    private func logConfigRead(
        _ config: VoicePiSharedConfig,
        source: String,
        fileExists: Bool,
        defaultsHasData: Bool?
    ) {
        let bundleID = Bundle.main.bundleIdentifier ?? "unknown"
        let asr = config.asrConfig
        let ref = config.refinementConfig
        let msg = """
        [SharedDefaults READ] bundle=\(bundleID) source=\(source) \
        fileExists=\(fileExists) defaultsHasData=\(defaultsHasData.map(String.init) ?? "n/a") \
        asr.provider=\(asr.provider.rawValue) asr.baseURL=\(String(asr.baseURL.prefix(30))) \
        asr.model=\(asr.model) asr.apiKey.isEmpty=\(asr.apiKey.isEmpty) \
        asr.volcengineAppID.isEmpty=\(asr.volcengineAppID.isEmpty) \
        refinement.enabled=\(ref.enabled) refinement.apiKey.isEmpty=\(ref.apiKey.isEmpty)
        """
        os_log(.debug, "%{public}@", msg)
    }
    #endif
}
