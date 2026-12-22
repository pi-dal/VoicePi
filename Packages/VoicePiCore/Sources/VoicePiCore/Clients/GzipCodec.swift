import Foundation
import zlib

public enum GzipCodecError: Error, Equatable, LocalizedError {
    case compressionFailed
    case decompressionFailed
    case outputLimitExceeded

    public var errorDescription: String? {
        switch self {
        case .compressionFailed:
            return "Failed to gzip-compress payload."
        case .decompressionFailed:
            return "Failed to gzip-decompress payload."
        case .outputLimitExceeded:
            return "Decompressed gzip payload exceeded the safety limit."
        }
    }
}

/// System zlib-backed gzip encoder/decoder with bounded output size for untrusted network frames.
public enum GzipCodec {
    public static let defaultMaxDecompressedBytes = 8 * 1024 * 1024

    public static func compress(_ data: Data) throws -> Data {
        var stream = z_stream()
        let initStatus = deflateInit2_(
            &stream,
            Z_DEFAULT_COMPRESSION,
            Z_DEFLATED,
            MAX_WBITS + 16,
            MAX_MEM_LEVEL,
            Z_DEFAULT_STRATEGY,
            ZLIB_VERSION,
            Int32(MemoryLayout<z_stream>.size)
        )
        guard initStatus == Z_OK else {
            throw GzipCodecError.compressionFailed
        }
        defer { deflateEnd(&stream) }

        var output = Data()
        let chunkSize = 16_384
        var buffer = [UInt8](repeating: 0, count: chunkSize)

        let result: Int32 = data.withUnsafeBytes { rawInput in
            stream.next_in = UnsafeMutablePointer(mutating: rawInput.bindMemory(to: Bytef.self).baseAddress)
            stream.avail_in = uInt(data.count)

            var status: Int32 = Z_OK
            repeat {
                status = buffer.withUnsafeMutableBufferPointer { outBuf in
                    stream.next_out = outBuf.baseAddress
                    stream.avail_out = uInt(chunkSize)
                    return deflate(&stream, Z_FINISH)
                }
                let produced = chunkSize - Int(stream.avail_out)
                if produced > 0 {
                    output.append(buffer, count: produced)
                }
            } while status == Z_OK

            return status
        }

        guard result == Z_STREAM_END else {
            throw GzipCodecError.compressionFailed
        }
        return output
    }

    public static func decompress(
        _ data: Data,
        maxOutputBytes: Int = defaultMaxDecompressedBytes
    ) throws -> Data {
        guard !data.isEmpty else {
            return Data()
        }

        var stream = z_stream()
        let initStatus = inflateInit2_(
            &stream,
            MAX_WBITS + 32,
            ZLIB_VERSION,
            Int32(MemoryLayout<z_stream>.size)
        )
        guard initStatus == Z_OK else {
            throw GzipCodecError.decompressionFailed
        }
        defer { inflateEnd(&stream) }

        var output = Data()
        let chunkSize = 16_384
        var buffer = [UInt8](repeating: 0, count: chunkSize)
        var exceededLimit = false

        let result: Int32 = data.withUnsafeBytes { rawInput in
            stream.next_in = UnsafeMutablePointer(mutating: rawInput.bindMemory(to: Bytef.self).baseAddress)
            stream.avail_in = uInt(data.count)

            var status: Int32 = Z_OK
            repeat {
                status = buffer.withUnsafeMutableBufferPointer { outBuf in
                    stream.next_out = outBuf.baseAddress
                    stream.avail_out = uInt(chunkSize)
                    return inflate(&stream, Z_NO_FLUSH)
                }
                let produced = chunkSize - Int(stream.avail_out)
                if produced > 0 {
                    if output.count + produced > maxOutputBytes {
                        exceededLimit = true
                        return Z_BUF_ERROR
                    }
                    output.append(buffer, count: produced)
                }
            } while status == Z_OK

            return status
        }

        if exceededLimit {
            throw GzipCodecError.outputLimitExceeded
        }
        guard result == Z_STREAM_END else {
            throw GzipCodecError.decompressionFailed
        }
        return output
    }
}
