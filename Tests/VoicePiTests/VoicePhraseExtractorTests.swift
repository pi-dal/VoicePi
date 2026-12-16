import Foundation
import Testing
@testable import VoicePi
import VoicePiCore

struct VoicePhraseExtractorTests {
    @Test
    func buildLexiconEntriesHonorsCustomMinFrequencyParameter() {
        let now = Date(timeIntervalSince1970: 1_710_000_000)
        let entries: [(text: String, date: Date)] = [
            ("语音输入非常流畅自然，日常工作效率提升很快", now),
            ("语音输入体验越来越好了，提升日常工作效率", now.addingTimeInterval(60)),
            ("智能工具帮助大家提升日常工作效率", now.addingTimeInterval(120))
        ]

        let min2 = VoicePhraseExtractor.buildLexiconEntries(
            fromHistoryEntries: entries,
            minFrequency: 2
        )
        let min3 = VoicePhraseExtractor.buildLexiconEntries(
            fromHistoryEntries: entries,
            minFrequency: 3
        )

        #expect(min2.contains { $0.phrase == "语音输入" && $0.frequency == 2 })
        #expect(min2.contains { $0.phrase == "工作效率" && $0.frequency == 3 })
        #expect(!min3.contains { $0.phrase == "语音输入" })
        #expect(min3.contains { $0.phrase == "工作效率" && $0.frequency == 3 })
    }

    @Test
    func asrStreamOpenAITranscriptionsEndpointAvoidsDoubleV1() {
        #expect(
            ASRStream.openAITranscriptionsEndpoint(baseURL: "https://api.openai.com")?.absoluteString
                == "https://api.openai.com/v1/audio/transcriptions"
        )
        #expect(
            ASRStream.openAITranscriptionsEndpoint(baseURL: "https://api.openai.com/v1/")?.absoluteString
                == "https://api.openai.com/v1/audio/transcriptions"
        )
        #expect(
            ASRStream.openAITranscriptionsEndpoint(baseURL: "https://api.openai.com/v1/audio/transcriptions")?.absoluteString
                == "https://api.openai.com/v1/audio/transcriptions"
        )
    }

    @Test
    func phrasePinyinConverterAndHistoryFingerprintAreDeterministic() {
        #expect(PhrasePinyinConverter.phraseToPinyinKey("语音输入") == "yu yin shu ru")
        let t = Date(timeIntervalSince1970: 1_710_000_000)
        let a = MacVoiceHistoryExtractor.entriesFingerprint([("语音输入", t)])
        let b = MacVoiceHistoryExtractor.entriesFingerprint([("语音输入", t)])
        let c = MacVoiceHistoryExtractor.entriesFingerprint([("语音输入法", t)])
        #expect(a == b)
        #expect(a != c)
    }
}
