import Foundation

protocol DictionarySuggestionExtracting {
    func extractSuggestion(
        injectedText: String,
        editedText: String,
        sourceApplication: String?,
        capturedAt: Date
    ) -> DictionarySuggestion?
}

struct DictionarySuggestionExtractor: DictionarySuggestionExtracting {
    let minimumReplacementLength: Int
    let maximumReplacementLength: Int

    init(
        minimumReplacementLength: Int = 2,
        maximumReplacementLength: Int = 48
    ) {
        self.minimumReplacementLength = minimumReplacementLength
        self.maximumReplacementLength = maximumReplacementLength
    }

    // Pure non-resilient stdlib result (zero Foundation UUID/Date metadata/VWT overhead inside String.withUTF8).
    struct ASCIIFragmentsResult {
        let status: Int8 // -1 = fallbackUnicode, 0 = no suggestion, 1 = matched fragments
        let original: String
        let corrected: String

        static let fallbackUnicode = ASCIIFragmentsResult(status: -1, original: "", corrected: "")
        static let none = ASCIIFragmentsResult(status: 0, original: "", corrected: "")
    }

    func extractSuggestion(
        injectedText: String,
        editedText: String,
        sourceApplication: String?,
        capturedAt: Date
    ) -> DictionarySuggestion? {
        if !DictionaryNormalization.usesLocaleSensitiveASCIIFolding {
            var mutableInjected = injectedText
            var mutableEdited = editedText
            let outcome: ASCIIFragmentsResult = mutableInjected.withUTF8 { rawInjected in
                guard rawInjected.count <= 4096 else {
                    return .fallbackUnicode
                }
                return mutableEdited.withUTF8 { rawEdited in
                    guard rawEdited.count <= 4096 else {
                        return .fallbackUnicode
                    }
                    return extractSuggestionASCIIFragmentsChecked(
                        rawInjected: rawInjected,
                        rawEdited: rawEdited
                    )
                }
            }
            if outcome.status == 0 {
                return nil
            }
            if outcome.status == 1 {
                return DictionarySuggestion(
                    validatedOriginalFragment: outcome.original,
                    validatedCorrectedFragment: outcome.corrected,
                    sourceApplication: sourceApplication,
                    capturedAt: capturedAt
                )
            }
        }

        let injected = DictionaryNormalization.trimmed(injectedText)
        let edited = DictionaryNormalization.trimmed(editedText)
        guard !injected.isEmpty, !edited.isEmpty, injected != edited else {
            return nil
        }

        if let primaryCandidate = singleReplacementUnicode(in: injected, edited: edited),
           let suggestion = makeSuggestionUnicode(
               from: primaryCandidate,
               sourceApplication: sourceApplication,
               capturedAt: capturedAt
           ) {
            return suggestion
        }

        guard let fallbackCandidate = bestReplacementCandidateUnicode(
            in: injected,
            edited: edited
        ) else {
            return nil
        }

        return makeSuggestionUnicode(
            from: fallbackCandidate,
            sourceApplication: sourceApplication,
            capturedAt: capturedAt
        )
    }

    @inline(__always)
    func candidateScore(
        originalLength: Int,
        candidateLength: Int,
        commonLength: Int,
        hasContainment: Bool,
        candidateTokenCount: Int
    ) -> Int {
        let containmentBonus = hasContainment ? 1_000 : 0
        let tokenPenalty = candidateTokenCount * 10
        let lengthPenalty = abs(candidateLength - originalLength)
        return containmentBonus + (commonLength * 100) - tokenPenalty - lengthPenalty
    }
}
