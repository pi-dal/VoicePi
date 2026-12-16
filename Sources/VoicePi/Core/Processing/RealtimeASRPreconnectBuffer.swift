import Foundation

struct RealtimeASRPreconnectBuffer {
    private let byteLimit: Int
    private var frames: [Data] = []
    private var headIndex = 0
    private var byteCount = 0

    private(set) var hasCapturedAudio = false

    init(byteLimit: Int) {
        self.byteLimit = max(byteLimit, 0)
    }

    var isEmpty: Bool {
        headIndex >= frames.count
    }

    mutating func append(_ frame: Data) {
        guard !frame.isEmpty else { return }

        hasCapturedAudio = true
        frames.append(frame)
        byteCount += frame.count

        guard byteLimit > 0 else {
            frames.removeAll(keepingCapacity: true)
            headIndex = 0
            byteCount = 0
            return
        }

        while byteCount > byteLimit, headIndex < frames.count {
            byteCount -= frames[headIndex].count
            headIndex += 1
        }

        compactIfNeeded()
    }

    mutating func popFirst() -> Data? {
        guard headIndex < frames.count else { return nil }
        let frame = frames[headIndex]
        headIndex += 1
        byteCount -= frame.count
        compactIfNeeded()
        return frame
    }

    mutating func reset() {
        frames.removeAll(keepingCapacity: true)
        headIndex = 0
        byteCount = 0
        hasCapturedAudio = false
    }

    private mutating func compactIfNeeded() {
        if headIndex >= frames.count {
            frames.removeAll(keepingCapacity: true)
            headIndex = 0
        } else if headIndex >= 32 && headIndex * 2 >= frames.count {
            frames.removeFirst(headIndex)
            headIndex = 0
        }
    }
}
