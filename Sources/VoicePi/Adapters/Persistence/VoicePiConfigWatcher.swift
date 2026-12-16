import Darwin
import Foundation

enum VoicePiConfigWatcherError: LocalizedError {
    case openFailed(URL)

    var errorDescription: String? {
        switch self {
        case .openFailed(let url):
            return "Failed to open watched file at \(url.path)."
        }
    }
}

final class VoicePiConfigWatcher: @unchecked Sendable {
    private static let reopenRetryLimit = 10
    private static let reopenInitialRetryDelay: TimeInterval = 0.03
    private static let reopenMaxRetryDelay: TimeInterval = 0.5

    private let urls: [URL]
    private let debounceInterval: TimeInterval
    private let queue: DispatchQueue
    private let queueKey = DispatchSpecificKey<UInt8>()
    private let fileManager: FileManager
    private let onChange: @Sendable () -> Void

    private var sources: [Int: DispatchSourceFileSystemObject] = [:]
    private var pendingDebounceWorkItem: DispatchWorkItem?
    private var pendingReopenWorkItems: [Int: DispatchWorkItem] = [:]
    private var suppressedUntil: DispatchTime?
    private var isActive = false

    init(
        urls: [URL],
        debounceInterval: TimeInterval = 0.2,
        queue: DispatchQueue = DispatchQueue(label: "VoicePi.ConfigWatcher"),
        fileManager: FileManager = .default,
        onChange: @escaping @Sendable () -> Void
    ) {
        self.urls = urls
        self.debounceInterval = debounceInterval
        self.queue = queue
        self.fileManager = fileManager
        self.onChange = onChange
        self.queue.setSpecific(key: queueKey, value: 1)
    }

    convenience init(
        paths: VoicePiConfigPaths,
        debounceInterval: TimeInterval = 0.2,
        queue: DispatchQueue = DispatchQueue(label: "VoicePi.ConfigWatcher"),
        fileManager: FileManager = .default,
        onChange: @escaping @Sendable () -> Void
    ) {
        self.init(
            urls: [
                paths.configFileURL,
                paths.userPromptURL,
                paths.promptPresetsDirectoryURL,
                paths.dictionaryURL,
                paths.dictionarySuggestionsURL,
                paths.processorsURL,
                paths.promptWorkspaceURL
            ],
            debounceInterval: debounceInterval,
            queue: queue,
            fileManager: fileManager,
            onChange: onChange
        )
    }

    func start() throws {
        try performOnQueueSync {
            cancelPendingWorkLocked()
            isActive = true
            try rebuildSourcesLocked(createMissingEntries: true)
        }
    }

    func stop() {
        performOnQueueSync {
            isActive = false
            cancelPendingWorkLocked()
            clearSourcesLocked()
        }
    }

    func suppressEvents(for duration: TimeInterval = 0.45) {
        let clampedDuration = max(0, duration)
        queue.async { [weak self] in
            guard let self else { return }
            let target = DispatchTime.now() + clampedDuration
            if let existing = self.suppressedUntil {
                if target > existing {
                    self.suppressedUntil = target
                }
            } else {
                self.suppressedUntil = target
            }
            self.pendingDebounceWorkItem?.cancel()
            self.pendingDebounceWorkItem = nil
        }
    }

    deinit {
        stop()
    }

    private func performOnQueueSync<T>(_ work: () throws -> T) rethrows -> T {
        if DispatchQueue.getSpecific(key: queueKey) != nil {
            return try work()
        }
        return try queue.sync(execute: work)
    }

    private func cancelPendingWorkLocked() {
        pendingDebounceWorkItem?.cancel()
        pendingDebounceWorkItem = nil
        for item in pendingReopenWorkItems.values {
            item.cancel()
        }
        pendingReopenWorkItems.removeAll()
    }

    private func clearSourcesLocked() {
        for source in sources.values {
            source.cancel()
        }
        sources.removeAll()
    }

    private func rebuildSourcesLocked(createMissingEntries: Bool) throws {
        clearSourcesLocked()

        for (index, url) in urls.enumerated() {
            if createMissingEntries {
                try ensureFileExistsOnStart(at: url)
            }
            try openSourceLocked(at: index, url: url)
        }
    }

    private func openSourceLocked(at index: Int, url: URL) throws {
        let descriptor = open(url.path, O_EVTONLY)
        guard descriptor >= 0 else {
            throw VoicePiConfigWatcherError.openFailed(url)
        }

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor,
            eventMask: [.write, .extend, .rename, .delete, .attrib, .revoke],
            queue: queue
        )

        source.setEventHandler { [weak self, weak source] in
            guard let self, let source else { return }
            self.handleFileSystemEventLocked(index: index, flags: source.data)
        }

        source.setCancelHandler {
            close(descriptor)
        }

        source.resume()
        sources[index] = source
    }

    private func handleFileSystemEventLocked(
        index: Int,
        flags: DispatchSource.FileSystemEvent
    ) {
        guard isActive else { return }

        // Only re-open the single affected file descriptor when the underlying vnode is replaced/unlinked.
        // Never create or overwrite a missing file with empty data during an atomic replacement window.
        if flags.contains(.delete) || flags.contains(.rename) || flags.contains(.revoke) {
            reopenSingleSourceLocked(at: index, remainingRetries: Self.reopenRetryLimit, delay: Self.reopenInitialRetryDelay)
        }

        if let suppressedUntil, DispatchTime.now() < suppressedUntil {
            return
        }

        scheduleDebouncedCallbackLocked()
    }

    private func reopenSingleSourceLocked(at index: Int, remainingRetries: Int, delay: TimeInterval) {
        guard isActive, index < urls.count else { return }

        pendingReopenWorkItems.removeValue(forKey: index)?.cancel()
        if let existing = sources.removeValue(forKey: index) {
            existing.cancel()
        }

        let url = urls[index]
        if (try? openSourceLocked(at: index, url: url)) != nil {
            return
        }

        guard remainingRetries > 0 else { return }
        let nextDelay = min(Self.reopenMaxRetryDelay, delay * 2)
        let retryItem = DispatchWorkItem { [weak self] in
            self?.reopenSingleSourceLocked(at: index, remainingRetries: remainingRetries - 1, delay: nextDelay)
        }
        pendingReopenWorkItems[index] = retryItem
        queue.asyncAfter(deadline: .now() + delay, execute: retryItem)
    }

    private func scheduleDebouncedCallbackLocked() {
        pendingDebounceWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self, onChange] in
            guard let self, self.isActive else { return }
            if let suppressedUntil = self.suppressedUntil, DispatchTime.now() < suppressedUntil {
                return
            }
            onChange()
        }
        pendingDebounceWorkItem = item
        queue.asyncAfter(deadline: .now() + debounceInterval, execute: item)
    }

    private func ensureFileExistsOnStart(at url: URL) throws {
        if url.hasDirectoryPath {
            try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
            return
        }

        let directory = url.deletingLastPathComponent()
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        if !fileManager.fileExists(atPath: url.path) {
            try Data().write(to: url, options: .atomic)
        }
    }
}
