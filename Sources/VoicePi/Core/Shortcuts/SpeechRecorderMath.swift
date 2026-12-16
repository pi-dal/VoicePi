import Accelerate
import AppKit
import AVFoundation

enum SpeechRecorderMath {
    static let realtimeSampleRate: Double = 16_000
    static let realtimeChannelCount: AVAudioChannelCount = 1

    static let realtimePCMFormat: AVAudioFormat = AVAudioFormat(
        commonFormat: .pcmFormatInt16,
        sampleRate: realtimeSampleRate,
        channels: realtimeChannelCount,
        interleaved: true
    )!

    static func normalizedLevel(from buffer: AVAudioPCMBuffer) -> CGFloat {
        let channelCount = Int(buffer.format.channelCount)
        let frameLength = Int(buffer.frameLength)

        guard channelCount > 0, frameLength > 0 else {
            return 0
        }

        let totalSamples = Float(frameLength * channelCount)

        switch buffer.format.commonFormat {
        case .pcmFormatFloat32:
            guard let channelData = buffer.floatChannelData else {
                return 0
            }
            let stride = Int(buffer.stride)
            var totalEnergy: Float = 0
            if buffer.format.isInterleaved && stride == channelCount {
                // Single contiguous SIMD pass across all interleaved samples.
                vDSP_svesq(channelData[0], 1, &totalEnergy, vDSP_Length(frameLength * channelCount))
            } else {
                let vStride = vDSP_Stride(max(1, stride))
                for channel in 0..<channelCount {
                    var channelEnergy: Float = 0
                    vDSP_svesq(channelData[channel], vStride, &channelEnergy, vDSP_Length(frameLength))
                    totalEnergy += channelEnergy
                }
            }
            let rms = sqrt(totalEnergy / totalSamples)
            let decibels = 20.0 * log10(max(rms, 0.000_01))
            return normalizeDecibels(decibels)
        case .pcmFormatInt16:
            guard let channelData = buffer.int16ChannelData else {
                return 0
            }
            let stride = Int(buffer.stride)
            var totalSumSq: Int64 = 0
            if buffer.format.isInterleaved && stride == channelCount {
                let samples = channelData[0]
                let count = frameLength * channelCount
                var idx = 0
                while idx < count {
                    let s = Int64(samples[idx])
                    totalSumSq &+= s &* s
                    idx += 1
                }
            } else {
                for channel in 0..<channelCount {
                    let samples = channelData[channel]
                    var offset = 0
                    var idx = 0
                    while idx < frameLength {
                        let s = Int64(samples[offset])
                        totalSumSq &+= s &* s
                        offset += stride
                        idx += 1
                    }
                }
            }
            let invNorm = 1.0 / Double(Int16.max)
            let rms = Float(sqrt((Double(totalSumSq) * invNorm * invNorm) / Double(frameLength * channelCount)))
            let decibels = 20.0 * log10(max(rms, 0.000_01))
            return normalizeDecibels(decibels)
        case .pcmFormatInt32:
            guard let channelData = buffer.int32ChannelData else {
                return 0
            }
            let stride = Int(buffer.stride)
            var totalSumSq: Double = 0
            if buffer.format.isInterleaved && stride == channelCount {
                let samples = channelData[0]
                let count = frameLength * channelCount
                var idx = 0
                while idx < count {
                    let s = Double(samples[idx])
                    totalSumSq += s * s
                    idx += 1
                }
            } else {
                for channel in 0..<channelCount {
                    let samples = channelData[channel]
                    var offset = 0
                    var idx = 0
                    while idx < frameLength {
                        let s = Double(samples[offset])
                        totalSumSq += s * s
                        offset += stride
                        idx += 1
                    }
                }
            }
            let invNorm = 1.0 / Double(Int32.max)
            let rms = Float(sqrt((totalSumSq * invNorm * invNorm) / Double(frameLength * channelCount)))
            let decibels = 20.0 * log10(max(rms, 0.000_01))
            return normalizeDecibels(decibels)
        default:
            return 0
        }
    }

    static func normalizeDecibels(_ db: Float) -> CGFloat {
        let minDb: Float = -55
        let maxDb: Float = -8
        let clamped = min(max(db, minDb), maxDb)
        let linear = (clamped - minDb) / (maxDb - minDb)
        let curved = pow(linear, 1.35)
        return CGFloat(min(max(curved, 0), 1))
    }

    static func applyEnvelope(
        current: CGFloat,
        target: CGFloat,
        attack: CGFloat = 0.40,
        release: CGFloat = 0.15
    ) -> CGFloat {
        var envelope = current

        if target > envelope {
            envelope += (target - envelope) * attack
        } else {
            envelope += (target - envelope) * release
        }

        return min(max(envelope, 0), 1)
    }

    static func convertToRealtimePCMData(
        from buffer: AVAudioPCMBuffer,
        converter: AVAudioConverter?,
        outputFormat: AVAudioFormat,
        reusableOutputBuffer: AVAudioPCMBuffer? = nil
    ) -> Data? {
        var result: Data?
        withRealtimePCMBytes(
            from: buffer,
            converter: converter,
            outputFormat: outputFormat,
            reusableOutputBuffer: reusableOutputBuffer
        ) { bytes in
            result = Data(bytes)
        }
        return result
    }

    @discardableResult
    static func withRealtimePCMBytes(
        from buffer: AVAudioPCMBuffer,
        converter: AVAudioConverter?,
        outputFormat: AVAudioFormat,
        reusableOutputBuffer: AVAudioPCMBuffer? = nil,
        _ body: (UnsafeRawBufferPointer) -> Void
    ) -> Bool {
        if
            buffer.format.sampleRate == outputFormat.sampleRate,
            buffer.format.channelCount == outputFormat.channelCount,
            buffer.format.commonFormat == .pcmFormatInt16,
            let channelData = buffer.int16ChannelData
        {
            let bytesPerFrame = Int(outputFormat.streamDescription.pointee.mBytesPerFrame)
            let byteCount = Int(buffer.frameLength) * bytesPerFrame
            guard byteCount > 0 else { return false }
            body(UnsafeRawBufferPointer(start: channelData[0], count: byteCount))
            return true
        }

        guard let converter else {
            return false
        }

        let ratio = outputFormat.sampleRate / max(buffer.format.sampleRate, 1)
        let estimatedFrames = AVAudioFrameCount(max(1, Int(ceil(Double(buffer.frameLength) * ratio))))
        let outputBuffer: AVAudioPCMBuffer
        if let reusable = reusableOutputBuffer,
           reusable.format == outputFormat,
           reusable.frameCapacity >= estimatedFrames {
            reusable.frameLength = 0
            outputBuffer = reusable
        } else if let allocated = AVAudioPCMBuffer(
            pcmFormat: outputFormat,
            frameCapacity: estimatedFrames
        ) {
            outputBuffer = allocated
        } else {
            return false
        }

        var sourceConsumed = false
        var conversionError: NSError?
        let status = converter.convert(to: outputBuffer, error: &conversionError) { _, outStatus in
            if sourceConsumed {
                outStatus.pointee = .noDataNow
                return nil
            }

            sourceConsumed = true
            outStatus.pointee = .haveData
            return buffer
        }

        guard conversionError == nil else {
            return false
        }

        guard status == .haveData || status == .inputRanDry else {
            return false
        }

        guard outputBuffer.frameLength > 0, let channelData = outputBuffer.int16ChannelData else {
            return false
        }

        let bytesPerFrame = Int(outputFormat.streamDescription.pointee.mBytesPerFrame)
        let byteCount = Int(outputBuffer.frameLength) * bytesPerFrame
        guard byteCount > 0 else { return false }
        body(UnsafeRawBufferPointer(start: channelData[0], count: byteCount))
        return true
    }
}
