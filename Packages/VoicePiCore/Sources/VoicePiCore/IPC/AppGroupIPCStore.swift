import Foundation

// MARK: - IPC Store Error

public enum AppGroupIPCStoreError: Error, LocalizedError, Equatable, Sendable {
    case containerUnavailable(suiteName: String)

    public var errorDescription: String? {
        switch self {
        case .containerUnavailable(let suiteName):
            return "App Group container '\(suiteName)' is unavailable."
        }
    }
}

// MARK: - App Group IPC Store

/// Cross-process atomic file store for VoicePi IPC payloads inside the shared App Group container.
///
/// Uses lock-free `.atomic` JSON files instead of `UserDefaults` or `NSFileCoordinator` to avoid
/// cross-process cache staleness and suspended-process deadlocks:
/// - Commands are queued as atomic per-command files under `voicepi_ipc_commands/`
///   (`<epoch_ms>-<uuid>.json`) capped to the newest 32 files, drained chronologically.
/// - Session snapshots are atomically written to `voicepi_ipc_session.json`.
public final class AppGroupIPCStore: Sendable {
    public static let suiteName = "group.com.pidal.voicepi.shared"
    public static let commandFileName = "voicepi_ipc_command.json"
    public static let commandDirectoryName = "voicepi_ipc_commands"
    public static let sessionFileName = "voicepi_ipc_session.json"
    public static let maxQueuedCommands = 32
    public static let defaultCommandMaxAge: TimeInterval = 10.0
    public static let maxForwardClockSkew: TimeInterval = 5.0

    public let suiteName: String
    public let directoryURL: URL?
    private let containerURLProvider: @Sendable (String) -> URL?

    public init(
        suiteName: String = AppGroupIPCStore.suiteName,
        directoryURL: URL? = nil,
        containerURLProvider: @escaping @Sendable (String) -> URL? = { suite in
            FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: suite)
        }
    ) {
        self.suiteName = suiteName
        self.directoryURL = directoryURL
        self.containerURLProvider = containerURLProvider
    }

    // MARK: - URL Resolution

    /// Resolves the backing directory fresh on every access when using an App Group container.
    public func resolveDirectoryURL() -> URL? {
        if let directoryURL {
            return directoryURL
        }
        return containerURLProvider(suiteName)
    }

    /// Legacy single-slot command file URL (`voicepi_ipc_command.json`), still drained for migration.
    public func commandFileURL() -> URL? {
        resolveDirectoryURL()?.appendingPathComponent(Self.commandFileName, isDirectory: false)
    }

    /// Lock-free per-command queue directory (`voicepi_ipc_commands/`).
    public func commandsDirectoryURL() -> URL? {
        resolveDirectoryURL()?.appendingPathComponent(Self.commandDirectoryName, isDirectory: true)
    }

    public func sessionFileURL() -> URL? {
        resolveDirectoryURL()?.appendingPathComponent(Self.sessionFileName, isDirectory: false)
    }

    // MARK: - Command Queue (Lock-Free Multi-Command)

    /// Enqueues a command as an atomic per-command file inside `voicepi_ipc_commands/`
    /// and prunes files beyond the newest `maxQueuedCommands` (32) entries.
    public func enqueueCommand(_ command: VoicePiIPCCommand) throws {
        guard let dirURL = commandsDirectoryURL() else {
            throw AppGroupIPCStoreError.containerUnavailable(suiteName: suiteName)
        }
        let fileURL = dirURL.appendingPathComponent(Self.commandFilename(for: command), isDirectory: false)
        try writeAtomically(command, to: fileURL)
        pruneCommandQueue(in: dirURL)
    }

    /// Enqueues `command` into the lock-free multi-command queue (backward-compatible entrypoint).
    public func writeCommand(_ command: VoicePiIPCCommand) throws {
        try enqueueCommand(command)
    }

    /// Reads and deletes all pending commands from `voicepi_ipc_commands/` (plus any legacy
    /// `voicepi_ipc_command.json`), returning them sorted chronologically (`createdAt`, filename).
    ///
    /// When `maxAge` is non-nil, discards commands older than `maxAge` seconds (`now - createdAt > maxAge`)
    /// or further in the future than `maxForwardClockSkew` (5s).
    public func drainPendingCommands(
        maxAge: TimeInterval? = AppGroupIPCStore.defaultCommandMaxAge,
        now: TimeInterval = Date().timeIntervalSince1970
    ) -> [VoicePiIPCCommand] {
        let loaded = collectPendingCommandRecords(removeAfterRead: true)
        return filterAndOrderCommands(loaded, maxAge: maxAge, now: now)
    }

    /// Non-destructively returns the newest pending `VoicePiIPCCommand` across the queue directory
    /// and legacy single-slot file, or `nil` if none exist.
    public func readCommand() -> VoicePiIPCCommand? {
        let loaded = collectPendingCommandRecords(removeAfterRead: false)
        return filterAndOrderCommands(loaded, maxAge: nil, now: 0).last
    }

    /// Deletes all queued command files under `voicepi_ipc_commands/` as well as any legacy
    /// `voicepi_ipc_command.json`.
    public func clearCommand() {
        let fileManager = FileManager.default
        if let legacyURL = commandFileURL() {
            try? fileManager.removeItem(at: legacyURL)
        }
        if let dirURL = commandsDirectoryURL(),
           let files = try? fileManager.contentsOfDirectory(at: dirURL, includingPropertiesForKeys: nil) {
            for file in files {
                try? fileManager.removeItem(at: file)
            }
        }
    }

    // MARK: - Session Snapshot Read / Write

    /// Atomically writes `voicepi_ipc_session.json`.
    public func writeSession(_ snapshot: VoicePiSessionSnapshot) throws {
        guard let fileURL = sessionFileURL() else {
            throw AppGroupIPCStoreError.containerUnavailable(suiteName: suiteName)
        }
        try writeAtomically(snapshot, to: fileURL)
    }

    /// Reads the latest `VoicePiSessionSnapshot`, returning `nil` if absent or unreadable.
    public func readSession() -> VoicePiSessionSnapshot? {
        guard let fileURL = sessionFileURL() else { return nil }
        return readJSON(VoicePiSessionSnapshot.self, from: fileURL)
    }

    /// Reads the latest `VoicePiSessionSnapshot`, falling back to `.inactive`.
    public func readSessionOrInactive() -> VoicePiSessionSnapshot {
        readSession() ?? .inactive
    }

    /// Deletes `voicepi_ipc_session.json` if present.
    public func clearSession() {
        guard let fileURL = sessionFileURL() else { return }
        try? FileManager.default.removeItem(at: fileURL)
    }

    // MARK: - Internal Queue Helpers

    private struct LoadedCommandRecord {
        let command: VoicePiIPCCommand
        let filename: String
    }

    private static func commandFilename(for command: VoicePiIPCCommand) -> String {
        let epochMs: Int64
        if command.createdAt.isFinite && command.createdAt > 0 {
            epochMs = Int64((command.createdAt * 1_000.0).rounded())
        } else {
            epochMs = 0
        }
        return String(format: "%016lld-%@.json", epochMs, command.id.uuidString)
    }

    private func queuedCommandFiles(in dirURL: URL) -> [URL] {
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: dirURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        return entries
            .filter { $0.pathExtension.lowercased() == "json" && !$0.lastPathComponent.hasPrefix(".") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private func pruneCommandQueue(in dirURL: URL) {
        let files = queuedCommandFiles(in: dirURL)
        guard files.count > Self.maxQueuedCommands else { return }
        let overflowCount = files.count - Self.maxQueuedCommands
        for staleURL in files.prefix(overflowCount) {
            try? FileManager.default.removeItem(at: staleURL)
        }
    }

    private func collectPendingCommandRecords(removeAfterRead: Bool) -> [LoadedCommandRecord] {
        let fileManager = FileManager.default
        var records: [LoadedCommandRecord] = []

        if let dirURL = commandsDirectoryURL() {
            for fileURL in queuedCommandFiles(in: dirURL) {
                let decoded = readJSON(VoicePiIPCCommand.self, from: fileURL)
                if removeAfterRead {
                    try? fileManager.removeItem(at: fileURL)
                }
                if let command = decoded {
                    records.append(LoadedCommandRecord(command: command, filename: fileURL.lastPathComponent))
                }
            }
        }

        if let legacyURL = commandFileURL(), fileManager.fileExists(atPath: legacyURL.path) {
            let decoded = readJSON(VoicePiIPCCommand.self, from: legacyURL)
            if removeAfterRead {
                try? fileManager.removeItem(at: legacyURL)
            }
            if let command = decoded {
                records.append(LoadedCommandRecord(command: command, filename: legacyURL.lastPathComponent))
            }
        }

        return records
    }

    private func filterAndOrderCommands(
        _ records: [LoadedCommandRecord],
        maxAge: TimeInterval?,
        now: TimeInterval
    ) -> [VoicePiIPCCommand] {
        let sorted = records.sorted { lhs, rhs in
            if lhs.command.createdAt != rhs.command.createdAt {
                return lhs.command.createdAt < rhs.command.createdAt
            }
            return lhs.filename < rhs.filename
        }

        var seenIDs: Set<UUID> = []
        var result: [VoicePiIPCCommand] = []
        result.reserveCapacity(sorted.count)

        for record in sorted {
            let command = record.command
            guard seenIDs.insert(command.id).inserted else { continue }
            if let maxAge {
                let age = now - command.createdAt
                guard age.isFinite, age <= maxAge, age >= -Self.maxForwardClockSkew else {
                    continue
                }
            }
            result.append(command)
        }

        return result
    }

    // MARK: - Internal Atomic I/O

    private func writeAtomically<T: Encodable>(_ value: T, to fileURL: URL) throws {
        let directory = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        let data = try encoder.encode(value)
        try data.write(to: fileURL, options: .atomic)
    }

    private func readJSON<T: Decodable>(_ type: T.Type, from fileURL: URL) -> T? {
        guard FileManager.default.fileExists(atPath: fileURL.path),
              let data = try? Data(contentsOf: fileURL) else {
            return nil
        }
        let decoder = JSONDecoder()
        return try? decoder.decode(type, from: data)
    }
}
