import Foundation

enum RealtimePCMChunker {
    static func appendAndChunk(
        pending: inout Data,
        incoming: Data,
        chunkSize: Int,
        flushTail: Bool
    ) -> [Data] {
        guard chunkSize > 0 else { return [] }

        // Zero-copy fast path when pending is empty.
        if pending.isEmpty {
            let incomingCount = incoming.count
            if incomingCount == 0 {
                return []
            }
            if incomingCount == chunkSize || (flushTail && incomingCount < chunkSize) {
                return [incoming]
            }
            if incomingCount < chunkSize {
                pending = incoming
                return []
            }

            let fullChunkCount = incomingCount / chunkSize
            var chunks: [Data] = []
            chunks.reserveCapacity(fullChunkCount + (flushTail ? 1 : 0))
            let baseStart = incoming.startIndex
            var offset = 0
            for _ in 0..<fullChunkCount {
                let sliceStart = baseStart + offset
                chunks.append(Data(incoming[sliceStart..<(sliceStart + chunkSize)]))
                offset += chunkSize
            }
            if offset < incomingCount {
                let tailSlice = incoming[(baseStart + offset)...]
                if flushTail {
                    chunks.append(Data(tailSlice))
                } else {
                    pending.append(tailSlice)
                }
            }
            return chunks
        }

        if !incoming.isEmpty {
            pending.append(incoming)
        }

        let total = pending.count
        let fullChunkCount = total / chunkSize
        var chunks: [Data] = []
        chunks.reserveCapacity(fullChunkCount + (flushTail ? 1 : 0))

        var offset = 0
        let baseStart = pending.startIndex
        if fullChunkCount > 0 {
            for _ in 0..<fullChunkCount {
                let sliceStart = baseStart + offset
                chunks.append(Data(pending[sliceStart..<(sliceStart + chunkSize)]))
                offset += chunkSize
            }
            let remaining = total - offset
            if remaining == 0 {
                pending.removeAll(keepingCapacity: true)
            } else if baseStart == 0 {
                // Shift the small <chunkSize remainder to offset 0 in-place so buffer capacity is reused indefinitely.
                pending.withUnsafeMutableBytes { raw in
                    guard let base = raw.baseAddress else { return }
                    memmove(base, base.advanced(by: offset), remaining)
                }
                pending.count = remaining
            } else {
                pending.removeFirst(offset)
            }
        }

        if flushTail, !pending.isEmpty {
            if pending.startIndex == 0 {
                let tail = pending
                pending = Data()
                chunks.append(tail)
            } else {
                chunks.append(Data(pending))
                pending.removeAll(keepingCapacity: true)
            }
        }

        return chunks
    }
}
