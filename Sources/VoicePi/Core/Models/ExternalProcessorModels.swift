import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Combine
import Foundation
import os

struct ExternalProcessorArgument: Identifiable, Codable, Equatable, Sendable {
    var id: UUID
    var value: String

    init(
        id: UUID = UUID(),
        value: String
    ) {
        self.id = id
        self.value = value
    }
}

struct ExternalProcessorEntry: Identifiable, Codable, Equatable, Sendable {
    var id: UUID
    var name: String
    var kind: ExternalProcessorKind
    var executablePath: String
    var additionalArguments: [ExternalProcessorArgument]
    var isEnabled: Bool
    var acpPermissionPolicy: ACPPermissionPolicy
    var acpWorkingDirectory: String?
    var acpModel: String?

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case kind
        case executablePath
        case additionalArguments
        case isEnabled
        case acpPermissionPolicy
        case acpWorkingDirectory
        case acpModel
    }

    init(
        id: UUID = UUID(),
        name: String,
        kind: ExternalProcessorKind,
        executablePath: String,
        additionalArguments: [ExternalProcessorArgument] = [],
        isEnabled: Bool = true,
        acpPermissionPolicy: ACPPermissionPolicy = .denyAll,
        acpWorkingDirectory: String? = nil,
        acpModel: String? = nil
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.executablePath = executablePath
        self.additionalArguments = additionalArguments
        self.isEnabled = isEnabled
        self.acpPermissionPolicy = acpPermissionPolicy
        self.acpWorkingDirectory = acpWorkingDirectory
        self.acpModel = Self.normalizedOptionalField(acpModel)
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(UUID.self, forKey: .id)
        self.name = try container.decode(String.self, forKey: .name)
        self.kind = try container.decode(ExternalProcessorKind.self, forKey: .kind)
        self.executablePath = try container.decode(String.self, forKey: .executablePath)
        self.additionalArguments = try container.decode([ExternalProcessorArgument].self, forKey: .additionalArguments)
        self.isEnabled = try container.decode(Bool.self, forKey: .isEnabled)
        self.acpPermissionPolicy = try container.decodeIfPresent(
            ACPPermissionPolicy.self,
            forKey: .acpPermissionPolicy
        ) ?? .denyAll
        self.acpWorkingDirectory = Self.normalizedOptionalField(
            try container.decodeIfPresent(String.self, forKey: .acpWorkingDirectory)
        )
        self.acpModel = Self.normalizedOptionalField(
            try container.decodeIfPresent(String.self, forKey: .acpModel)
        )
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(kind, forKey: .kind)
        try container.encode(executablePath, forKey: .executablePath)
        try container.encode(additionalArguments, forKey: .additionalArguments)
        try container.encode(isEnabled, forKey: .isEnabled)
        if kind == .acp || acpPermissionPolicy != .denyAll {
            try container.encode(acpPermissionPolicy, forKey: .acpPermissionPolicy)
        }
        if let workingDirectory = Self.normalizedOptionalField(acpWorkingDirectory) {
            try container.encode(workingDirectory, forKey: .acpWorkingDirectory)
        }
        if let model = Self.normalizedOptionalField(acpModel) {
            try container.encode(model, forKey: .acpModel)
        }
    }

    private static func normalizedOptionalField(_ rawValue: String?) -> String? {
        guard let rawValue else { return nil }
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

enum ExternalProcessorProgressEvent: Equatable, Sendable {
    case status(String)
    case textDelta(accumulatedText: String)
}

enum ExternalProcessorValidationError: Error, Equatable, LocalizedError {
    case incompatibleArgument(String)

    var errorDescription: String? {
        switch self {
        case .incompatibleArgument(let argument):
            return "Incompatible external processor argument: \(argument)"
        }
    }
}

enum ExternalProcessorOutputValidationError: Error, Equatable, LocalizedError {
    case emptyOutput

    var errorDescription: String? {
        switch self {
        case .emptyOutput:
            return "External processor returned an empty response."
        }
    }
}

enum ExternalProcessorOutputSanitizer {
    static func sanitize(_ text: String) -> String {
        guard !text.isEmpty else { return "" }

        var mutable = text
        let isCleanUTF8: Bool = mutable.withUTF8 { buf in
            guard let base = buf.baseAddress else { return true }
            let count = buf.count
            var i = 0
            while i < count {
                let b = base[i]
                if (b < 0x20 && b != 0x09 && b != 0x0A) || b == 0x7F {
                    return false
                }
                i += 1
            }
            return true
        }
        if isCleanUTF8 {
            return DictionaryNormalization.trimmed(text)
        }

        var output = String()
        output.reserveCapacity(text.utf8.count)
        let scalars = text.unicodeScalars
        var index = scalars.startIndex

        while index < scalars.endIndex {
            let scalar = scalars[index]
            if scalar.value == 0x1B {
                let next = scalars.index(after: index)
                guard next < scalars.endIndex else { break }
                let marker = scalars[next]
                if marker == "[" {
                    index = advancePastCSIScalarSequence(in: scalars, startingAt: next)
                    continue
                }
                if marker == "]" {
                    index = advancePastOSCScalarSequence(in: scalars, startingAt: next)
                    continue
                }
                index = next
                continue
            }

            if scalar == "\r" {
                let next = scalars.index(after: index)
                if next < scalars.endIndex && scalars[next] == "\n" {
                    index = scalars.index(after: next)
                } else {
                    index = next
                }
                output.unicodeScalars.append("\n")
                continue
            }

            if scalar == "\n" || scalar == "\t" || (scalar.value >= 0x20 && scalar.value != 0x7F) {
                output.unicodeScalars.append(scalar)
            }
            index = scalars.index(after: index)
        }

        return DictionaryNormalization.trimmed(output)
    }

    static func isSemanticallyUnchanged(
        _ output: String,
        comparedTo input: String
    ) -> Bool {
        if output == input { return true }
        return normalizedComparisonText(output) == normalizedComparisonText(input)
    }

    private static func normalizedComparisonText(_ text: String) -> String {
        let cleaned = sanitize(text)
        guard !cleaned.isEmpty else { return "" }
        var result = String()
        result.reserveCapacity(cleaned.utf8.count)
        var pendingSpace = false
        for scalar in cleaned.unicodeScalars {
            if DictionaryScalarClassifier.isWhitespaceOrNewline(scalar) {
                if !result.isEmpty { pendingSpace = true }
                continue
            }
            if pendingSpace {
                result.append(" ")
                pendingSpace = false
            }
            if scalar.value < 128 {
                let lb = DictionaryScalarClassifier.asciiLowercased(UInt8(scalar.value))
                result.unicodeScalars.append(Unicode.Scalar(lb))
            } else {
                result.append(String(scalar).lowercased())
            }
        }
        return result
    }

    private static func advancePastCSIScalarSequence(
        in scalars: String.UnicodeScalarView,
        startingAt markerIndex: String.UnicodeScalarView.Index
    ) -> String.UnicodeScalarView.Index {
        var index = scalars.index(after: markerIndex)
        while index < scalars.endIndex {
            let value = scalars[index].value
            if value >= 0x40 && value <= 0x7E {
                return scalars.index(after: index)
            }
            index = scalars.index(after: index)
        }
        return scalars.endIndex
    }

    private static func advancePastOSCScalarSequence(
        in scalars: String.UnicodeScalarView,
        startingAt markerIndex: String.UnicodeScalarView.Index
    ) -> String.UnicodeScalarView.Index {
        var index = scalars.index(after: markerIndex)
        while index < scalars.endIndex {
            let value = scalars[index].value
            if value == 0x07 {
                return scalars.index(after: index)
            }
            if value == 0x1B {
                let next = scalars.index(after: index)
                if next < scalars.endIndex, scalars[next] == "\\" {
                    return scalars.index(after: next)
                }
            }
            index = scalars.index(after: index)
        }
        return scalars.endIndex
    }
}

struct ExternalProcessorOutputValidator {
    static func validate(
        _ output: String,
        againstInput _: String
    ) throws -> String {
        let sanitizedOutput = ExternalProcessorOutputSanitizer.sanitize(output)
        guard !sanitizedOutput.isEmpty else {
            throw ExternalProcessorOutputValidationError.emptyOutput
        }

        return sanitizedOutput
    }
}

struct ExternalProcessorInvocation: Equatable, Sendable {
    var executablePath: String
    var arguments: [String]
    var timeout: Duration

    init(
        executablePath: String,
        arguments: [String],
        timeout: Duration
    ) {
        self.executablePath = executablePath
        self.arguments = arguments
        self.timeout = timeout
    }
}

protocol ExternalProcessorProcess: AnyObject, Sendable {
    var executableURL: URL? { get set }
    var arguments: [String]? { get set }
    var standardInput: Any? { get set }
    var standardOutput: Any? { get set }
    var standardError: Any? { get set }
    var terminationStatus: Int32 { get }
    var isRunning: Bool { get }

    func run() throws
    func waitUntilExit()
    func terminate()
}

enum ExternalProcessorRunnerError: Error, Equatable, LocalizedError {
    case launchFailed(String)
    case timeout

    var errorDescription: String? {
        switch self {
        case .launchFailed(let message):
            return "External processor launch failed: \(message)"
        case .timeout:
            return "External processor timed out."
        }
    }
}

struct AlmaCLIInvocationBuilder: Sendable {
    private static let incompatibleArguments: Set<String> = [
        "--help",
        "--list-models",
        "-h",
        "-l",
        "-v",
        "--verbose"
    ]

    func build(
        executablePath: String,
        prompt: String,
        additionalArguments: [String] = []
    ) throws -> ExternalProcessorInvocation {
        if let incompatibleArgument = additionalArguments.first(where: { Self.incompatibleArguments.contains($0) }) {
            throw ExternalProcessorValidationError.incompatibleArgument(incompatibleArgument)
        }

        return ExternalProcessorInvocation(
            executablePath: executablePath,
            arguments: ["run", "--raw", "--no-stream"] + additionalArguments + [prompt],
            timeout: .seconds(120)
        )
    }
}

final class ExternalProcessorRunner: Sendable {
    private let processFactory: @Sendable () -> any ExternalProcessorProcess
    private let inputPipeFactory: @Sendable () -> Pipe
    private let environment: [String: String]
    private let cachedSearchPaths: [String]
    private let executableCache = OSAllocatedUnfairLock<[String: URL]>(initialState: [:])

    init(
        processFactory: @escaping @Sendable () -> any ExternalProcessorProcess = { Process() },
        inputPipeFactory: @escaping @Sendable () -> Pipe = { Pipe() },
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) {
        self.processFactory = processFactory
        self.inputPipeFactory = inputPipeFactory
        self.environment = environment
        self.cachedSearchPaths = Self.buildBareExecutableSearchPaths(environment: environment)
    }

    func run(
        invocation: ExternalProcessorInvocation,
        stdin: String
    ) async throws -> String {
        let process = processFactory()
        let inputPipe = inputPipeFactory()
        let outputPipe = Pipe()
        let errorPipe = Pipe()

        guard let executableURL = resolvedExecutableURL(for: invocation.executablePath) else {
            throw ExternalProcessorRunnerError.launchFailed("No such file or directory")
        }

        process.executableURL = executableURL
        process.arguments = invocation.arguments
        process.standardInput = inputPipe
        process.standardOutput = outputPipe
        process.standardError = errorPipe

        do {
            try process.run()
        } catch let runnerError as ExternalProcessorRunnerError {
            throw runnerError
        } catch {
            throw ExternalProcessorRunnerError.launchFailed(error.localizedDescription)
        }

        let inputData = Data(stdin.utf8)
        let ioQueue = DispatchQueue.global(qos: .userInitiated)
        let writeHandle = inputPipe.fileHandleForWriting
        let readOutHandle = outputPipe.fileHandleForReading
        let readErrHandle = errorPipe.fileHandleForReading

        async let stdinWriteCompleted: Void = withCheckedContinuation { continuation in
            ioQueue.async {
                if NSStringFromClass(type(of: writeHandle)) == "NSConcreteFileHandle" {
                    try? writeHandle.write(contentsOf: inputData)
                } else {
                    writeHandle.write(inputData)
                }
                try? writeHandle.close()
                continuation.resume()
            }
        }
        async let outputData: Data = withCheckedContinuation { continuation in
            ioQueue.async {
                let data = (try? readOutHandle.readToEnd()) ?? Data()
                try? readOutHandle.close()
                continuation.resume(returning: data)
            }
        }
        async let errorData: Data = withCheckedContinuation { continuation in
            ioQueue.async {
                let data = (try? readErrHandle.readToEnd()) ?? Data()
                try? readErrHandle.close()
                continuation.resume(returning: data)
            }
        }

        do {
            try await waitForProcess(process, timeout: invocation.timeout)
        } catch {
            process.terminate()
            try? readOutHandle.close()
            try? readErrHandle.close()
            _ = await stdinWriteCompleted
            _ = await outputData
            _ = await errorData
            throw error
        }

        _ = await stdinWriteCompleted

        let outputDataValue = await outputData
        let errorDataValue = await errorData
        let output = (String(data: outputDataValue, encoding: .utf8) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let errorOutput = (String(data: errorDataValue, encoding: .utf8) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if process.terminationStatus != 0 {
            var message = "Process exited with status \(process.terminationStatus)."
            if !output.isEmpty {
                message += " stdout: \(output)"
            }
            if !errorOutput.isEmpty {
                message += " stderr: \(errorOutput)"
            }
            throw ExternalProcessorRunnerError.launchFailed(message)
        }

        if output.isEmpty, !errorOutput.isEmpty {
            return errorOutput
        }

        return output
    }

    private func resolvedExecutableURL(for executablePath: String) -> URL? {
        let trimmed = executablePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return nil
        }

        let expandedPath = (trimmed as NSString).expandingTildeInPath
        if expandedPath.contains("/") {
            return URL(fileURLWithPath: expandedPath)
        }

        if let cached = executableCache.withLock({ $0[expandedPath] }),
           FileManager.default.isExecutableFile(atPath: cached.path) {
            return cached
        }

        guard let resolved = Self.resolveExecutableURL(
            for: expandedPath,
            searchPaths: cachedSearchPaths
        ) else {
            return nil
        }

        executableCache.withLock { $0[expandedPath] = resolved }
        return resolved
    }

    static func resolveExecutableURL(
        for executablePath: String,
        searchPaths: [String]
    ) -> URL? {
        let trimmed = executablePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return nil
        }

        let expandedPath = (trimmed as NSString).expandingTildeInPath
        if expandedPath.contains("/") {
            return URL(fileURLWithPath: expandedPath)
        }

        for directory in searchPaths where !directory.isEmpty {
            let candidatePath = (directory as NSString).appendingPathComponent(expandedPath)
            if FileManager.default.isExecutableFile(atPath: candidatePath) {
                return URL(fileURLWithPath: candidatePath)
            }
        }

        return nil
    }

    static func buildBareExecutableSearchPaths(environment: [String: String]) -> [String] {
        ACPAgentCatalog.augmentedSearchPaths(environment: environment)
    }

    private func waitForProcess(
        _ process: any ExternalProcessorProcess,
        timeout: Duration
    ) async throws {
        try await withTaskCancellationHandler {
            try await withThrowingTaskGroup(of: Void.self) { group in
                group.addTask {
                    if let foundationProcess = process as? Process {
                        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                            let resumed = OSAllocatedUnfairLock<Bool>(initialState: false)
                            let resumeOnce: @Sendable () -> Void = {
                                let shouldResume = resumed.withLock { already -> Bool in
                                    guard !already else { return false }
                                    already = true
                                    return true
                                }
                                if shouldResume {
                                    continuation.resume()
                                }
                            }
                            foundationProcess.terminationHandler = { _ in
                                resumeOnce()
                            }
                            if !foundationProcess.isRunning {
                                resumeOnce()
                            }
                        }
                    } else {
                        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                            DispatchQueue.global(qos: .userInitiated).async {
                                process.waitUntilExit()
                                continuation.resume()
                            }
                        }
                    }
                }
                group.addTask {
                    try await Task.sleep(for: timeout)
                    throw ExternalProcessorRunnerError.timeout
                }

                do {
                    _ = try await group.next()
                    group.cancelAll()
                } catch {
                    process.terminate()
                    group.cancelAll()
                    throw error
                }
            }
        } onCancel: {
            process.terminate()
        }
    }
}

protocol ExternalProcessorRefining: Sendable {
    func refine(
        text: String,
        prompt: String,
        processor: ExternalProcessorEntry
    ) async throws -> String

    func refine(
        text: String,
        prompt: String,
        processor: ExternalProcessorEntry,
        onProgress: (@Sendable (ExternalProcessorProgressEvent) -> Void)?
    ) async throws -> String
}

extension ExternalProcessorRefining {
    func refine(
        text: String,
        prompt: String,
        processor: ExternalProcessorEntry,
        onProgress _: (@Sendable (ExternalProcessorProgressEvent) -> Void)?
    ) async throws -> String {
        try await refine(
            text: text,
            prompt: prompt,
            processor: processor
        )
    }
}

extension Process: ExternalProcessorProcess {}

