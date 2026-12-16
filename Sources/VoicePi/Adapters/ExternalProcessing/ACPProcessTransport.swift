import Darwin
import Foundation
import os

protocol ACPTransport: Sendable {
    func start() async throws
    func send(_ lineData: Data) async throws
    var incomingLines: AsyncThrowingStream<Data, Error> { get }
    func stderrSnapshot() async -> String
    func isAlive() async -> Bool
    func terminate() async
    func terminateSynchronously()
}

final class ACPStdioProcessTransport: ACPTransport, @unchecked Sendable {
    private struct State: @unchecked Sendable {
        var process: Process?
        var processGroupID: pid_t?
        var stdinHandle: FileHandle?
        var stdoutSource: DispatchSourceRead?
        var stderrSource: DispatchSourceRead?
        var stderrFD: Int32?
        var lineBuffer = ACPNDJSONLineBuffer()
        var stderrBuffer = Data()
        var started = false
        var isRunning = false
        var processExited = false
        var exitStatus: Int32 = 0
        var stdoutEOF = false
        var terminatedIntentionally = false
        var streamFinished = false
    }

    private struct SendableFileHandle: @unchecked Sendable {
        let handle: FileHandle
    }

    private struct StreamFinishPayload {
        let trailingLines: [Data]
        let error: Error?
        let shouldFinishStream: Bool
        let stdoutSource: DispatchSourceRead?
        let stderrSource: DispatchSourceRead?
        let stdinHandle: FileHandle?
    }

    private let executablePath: String
    private let arguments: [String]
    private let workingDirectory: String?
    private let environment: [String: String]
    private let stderrByteLimit: Int
    private let ioQueue = DispatchQueue(label: "com.voicepi.acp.transport.io")
    private let writeQueue = DispatchQueue(label: "com.voicepi.acp.transport.write")
    private let stateLock = OSAllocatedUnfairLock(initialState: State())
    private let streamContinuation: AsyncThrowingStream<Data, Error>.Continuation

    let incomingLines: AsyncThrowingStream<Data, Error>

    init(
        executablePath: String,
        arguments: [String] = [],
        workingDirectory: String? = nil,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        stderrByteLimit: Int = 16 * 1024
    ) {
        self.executablePath = executablePath
        self.arguments = arguments
        self.workingDirectory = workingDirectory
        self.environment = environment
        self.stderrByteLimit = max(1024, stderrByteLimit)

        var continuation: AsyncThrowingStream<Data, Error>.Continuation!
        self.incomingLines = AsyncThrowingStream { continuation = $0 }
        self.streamContinuation = continuation
    }

    deinit {
        terminateSynchronously()
    }

    func start() async throws {
        try stateLock.withLock { state in
            if state.terminatedIntentionally || state.streamFinished {
                throw ACPWireError.cancelled
            }
            if state.started {
                throw ACPWireError.protocolViolation("ACP transport has already been started.")
            }
            state.started = true
        }

        let trimmedExecutable = executablePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedExecutable.isEmpty else {
            finishOnStartFailure()
            throw ACPWireError.launchFailed("Executable path is empty.")
        }

        let searchPaths = ExternalProcessorRunner.buildBareExecutableSearchPaths(environment: environment)
        guard let executableURL = ExternalProcessorRunner.resolveExecutableURL(
            for: trimmedExecutable,
            searchPaths: searchPaths
        ) else {
            finishOnStartFailure()
            throw ACPWireError.launchFailed("Executable not found: \(trimmedExecutable)")
        }

        let resolvedWorkingDirectoryURL = try resolveWorkingDirectoryURL()

        let stdinPipe = Pipe()
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        let stdinHandle = stdinPipe.fileHandleForWriting
        let stdoutHandle = stdoutPipe.fileHandleForReading
        let stderrHandle = stderrPipe.fileHandleForReading

        Self.configureNoSigPipe(stdinHandle.fileDescriptor)
        Self.configureNonBlocking(stdoutHandle.fileDescriptor)
        Self.configureNonBlocking(stderrHandle.fileDescriptor)

        let processEnvironment = ACPEnvironmentSanitizer.sanitized(
            environment,
            searchPaths: searchPaths
        )

        let process = Process()
        process.executableURL = executableURL
        process.arguments = arguments
        process.currentDirectoryURL = resolvedWorkingDirectoryURL
        process.environment = processEnvironment
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        process.terminationHandler = { [weak self] terminatedProcess in
            self?.handleProcessTerminated(status: terminatedProcess.terminationStatus)
        }

        do {
            try process.run()
        } catch {
            process.terminationHandler = nil
            try? stdinHandle.close()
            try? stdoutHandle.close()
            try? stderrHandle.close()
            finishOnStartFailure()
            throw ACPWireError.launchFailed(error.localizedDescription)
        }

        let launchedPGID = Self.isolatedProcessGroupID(for: process)

        let stdoutFD = stdoutHandle.fileDescriptor
        let stderrFD = stderrHandle.fileDescriptor
        let boxedStdoutHandle = SendableFileHandle(handle: stdoutHandle)
        let boxedStderrHandle = SendableFileHandle(handle: stderrHandle)

        let stdoutSource = DispatchSource.makeReadSource(fileDescriptor: stdoutFD, queue: ioQueue)
        stdoutSource.setEventHandler { [weak self] in
            self?.handleStdoutReadable(fd: stdoutFD)
        }
        stdoutSource.setCancelHandler {
            try? boxedStdoutHandle.handle.close()
        }

        let stderrSource = DispatchSource.makeReadSource(fileDescriptor: stderrFD, queue: ioQueue)
        stderrSource.setEventHandler { [weak self] in
            self?.drainStderr(fd: stderrFD)
        }
        stderrSource.setCancelHandler {
            try? boxedStderrHandle.handle.close()
        }

        enum StartRegistration {
            case registered
            case terminatedIntentionally
            case alreadyFinished
        }

        let registration = stateLock.withLock { state -> StartRegistration in
            if state.terminatedIntentionally {
                return .terminatedIntentionally
            }
            if state.streamFinished {
                return .alreadyFinished
            }
            state.process = process
            state.processGroupID = launchedPGID
            state.stdinHandle = stdinHandle
            state.stdoutSource = stdoutSource
            state.stderrSource = stderrSource
            state.stderrFD = stderrFD
            state.isRunning = !state.processExited
            return .registered
        }

        stdoutSource.resume()
        stderrSource.resume()

        switch registration {
        case .registered:
            break
        case .terminatedIntentionally:
            process.terminationHandler = nil
            stdoutSource.cancel()
            stderrSource.cancel()
            try? stdinHandle.close()
            Self.terminateProcess(process, processGroupID: launchedPGID)
            throw ACPWireError.cancelled
        case .alreadyFinished:
            process.terminationHandler = nil
            stdoutSource.cancel()
            stderrSource.cancel()
            try? stdinHandle.close()
        }
    }

    func send(_ lineData: Data) async throws {
        let handle = try stateLock.withLock { state -> FileHandle in
            if state.terminatedIntentionally {
                throw ACPWireError.cancelled
            }
            if state.processExited {
                throw ACPWireError.processTerminated(
                    state.exitStatus,
                    stderr: Self.decodeStderr(state.stderrBuffer)
                )
            }
            guard state.started, let stdinHandle = state.stdinHandle else {
                throw ACPWireError.launchFailed("ACP transport is not running.")
            }
            return stdinHandle
        }

        let boxedHandle = SendableFileHandle(handle: handle)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            writeQueue.async { [weak self] in
                do {
                    try boxedHandle.handle.write(contentsOf: lineData)
                    continuation.resume()
                } catch {
                    if let self {
                        continuation.resume(throwing: self.mapWriteError(error))
                    } else {
                        continuation.resume(throwing: ACPWireError.cancelled)
                    }
                }
            }
        }
    }

    func stderrSnapshot() async -> String {
        await withCheckedContinuation { continuation in
            ioQueue.async { [weak self] in
                guard let self else {
                    continuation.resume(returning: "")
                    return
                }
                self.drainCurrentStderrOnIOQueue()
                let snapshot = self.stateLock.withLock { Self.decodeStderr($0.stderrBuffer) }
                continuation.resume(returning: snapshot)
            }
        }
    }

    func isAlive() async -> Bool {
        stateLock.withLock { state in
            state.started
                && !state.terminatedIntentionally
                && !state.streamFinished
                && !state.processExited
                && state.isRunning
                && (state.process?.isRunning ?? false)
        }
    }

    func terminate() async {
        let target = terminateInternal()
        guard target.process != nil || target.processGroupID != nil else {
            return
        }

        let isStillAlive: () -> Bool = {
            (target.process?.isRunning ?? false) || Self.isProcessGroupAlive(target.processGroupID)
        }

        guard isStillAlive() else {
            return
        }

        for _ in 0..<10 {
            if !isStillAlive() {
                return
            }
            try? await Task.sleep(for: .milliseconds(20))
        }

        if isStillAlive() {
            Self.signalProcessAndGroup(target.process, processGroupID: target.processGroupID, signal: SIGKILL)
        }
    }

    func terminateSynchronously() {
        _ = terminateInternal()
    }

    private func resolveWorkingDirectoryURL() throws -> URL? {
        guard let workingDirectory else { return nil }
        let trimmed = workingDirectory.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let expandedPath = (trimmed as NSString).expandingTildeInPath
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: expandedPath, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            finishOnStartFailure()
            throw ACPWireError.launchFailed("Working directory does not exist: \(expandedPath)")
        }
        return URL(fileURLWithPath: expandedPath, isDirectory: true)
    }

    private func terminateInternal() -> (process: Process?, processGroupID: pid_t?) {
        let (process, processGroupID, payload) = stateLock.withLock { state -> (Process?, pid_t?, StreamFinishPayload) in
            let process = state.process
            let processGroupID = state.processGroupID
            let shouldFinish = !state.streamFinished
            state.terminatedIntentionally = true
            state.isRunning = false
            state.streamFinished = true
            state.process = nil
            state.processGroupID = nil

            let finishPayload = Self.detachIOHandles(
                from: &state,
                trailingLines: [],
                error: nil,
                shouldFinishStream: shouldFinish
            )
            return (process, processGroupID, finishPayload)
        }

        if let process {
            process.terminationHandler = nil
            Self.terminateProcess(process, processGroupID: processGroupID)
        } else if let processGroupID {
            Self.signalProcessAndGroup(nil, processGroupID: processGroupID, signal: SIGTERM)
        }
        applyFinishPayload(payload)
        return (process, processGroupID)
    }

    private func finishOnStartFailure() {
        let shouldFinish = stateLock.withLock { state -> Bool in
            state.isRunning = false
            guard !state.streamFinished else { return false }
            state.streamFinished = true
            return true
        }
        if shouldFinish {
            streamContinuation.finish()
        }
    }

    private func handleStdoutReadable(fd: Int32) {
        var buffer = [UInt8](repeating: 0, count: 65_536)

        while true {
            let bytesRead = Darwin.read(fd, &buffer, buffer.count)
            if bytesRead > 0 {
                if !consumeStdoutChunk(Data(bytes: buffer, count: bytesRead)) {
                    return
                }
            } else if bytesRead == 0 {
                handleStdoutEOFOnIOQueue()
                return
            } else if errno == EINTR {
                continue
            } else if errno == EAGAIN || errno == EWOULDBLOCK {
                return
            } else {
                handleStdoutEOFOnIOQueue()
                return
            }
        }
    }

    private func consumeStdoutChunk(_ data: Data) -> Bool {
        let result: (lines: [Data], failure: StreamFinishPayload?, keepReading: Bool) = stateLock.withLock { state in
            guard !state.terminatedIntentionally, !state.streamFinished else {
                return ([], nil, false)
            }
            do {
                return (try state.lineBuffer.append(data), nil, true)
            } catch {
                state.streamFinished = true
                let payload = Self.detachIOHandles(
                    from: &state,
                    trailingLines: [],
                    error: error,
                    shouldFinishStream: true
                )
                return ([], payload, false)
            }
        }

        for line in result.lines {
            streamContinuation.yield(line)
        }
        if let failure = result.failure {
            applyFinishPayload(failure)
        }
        return result.keepReading
    }

    private func handleStdoutEOFOnIOQueue() {
        drainCurrentStderrOnIOQueue()

        let payload: StreamFinishPayload = stateLock.withLock { state in
            let stdoutSource = state.stdoutSource
            state.stdoutSource = nil
            state.stdoutEOF = true

            guard !state.streamFinished else {
                return StreamFinishPayload(
                    trailingLines: [],
                    error: nil,
                    shouldFinishStream: false,
                    stdoutSource: stdoutSource,
                    stderrSource: nil,
                    stdinHandle: nil
                )
            }

            let trailingLines: [Data]
            do {
                trailingLines = try state.lineBuffer.finish()
            } catch {
                state.streamFinished = true
                return Self.detachIOHandles(
                    from: &state,
                    stdoutSourceOverride: stdoutSource,
                    trailingLines: [],
                    error: error,
                    shouldFinishStream: true
                )
            }

            if state.terminatedIntentionally || state.processExited {
                state.streamFinished = true
                let exitError: Error? = (!state.terminatedIntentionally && state.exitStatus != 0)
                    ? ACPWireError.processTerminated(state.exitStatus, stderr: Self.decodeStderr(state.stderrBuffer))
                    : nil
                return Self.detachIOHandles(
                    from: &state,
                    stdoutSourceOverride: stdoutSource,
                    trailingLines: trailingLines,
                    error: exitError,
                    shouldFinishStream: true
                )
            }

            return StreamFinishPayload(
                trailingLines: trailingLines,
                error: nil,
                shouldFinishStream: false,
                stdoutSource: stdoutSource,
                stderrSource: nil,
                stdinHandle: nil
            )
        }

        applyFinishPayload(payload)
    }

    private func drainCurrentStderrOnIOQueue() {
        let fd = stateLock.withLock { $0.stderrSource != nil ? $0.stderrFD : nil }
        if let fd {
            drainStderr(fd: fd)
        }
    }

    private func drainStderr(fd: Int32) {
        var buffer = [UInt8](repeating: 0, count: 16_384)
        while true {
            let bytesRead = Darwin.read(fd, &buffer, buffer.count)
            if bytesRead > 0 {
                let data = Data(bytes: buffer, count: bytesRead)
                stateLock.withLock { state in
                    Self.appendBoundedStderr(&state.stderrBuffer, chunk: data, limit: stderrByteLimit)
                }
            } else if bytesRead == 0 {
                cancelStderrSource()
                return
            } else if errno == EINTR {
                continue
            } else if errno == EAGAIN || errno == EWOULDBLOCK {
                return
            } else {
                cancelStderrSource()
                return
            }
        }
    }

    private func cancelStderrSource() {
        let source = stateLock.withLock { state -> DispatchSourceRead? in
            let current = state.stderrSource
            state.stderrSource = nil
            state.stderrFD = nil
            return current
        }
        source?.cancel()
    }

    private func handleProcessTerminated(status: Int32) {
        ioQueue.async { [weak self] in
            self?.finalizeProcessTerminationOnIOQueue(status: status)
        }
    }

    private func finalizeProcessTerminationOnIOQueue(status: Int32) {
        drainCurrentStderrOnIOQueue()

        let needsFallbackTimer: Bool = stateLock.withLock { state in
            state.processExited = true
            state.exitStatus = status
            state.isRunning = false
            return !state.streamFinished && !state.stdoutEOF && !state.terminatedIntentionally
        }

        if needsFallbackTimer {
            ioQueue.asyncAfter(deadline: .now() + .milliseconds(150)) { [weak self] in
                self?.forceFinishAfterTerminationOnIOQueue()
            }
            return
        }

        forceFinishAfterTerminationOnIOQueue()
    }

    private func forceFinishAfterTerminationOnIOQueue() {
        drainCurrentStderrOnIOQueue()

        let payload: StreamFinishPayload? = stateLock.withLock { state in
            guard !state.streamFinished else { return nil }
            state.streamFinished = true
            let trailingLines = (try? state.lineBuffer.finish()) ?? []
            let exitError: Error? = (!state.terminatedIntentionally && state.exitStatus != 0)
                ? ACPWireError.processTerminated(state.exitStatus, stderr: Self.decodeStderr(state.stderrBuffer))
                : nil
            return Self.detachIOHandles(
                from: &state,
                trailingLines: trailingLines,
                error: exitError,
                shouldFinishStream: true
            )
        }

        if let payload {
            applyFinishPayload(payload)
        }
    }

    private func applyFinishPayload(_ payload: StreamFinishPayload) {
        payload.stdoutSource?.cancel()
        payload.stderrSource?.cancel()
        if let stdinHandle = payload.stdinHandle {
            let boxedStdinHandle = SendableFileHandle(handle: stdinHandle)
            writeQueue.async { try? boxedStdinHandle.handle.close() }
        }
        for line in payload.trailingLines {
            streamContinuation.yield(line)
        }
        guard payload.shouldFinishStream else { return }
        if let error = payload.error {
            streamContinuation.finish(throwing: error)
        } else {
            streamContinuation.finish()
        }
    }

    private func mapWriteError(_ error: Error) -> Error {
        stateLock.withLock { state in
            if state.terminatedIntentionally {
                return ACPWireError.cancelled
            }
            let stderr = Self.decodeStderr(state.stderrBuffer)
            if state.processExited {
                return ACPWireError.processTerminated(state.exitStatus, stderr: stderr)
            }
            let nsError = error as NSError
            if nsError.code == Int(EPIPE) || !(state.process?.isRunning ?? false) {
                return ACPWireError.processTerminated(state.exitStatus, stderr: stderr)
            }
            return ACPWireError.launchFailed("Failed to write to ACP stdin: \(error.localizedDescription)")
        }
    }

    private static func detachIOHandles(
        from state: inout State,
        stdoutSourceOverride: DispatchSourceRead? = nil,
        trailingLines: [Data],
        error: Error?,
        shouldFinishStream: Bool
    ) -> StreamFinishPayload {
        let stdoutSource = stdoutSourceOverride ?? state.stdoutSource
        let stderrSource = state.stderrSource
        let stdinHandle = state.stdinHandle
        state.stdoutSource = nil
        state.stderrSource = nil
        state.stderrFD = nil
        state.stdinHandle = nil
        return StreamFinishPayload(
            trailingLines: trailingLines,
            error: error,
            shouldFinishStream: shouldFinishStream,
            stdoutSource: stdoutSource,
            stderrSource: stderrSource,
            stdinHandle: stdinHandle
        )
    }

    private static func isolatedProcessGroupID(for process: Process) -> pid_t? {
        let pid = process.processIdentifier
        guard pid > 0 else { return nil }
        let childPGID = getpgid(pid)
        let selfPGID = getpgrp()
        guard childPGID > 0 && childPGID != selfPGID else {
            return nil
        }
        return childPGID
    }

    private static func isProcessGroupAlive(_ processGroupID: pid_t?) -> Bool {
        guard let processGroupID, processGroupID > 0, processGroupID != getpgrp() else {
            return false
        }
        if kill(-processGroupID, 0) == 0 {
            return true
        }
        return errno == EPERM
    }

    private static func terminateProcess(_ process: Process, processGroupID: pid_t?) {
        signalProcessAndGroup(process, processGroupID: processGroupID, signal: SIGTERM)
        if process.isRunning {
            process.terminate()
        }
    }

    private static func signalProcessAndGroup(
        _ process: Process?,
        processGroupID: pid_t?,
        signal: Int32
    ) {
        let selfPGID = getpgrp()
        let resolvedPGID = processGroupID ?? process.flatMap(isolatedProcessGroupID(for:))
        if let resolvedPGID, resolvedPGID > 0, resolvedPGID != selfPGID {
            _ = kill(-resolvedPGID, signal)
        }
        if signal == SIGKILL, let pid = process?.processIdentifier, pid > 0 {
            _ = kill(pid, SIGKILL)
        }
    }

    private static func configureNoSigPipe(_ fd: Int32) {
        _ = fcntl(fd, F_SETNOSIGPIPE, 1)
    }

    private static func configureNonBlocking(_ fd: Int32) {
        let flags = fcntl(fd, F_GETFL)
        if flags >= 0 {
            _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        }
    }

    private static func appendBoundedStderr(
        _ buffer: inout Data,
        chunk: Data,
        limit: Int
    ) {
        guard limit > 0, !chunk.isEmpty else { return }
        if chunk.count >= limit {
            buffer = Data(chunk.suffix(limit))
            return
        }
        buffer.append(chunk)
        if buffer.count > limit {
            buffer.removeFirst(buffer.count - limit)
        }
    }

    private static func decodeStderr(_ data: Data) -> String {
        String(decoding: data, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
