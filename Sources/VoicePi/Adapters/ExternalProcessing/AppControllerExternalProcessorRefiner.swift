import Foundation

actor AppControllerExternalProcessorRefiner: ExternalProcessorRefining {
    private let runner: ExternalProcessorRunner
    private let acpPool: ACPConnectionPool
    private var lastInvocationSucceeded = false
    private var lastFailureMessage: String?

    init(
        runner: ExternalProcessorRunner = ExternalProcessorRunner(),
        acpPool: ACPConnectionPool = ACPConnectionPool()
    ) {
        self.runner = runner
        self.acpPool = acpPool
    }

    var didSucceedOnLastInvocation: Bool {
        lastInvocationSucceeded
    }

    var lastFailureMessageOnLastInvocation: String? {
        lastFailureMessage
    }

    func resetLastInvocation() {
        lastInvocationSucceeded = false
        lastFailureMessage = nil
    }

    func refine(
        text: String,
        prompt: String,
        processor: ExternalProcessorEntry
    ) async throws -> String {
        try await refine(
            text: text,
            prompt: prompt,
            processor: processor,
            onProgress: nil
        )
    }

    func refine(
        text: String,
        prompt: String,
        processor: ExternalProcessorEntry,
        onProgress: (@Sendable (ExternalProcessorProgressEvent) -> Void)?
    ) async throws -> String {
        let additionalArguments = Self.normalizedArguments(from: processor)

        do {
            let rawOutput: String
            switch processor.kind {
            case .almaCLI:
                let invocation = try AlmaCLIInvocationBuilder().build(
                    executablePath: processor.executablePath,
                    prompt: prompt,
                    additionalArguments: additionalArguments
                )
                rawOutput = try await runner.run(
                    invocation: invocation,
                    stdin: text
                )

            case .acp:
                let key = Self.makeACPConnectionKey(
                    for: processor,
                    additionalArguments: additionalArguments
                )
                let promptText = ACPPromptComposer.buildPromptText(
                    instructions: prompt,
                    transcript: text
                )
                rawOutput = try await acpPool.runPrompt(
                    key: key,
                    promptText: promptText,
                    permissionPolicy: processor.acpPermissionPolicy,
                    model: processor.acpModel,
                    onProgress: onProgress
                )
            }

            let refinedText = try ExternalProcessorOutputValidator.validate(
                rawOutput,
                againstInput: text
            )
            lastInvocationSucceeded = true
            lastFailureMessage = nil
            return refinedText
        } catch {
            lastInvocationSucceeded = false
            lastFailureMessage = error.localizedDescription
            throw error
        }
    }

    func testProcessor(_ processor: ExternalProcessorEntry) async throws -> String {
        let additionalArguments = Self.normalizedArguments(from: processor)

        switch processor.kind {
        case .almaCLI:
            let invocation = try AlmaCLIInvocationBuilder().build(
                executablePath: processor.executablePath,
                prompt: "VoicePi external processor test",
                additionalArguments: additionalArguments
            )
            return try await runner.run(
                invocation: invocation,
                stdin: "VoicePi test"
            )

        case .acp:
            let key = Self.makeACPConnectionKey(
                for: processor,
                additionalArguments: additionalArguments
            )
            return try await acpPool.testConnection(
                key: key,
                permissionPolicy: processor.acpPermissionPolicy,
                model: processor.acpModel
            )
        }
    }

    func shutdown() async {
        await acpPool.shutdownAll()
    }

    nonisolated func shutdownSynchronously() {
        acpPool.shutdownSynchronously()
    }

    static func resolveWorkingDirectory(for processor: ExternalProcessorEntry) -> String {
        let trimmed = processor.acpWorkingDirectory?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmed.isEmpty else {
            return FileManager.default.homeDirectoryForCurrentUser.path
        }
        return (trimmed as NSString).expandingTildeInPath
    }

    private static func normalizedArguments(from processor: ExternalProcessorEntry) -> [String] {
        processor.additionalArguments
            .map(\.value)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private static func makeACPConnectionKey(
        for processor: ExternalProcessorEntry,
        additionalArguments: [String]
    ) -> ACPConnectionKey {
        ACPConnectionKey(
            executablePath: processor.executablePath.trimmingCharacters(in: .whitespacesAndNewlines),
            arguments: additionalArguments,
            workingDirectory: resolveWorkingDirectory(for: processor)
        )
    }
}
