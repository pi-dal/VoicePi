import Foundation

public enum RealtimePCMChunker {
    public static func appendAndChunk(
        pending: inout Data,
        incoming: Data,
        chunkSize: Int,
        flushTail: Bool
    ) -> [Data] {
        guard chunkSize > 0 else { return [] }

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
                let sliceEnd = sliceStart + chunkSize
                chunks.append(Data(pending[sliceStart..<sliceEnd]))
                offset += chunkSize
            }
            if offset == total {
                pending.removeAll(keepingCapacity: true)
            } else {
                pending.removeFirst(offset)
            }
        }

        if flushTail, !pending.isEmpty {
            chunks.append(Data(pending))
            pending.removeAll(keepingCapacity: true)
        }

        return chunks
    }
}
