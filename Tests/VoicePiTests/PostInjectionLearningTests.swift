import Foundation
import Testing
@testable import VoicePi

struct PostInjectionLearningTests {
    @Test
    func startsTrackingOnlyAfterExplicitSessionStart() async {
        let coordinator = PostInjectionLearningCoordinator()
        let baseTime = Date(timeIntervalSince1970: 1_700_003_000)

        let beforeStart = await coordinator.processSnapshot(
            snapshot(target: "target-1", text: "Use PostgreSQL"),
            now: baseTime
        )
        #expect(beforeStart == nil)

        await coordinator.startTracking(
            .init(
                insertedText: "Use postgre",
                targetIdentifier: "target-1",
                sourceApplication: "com.example.editor",
                startedAt: baseTime
            )
        )

        #expect(await coordinator.isTracking)
    }

    @Test
    func ignoresEditsAfterWatchWindowExpires() async {
        let coordinator = PostInjectionLearningCoordinator(
            configuration: .init(watchWindow: 15, stabilizationInterval: 1.2)
        )
        let baseTime = Date(timeIntervalSince1970: 1_700_003_010)

        await coordinator.startTracking(
            .init(
                insertedText: "Use postgre",
                targetIdentifier: "target-2",
                sourceApplication: "com.example.editor",
                startedAt: baseTime
            )
        )

        let suggestion = await coordinator.processSnapshot(
            snapshot(target: "target-2", text: "Use PostgreSQL"),
            now: baseTime.addingTimeInterval(15.5)
        )

        #expect(suggestion == nil)
        #expect(await coordinator.isTracking == false)
    }

    @Test
    func capturesMultipleStableSuggestionsWithinOneSession() async throws {
        let coordinator = PostInjectionLearningCoordinator()
        let baseTime = Date(timeIntervalSince1970: 1_700_003_020)

        await coordinator.startTracking(
            .init(
                insertedText: "Use postgre with cloud flare in production",
                targetIdentifier: "target-3",
                sourceApplication: "com.example.editor",
                startedAt: baseTime
            )
        )

        #expect(
            await coordinator.processSnapshot(
                snapshot(target: "target-3", text: "Use PostgreSQL with cloud flare in production"),
                now: baseTime.addingTimeInterval(0.2)
            ) == nil
        )

        let firstSuggestion = try #require(
            await coordinator.processSnapshot(
                snapshot(target: "target-3", text: "Use PostgreSQL with cloud flare in production"),
                now: baseTime.addingTimeInterval(1.5)
            )
        )

        #expect(firstSuggestion.proposedCanonical == "PostgreSQL")
        #expect(await coordinator.isTracking == true)
        #expect(
            await coordinator.processSnapshot(
                snapshot(target: "target-3", text: "Use PostgreSQL with Cloudflare in production"),
                now: baseTime.addingTimeInterval(1.8)
            ) == nil
        )

        let secondSuggestion = try #require(
            await coordinator.processSnapshot(
                snapshot(target: "target-3", text: "Use PostgreSQL with Cloudflare in production"),
                now: baseTime.addingTimeInterval(3.1)
            )
        )
        #expect(secondSuggestion.proposedCanonical == "Cloudflare")
        #expect(secondSuggestion.proposedAliases == ["cloud flare"])
    }

    @Test
    func waitsForStableTextBeforeEmittingSuggestion() async {
        let coordinator = PostInjectionLearningCoordinator(
            configuration: .init(watchWindow: 15, stabilizationInterval: 1.2)
        )
        let baseTime = Date(timeIntervalSince1970: 1_700_003_030)

        await coordinator.startTracking(
            .init(
                insertedText: "postgre",
                targetIdentifier: "target-4",
                sourceApplication: "com.example.editor",
                startedAt: baseTime
            )
        )

        #expect(
            await coordinator.processSnapshot(
                snapshot(target: "target-4", text: "PostgreSQL"),
                now: baseTime.addingTimeInterval(0.3)
            ) == nil
        )
        #expect(
            await coordinator.processSnapshot(
                snapshot(target: "target-4", text: "PostgreSQL"),
                now: baseTime.addingTimeInterval(1.0)
            ) == nil
        )
        #expect(
            await coordinator.processSnapshot(
                snapshot(target: "target-4", text: "PostgreSQL"),
                now: baseTime.addingTimeInterval(1.6)
            ) != nil
        )
    }

    @Test
    func adoptsFullFieldTextAsBaselineWhenExistingPrefixSurroundsInsertedText() async {
        let coordinator = PostInjectionLearningCoordinator(
            configuration: .init(watchWindow: 15, stabilizationInterval: 1.2)
        )
        let baseTime = Date(timeIntervalSince1970: 1_700_003_035)

        await coordinator.startTracking(
            .init(
                insertedText: "你好",
                targetIdentifier: "target-prefix",
                sourceApplication: "com.example.editor",
                startedAt: baseTime
            )
        )

        #expect(
            await coordinator.processSnapshot(
                snapshot(target: "target-prefix", text: "M你好"),
                now: baseTime.addingTimeInterval(0.3)
            ) == nil
        )
        #expect(
            await coordinator.processSnapshot(
                snapshot(target: "target-prefix", text: "M你好"),
                now: baseTime.addingTimeInterval(1.7)
            ) == nil
        )
        #expect(await coordinator.isTracking)
    }

    @Test
    func stillLearnsReplacementAfterAdoptingPrefixedBaseline() async throws {
        let coordinator = PostInjectionLearningCoordinator(
            configuration: .init(watchWindow: 15, stabilizationInterval: 1.2)
        )
        let baseTime = Date(timeIntervalSince1970: 1_700_003_036)

        await coordinator.startTracking(
            .init(
                insertedText: "postgre",
                targetIdentifier: "target-prefixed-learning",
                sourceApplication: "com.example.editor",
                startedAt: baseTime
            )
        )

        #expect(
            await coordinator.processSnapshot(
                snapshot(target: "target-prefixed-learning", text: "Mpostgre"),
                now: baseTime.addingTimeInterval(0.2)
            ) == nil
        )

        #expect(
            await coordinator.processSnapshot(
                snapshot(target: "target-prefixed-learning", text: "MPostgreSQL"),
                now: baseTime.addingTimeInterval(0.6)
            ) == nil
        )

        let suggestion = try #require(
            await coordinator.processSnapshot(
                snapshot(target: "target-prefixed-learning", text: "MPostgreSQL"),
                now: baseTime.addingTimeInterval(2.0)
            )
        )

        #expect(suggestion.proposedCanonical == "PostgreSQL")
        #expect(suggestion.proposedAliases == ["postgre"])
    }

    @Test
    func ignoresTargetChangesAndUnreadableSnapshots() async {
        let coordinator = PostInjectionLearningCoordinator()
        let baseTime = Date(timeIntervalSince1970: 1_700_003_040)

        await coordinator.startTracking(
            .init(
                insertedText: "Use postgre",
                targetIdentifier: "target-5",
                sourceApplication: "com.example.editor",
                startedAt: baseTime
            )
        )

        #expect(
            await coordinator.processSnapshot(
                snapshot(target: "target-other", text: "Use PostgreSQL"),
                now: baseTime.addingTimeInterval(0.4)
            ) == nil
        )
        #expect(
            await coordinator.processSnapshot(
                .init(inspection: .editable, targetIdentifier: "target-5", textValue: nil),
                now: baseTime.addingTimeInterval(0.8)
            ) == nil
        )
        #expect(
            await coordinator.processSnapshot(
                .init(inspection: .unavailable, targetIdentifier: "target-5", textValue: "Use PostgreSQL"),
                now: baseTime.addingTimeInterval(1.2)
            ) == nil
        )
    }

    @Test
    func stopsTrackingWhenUserClearsInjectedTextCompletely() async {
        let coordinator = PostInjectionLearningCoordinator()
        let baseTime = Date(timeIntervalSince1970: 1_700_003_050)

        await coordinator.startTracking(
            .init(
                insertedText: "Use postgre",
                targetIdentifier: "target-6",
                sourceApplication: "com.example.editor",
                startedAt: baseTime
            )
        )

        #expect(
            await coordinator.processSnapshot(
                .init(inspection: .editable, targetIdentifier: "target-6", textValue: ""),
                now: baseTime.addingTimeInterval(0.4)
            ) == nil
        )
        #expect(await coordinator.isTracking == false)

        #expect(
            await coordinator.processSnapshot(
                snapshot(target: "target-6", text: "Default candidate item"),
                now: baseTime.addingTimeInterval(1.8)
            ) == nil
        )
    }

    @Test
    func cancelTrackingOnlyClearsMatchingSession() async {
        let coordinator = PostInjectionLearningCoordinator()
        let baseTime = Date(timeIntervalSince1970: 1_700_003_060)
        let staleSession = PostInjectionLearningSession(
            id: UUID(),
            insertedText: "postgre",
            targetIdentifier: "target-stale",
            sourceApplication: "com.example.editor",
            startedAt: baseTime
        )
        let currentSession = PostInjectionLearningSession(
            id: UUID(),
            insertedText: "cloud flare",
            targetIdentifier: "target-current",
            sourceApplication: "com.example.editor",
            startedAt: baseTime
        )

        await coordinator.startTracking(staleSession)
        await coordinator.startTracking(currentSession)
        await coordinator.cancelTracking(sessionID: staleSession.id)

        #expect(await coordinator.isTracking)

        await coordinator.cancelTracking(sessionID: currentSession.id)
        #expect(await coordinator.isTracking == false)
    }

    @Test
    func finishingStaleRunDoesNotClearCurrentRunOwnership() {
        var registry = PostInjectionLearningRunRegistry()
        let staleRunID = UUID()
        let currentRunID = UUID()

        registry.start(staleRunID)
        registry.start(currentRunID)

        let didFinishStaleRun = registry.finish(staleRunID)
        #expect(didFinishStaleRun == false)
        #expect(registry.activeRunID == currentRunID)
        let didFinishCurrentRun = registry.finish(currentRunID)
        #expect(didFinishCurrentRun)
        #expect(registry.activeRunID == nil)
    }

    @Test
    func learnsFromFinalStabilizedTextAfterMultipleEditsWithoutIntermediatePauses() async throws {
        let coordinator = PostInjectionLearningCoordinator(
            configuration: .init(watchWindow: 15, stabilizationInterval: 1.2)
        )
        let baseTime = Date(timeIntervalSince1970: 1_700_003_070)

        await coordinator.startTracking(
            .init(
                insertedText: "Use postgre with cloud flare in production",
                targetIdentifier: "target-finalize",
                sourceApplication: "com.example.editor",
                startedAt: baseTime
            )
        )

        let finalSnapshot = snapshot(
            target: "target-finalize",
            text: "Use PostgreSQL with Cloudflare in production"
        )

        // This simulates a user quickly fixing multiple issues, then leaving the field unchanged.
        // The learning loop should still be able to extract at least one suggestion from the final stabilized text.
        #expect(
            await coordinator.processSnapshot(
                finalSnapshot,
                now: baseTime.addingTimeInterval(0.2)
            ) == nil
        )
        #expect(
            await coordinator.processSnapshot(
                finalSnapshot,
                now: baseTime.addingTimeInterval(0.8)
            ) == nil
        )

        let suggestion = try #require(
            await coordinator.processSnapshot(
                finalSnapshot,
                now: baseTime.addingTimeInterval(1.5)
            )
        )

        #expect(Set(["PostgreSQL", "Cloudflare"]).contains(suggestion.proposedCanonical))
        #expect(await coordinator.isTracking == true)
    }

    @Test
    func unchangedPollsSkipRedundantSuggestionExtraction() async throws {
        final class CountingExtractor: DictionarySuggestionExtracting, @unchecked Sendable {
            private let inner = DictionarySuggestionExtractor()
            private(set) var callCount = 0

            func extractSuggestion(
                injectedText: String,
                editedText: String,
                sourceApplication: String?,
                capturedAt: Date
            ) -> DictionarySuggestion? {
                callCount += 1
                return inner.extractSuggestion(
                    injectedText: injectedText,
                    editedText: editedText,
                    sourceApplication: sourceApplication,
                    capturedAt: capturedAt
                )
            }
        }

        let countingExtractor = CountingExtractor()
        let coordinator = PostInjectionLearningCoordinator(
            configuration: .init(watchWindow: 15, stabilizationInterval: 1.2),
            extractor: countingExtractor
        )
        let baseTime = Date(timeIntervalSince1970: 1_700_003_100)

        await coordinator.startTracking(
            .init(
                insertedText: "Use postgre locally",
                targetIdentifier: "target-cache",
                sourceApplication: "com.example.editor",
                startedAt: baseTime
            )
        )

        let unchangedInitial = snapshot(target: "target-cache", text: "Use postgre locally")
        #expect(await coordinator.processSnapshot(unchangedInitial, now: baseTime.addingTimeInterval(0.2)) == nil)
        #expect(await coordinator.processSnapshot(unchangedInitial, now: baseTime.addingTimeInterval(0.8)) == nil)
        #expect(countingExtractor.callCount == 0)

        let edited = snapshot(target: "target-cache", text: "Use PostgreSQL locally")
        #expect(await coordinator.processSnapshot(edited, now: baseTime.addingTimeInterval(1.0)) == nil)
        #expect(await coordinator.processSnapshot(edited, now: baseTime.addingTimeInterval(1.6)) == nil)
        let emitted = try #require(
            await coordinator.processSnapshot(edited, now: baseTime.addingTimeInterval(2.3))
        )
        #expect(emitted.proposedCanonical == "PostgreSQL")
        #expect(countingExtractor.callCount == 1)
    }

    private func snapshot(target: String, text: String) -> EditableTextTargetSnapshot {
        .init(
            inspection: .editable,
            targetIdentifier: target,
            textValue: text
        )
    }
}
