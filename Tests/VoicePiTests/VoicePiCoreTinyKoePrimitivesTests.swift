import Foundation
import Testing
import VoicePiCore

struct VoicePiCoreTinyKoePrimitivesTests {
    // MARK: - CJKSpacing

    @Test
    func cjkSpacingInsertsSingleSpaceBetweenTouchingCJKAndWesternTokens() {
        #expect(CJKSpacing.apply("在GitHub上发布第3版") == "在 GitHub 上发布第 3 版")
        #expect(CJKSpacing.apply("使用Swift6开发macOS应用") == "使用 Swift6 开发 macOS 应用")
        #expect(CJKSpacing.apply("日本語テスト123完了") == "日本語テスト 123 完了")
    }

    @Test
    func cjkSpacingIsIdempotentAndDoesNotPadPunctuationOrCode() {
        let alreadySpaced = "在 GitHub 上发布第 3 版"
        #expect(CJKSpacing.apply(alreadySpaced) == alreadySpaced)
        #expect(CJKSpacing.apply(CJKSpacing.apply("在GitHub上")) == "在 GitHub 上")

        #expect(CJKSpacing.apply("你好，GitHub！") == "你好，GitHub！")
        #expect(CJKSpacing.apply("“Hi”你好") == "“Hi”你好")
        #expect(CJKSpacing.apply("（macOS）版") == "（macOS）版")
        #expect(CJKSpacing.apply("用`git`命令") == "用`git`命令")
    }

    @Test
    func cjkSpacingHandlesTechnicalSuffixesCombiningMarksHangulAndFullWidth() {
        #expect(CJKSpacing.apply("C++语言和C#开发") == "C++ 语言和 C# 开发")
        #expect(CJKSpacing.apply("完成度100%的结果") == "完成度 100% 的结果")
        #expect(CJKSpacing.apply("#话题#很好") == "#话题#很好")
        #expect(CJKSpacing.apply("Cafe\u{0301}很好") == "Cafe\u{0301} 很好")
        #expect(CJKSpacing.apply("한국어Swift") == "한국어Swift")
        #expect(CJKSpacing.apply("中文ＡＢＣ１２３中文") == "中文ＡＢＣ１２３中文")
    }

    // MARK: - ASRContextBudget & Token Estimator

    @Test
    func hotwordBudgetDeduplicatesTrimsAndCapsToTokenBudget() {
        let terms = [
            "  VoicePi  ",
            "voicepi",
            "",
            "Kubernetes",
            "长词条测试一二三四五六七八九十",
            "OverflowTerm"
        ]
        // VoicePi (2) + Kubernetes (3) + 15 CJK chars (15) = 20 tokens; OverflowTerm (3) exceeds 20.
        #expect(ASRTokenEstimator.estimateTokens("VoicePi") == 2)
        #expect(ASRTokenEstimator.estimateTokens("Kubernetes") == 3)
        #expect(ASRTokenEstimator.estimateTokens("长词条测试一二三四五六七八九十") == 15)
        let fitted = ASRTokenEstimator.fitHotwords(terms, budget: 20)

        #expect(fitted.kept == ["VoicePi", "Kubernetes", "长词条测试一二三四五六七八九十"])
        #expect(fitted.dropped == 1)
    }

    @Test
    func windowContextTrimRespectsTokenBudget() {
        let items = [
            "cursor before text",
            String(repeating: "中", count: 60),
            "App — Window"
        ]
        let trimmed = ASRTokenEstimator.trimContextItems(items, budget: 40)

        #expect(trimmed.count == 2)
        #expect(trimmed[0] == "cursor before text")
        #expect(trimmed[1].count < 60)
        #expect(!trimmed[1].isEmpty)
    }

    @Test
    func openAIAndVolcengineContextFormattingHandlesHotwordsAndDialogOrder() throws {
        let context = ASRCaptureContext(
            hotwords: ["VoicePi", "Bad<Word>\nLine"],
            texts: ["text before cursor", "App — Editor"]
        )

        let openAISupplement = ASRTokenEstimator.openAIPromptSupplement(from: context)
        let editorRange = try #require(openAISupplement.range(of: "App — Editor"))
        let beforeRange = try #require(openAISupplement.range(of: "text before cursor"))
        #expect(editorRange.lowerBound < beforeRange.lowerBound)
        #expect(openAISupplement.contains("VoicePi"))
        #expect(!openAISupplement.contains("<"))
        #expect(!openAISupplement.contains(">"))

        let corpusJSON = try #require(ASRTokenEstimator.volcengineCorpusContextJSON(from: context))
        let parsed = try #require(
            try JSONSerialization.jsonObject(with: Data(corpusJSON.utf8)) as? [String: Any]
        )
        let hotwords = try #require(parsed["hotwords"] as? [[String: String]])
        #expect(hotwords.map { $0["word"] } == ["VoicePi", "Bad<Word>\nLine"])
        #expect(parsed["context_type"] as? String == "dialog_ctx")
        let contextData = try #require(parsed["context_data"] as? [[String: String]])
        #expect(contextData.map { $0["text"] } == ["text before cursor", "App — Editor"])
    }

    // MARK: - GzipCodec

    @Test
    func gzipCodecRoundTripsPayloadAndRejectsCorruptOrOversizedData() throws {
        let original = Data("{\"result\":{\"text\":\"VoicePi 实时语音识别测试\"}}".utf8)
        let compressed = try GzipCodec.compress(original)
        #expect(compressed.count >= 2)
        #expect(compressed[0] == 0x1F)
        #expect(compressed[1] == 0x8B)

        let restored = try GzipCodec.decompress(compressed)
        #expect(restored == original)

        #expect(throws: GzipCodecError.decompressionFailed) {
            _ = try GzipCodec.decompress(Data([0x00, 0x01, 0x02, 0x03]))
        }

        let large = Data(repeating: 0x41, count: 4096)
        let largeCompressed = try GzipCodec.compress(large)
        #expect(throws: GzipCodecError.outputLimitExceeded) {
            _ = try GzipCodec.decompress(largeCompressed, maxOutputBytes: 512)
        }
    }
}
