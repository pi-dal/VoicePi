import Foundation

final class RealtimeAudioFramePump: @unchecked Sendable {
    typealias Handler = @Sendable (Data) async -> Void
    typealias OverflowHandler = @Sendable () async -> Void

    private let maximumPendingBytes: Int
    private let coalesceChunkBytes: Int
    private let handler: Handler
    private let overflowHandler: OverflowHandler
    private let lock = NSLock()

    private var pendingFrames: [Data] = []
    private var stagingBuffer = Data()
    private var headIndex = 0
    private var pendingBytes = 0
    private var drainTask: Task<Void, Never>?
    private var hasOverflowed = false
    private var isClosed = false

    init(
        maximumPendingBytes: Int,
        coalesceChunkBytes: Int = 0,
        handler: @escaping Handler,
        overflowHandler: @escaping OverflowHandler
    ) {
        self.maximumPendingBytes = maximumPendingBytes
        self.coalesceChunkBytes = max(0, coalesceChunkBytes)
        self.handler = handler
        self.overflowHandler = overflowHandler
        if self.coalesceChunkBytes > 0 {
            self.stagingBuffer.reserveCapacity(self.coalesceChunkBytes + 1024)
        }
    }

    func submit(_ frame: Data) {
        guard !frame.isEmpty else { return }
        var shouldReportOverflow = false

        lock.withLock {
            if hasOverflowed || isClosed {
                return
            }

            if pendingBytes + stagingBuffer.count + frame.count > maximumPendingBytes {
                hasOverflowed = true
                pendingFrames.removeAll(keepingCapacity: false)
                stagingBuffer.removeAll(keepingCapacity: false)
                headIndex = 0
                pendingBytes = 0
                shouldReportOverflow = true
            } else if coalesceChunkBytes > 0 {
                if stagingBuffer.isEmpty && frame.count == coalesceChunkBytes {
                    // Exact-size frame fast path: enqueue directly without copying through stagingBuffer.
                    pendingFrames.append(frame)
                    pendingBytes += frame.count
                    startDrainIfNeededLocked()
                } else {
                    stagingBuffer.append(frame)
                    while stagingBuffer.count >= coalesceChunkBytes {
                        if stagingBuffer.count == coalesceChunkBytes {
                            let chunk = stagingBuffer
                            stagingBuffer = Data()
                            stagingBuffer.reserveCapacity(coalesceChunkBytes + 1024)
                            pendingFrames.append(chunk)
                            pendingBytes += chunk.count
                            startDrainIfNeededLocked()
                            break
                        }
                        let baseStart = stagingBuffer.startIndex
                        let chunk = Data(stagingBuffer[baseStart..<(baseStart + coalesceChunkBytes)])
                        let remaining = stagingBuffer.count - coalesceChunkBytes
                        if baseStart == 0 {
                            stagingBuffer.withUnsafeMutableBytes { raw in
                                guard let base = raw.baseAddress else { return }
                                memmove(base, base.advanced(by: coalesceChunkBytes), remaining)
                            }
                            stagingBuffer.count = remaining
                        } else {
                            stagingBuffer.removeFirst(coalesceChunkBytes)
                        }
                        pendingFrames.append(chunk)
                        pendingBytes += chunk.count
                        startDrainIfNeededLocked()
                    }
                }
            } else {
                pendingFrames.append(frame)
                pendingBytes += frame.count
                startDrainIfNeededLocked()
            }
        }

        if shouldReportOverflow {
            Task {
                await overflowHandler()
            }
        }
    }

    /// Stops accepting new frames, flushes any partial coalesced chunk, and awaits completion of all queued frames.
    func finishAndDrain() async {
        let taskToAwait: Task<Void, Never>? = lock.withLock {
            isClosed = true
            if !hasOverflowed && !stagingBuffer.isEmpty {
                let tail = stagingBuffer
                stagingBuffer = Data()
                pendingFrames.append(tail)
                pendingBytes += tail.count
                startDrainIfNeededLocked()
            }
            return drainTask
        }
        await taskToAwait?.value
    }

    private func startDrainIfNeededLocked() {
        if drainTask == nil {
            drainTask = Task { [weak self] in
                await self?.drain()
            }
        }
    }

    private func drain() async {
        while let frame = dequeueFrame() {
            await handler(frame)
        }
    }

    private func dequeueFrame() -> Data? {
        lock.withLock {
            guard headIndex < pendingFrames.count else {
                pendingFrames.removeAll(keepingCapacity: true)
                headIndex = 0
                drainTask = nil
                return nil
            }

            let frame = pendingFrames[headIndex]
            headIndex += 1
            pendingBytes -= frame.count

            if headIndex == pendingFrames.count {
                pendingFrames.removeAll(keepingCapacity: true)
                headIndex = 0
            } else if headIndex >= 32 && headIndex * 2 >= pendingFrames.count {
                pendingFrames.removeFirst(headIndex)
                headIndex = 0
            }
            return frame
        }
    }
}
