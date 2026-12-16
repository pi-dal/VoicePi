import Foundation
import os

struct ACPConnectionKey: Hashable, Sendable {
    let executablePath: String
    let arguments: [String]
    let workingDirectory: String
}

actor ACPConnectionPool {
    typealias TransportFactory = @Sendable (ACPConnectionKey) -> any ACPTransport

    private struct PooledEntry {
        let key: ACPConnectionKey
        let client: ACPClient
        var inUseCount: Int
        var lastUsedAt: ContinuousClock.Instant
        var idleEvictionTask: Task<Void, Never>?
    }

    private let transportFactory: TransportFactory
    private let idleTimeout: Duration
    private let maxWarmClients: Int
    private let clientInfo: ACPClientInfo
    private let activeTransports = OSAllocatedUnfairLock<[ObjectIdentifier: any ACPTransport]>(initialState: [:])
    private var entries: [ACPConnectionKey: PooledEntry] = [:]

    init(
        transportFactory: @escaping TransportFactory = { key in
            ACPStdioProcessTransport(
                executablePath: key.executablePath,
                arguments: key.arguments,
                workingDirectory: key.workingDirectory
            )
        },
        idleTimeout: Duration = .seconds(300),
        maxWarmClients: Int = 4,
        clientInfo: ACPClientInfo = ACPClientInfo(name: "voicepi", title: "VoicePi", version: "1.0")
    ) {
        self.transportFactory = transportFactory
        self.idleTimeout = idleTimeout
        self.maxWarmClients = max(1, maxWarmClients)
        self.clientInfo = clientInfo
    }

    func warmConnectionCount() -> Int {
        entries.count
    }

    func runPrompt(
        key: ACPConnectionKey,
        promptText: String,
        permissionPolicy: ACPPermissionPolicy,
        model: String? = nil,
        connectTimeout: Duration = .seconds(20),
        promptTimeout: Duration = .seconds(120),
        onProgress: (@Sendable (ExternalProcessorProgressEvent) -> Void)? = nil
    ) async throws -> String {
        let (client, wasReused) = try await acquireClient(
            for: key,
            connectTimeout: connectTimeout
        )

        do {
            let output = try await client.runPrompt(
                cwd: key.workingDirectory,
                promptText: promptText,
                permissionPolicy: permissionPolicy,
                model: model,
                timeout: promptTimeout,
                onProgress: onProgress
            )
            releaseClient(client, for: key)
            return output
        } catch {
            let shouldRetryOnce = wasReused && Self.isRecoverableConnectionError(error)
            if shouldRetryOnce {
                await evictClientIfMatching(client, for: key)
                let freshClient = try await acquireFreshClient(
                    for: key,
                    connectTimeout: connectTimeout
                )
                do {
                    let output = try await freshClient.runPrompt(
                        cwd: key.workingDirectory,
                        promptText: promptText,
                        permissionPolicy: permissionPolicy,
                        model: model,
                        timeout: promptTimeout,
                        onProgress: onProgress
                    )
                    releaseClient(freshClient, for: key)
                    return output
                } catch {
                    await handleFailedTurn(for: freshClient, key: key, error: error)
                    throw error
                }
            }

            await handleFailedTurn(for: client, key: key, error: error)
            throw error
        }
    }

    func testConnection(
        key: ACPConnectionKey,
        permissionPolicy: ACPPermissionPolicy,
        model: String? = nil,
        timeout: Duration = .seconds(30)
    ) async throws -> String {
        let transport = transportFactory(key)
        let client = ACPClient(transport: transport, clientInfo: clientInfo)
        registerActiveTransport(transport, for: client)

        do {
            let initResult = try await client.connect(timeout: timeout)
            let rawResponse = try await client.runPrompt(
                cwd: key.workingDirectory,
                promptText: "Reply with OK.",
                permissionPolicy: permissionPolicy,
                model: model,
                timeout: timeout,
                onProgress: nil
            )
            await disposeClient(client)

            let sanitized = ExternalProcessorOutputSanitizer.sanitize(rawResponse)
            guard !sanitized.isEmpty else {
                throw ExternalProcessorOutputValidationError.emptyOutput
            }

            if let agentLabel = Self.formattedAgentLabel(from: initResult.agentInfo) {
                return "\(agentLabel) — \(sanitized)"
            }
            return sanitized
        } catch {
            await disposeClient(client)
            throw error
        }
    }

    func shutdownAll() async {
        let existingEntries = Array(entries.values)
        entries.removeAll()

        for entry in existingEntries {
            entry.idleEvictionTask?.cancel()
            await disposeClient(entry.client)
        }

        let remainingTransports = activeTransports.withLock { map -> [any ACPTransport] in
            let values = Array(map.values)
            map.removeAll()
            return values
        }
        for transport in remainingTransports {
            await transport.terminate()
        }
    }

    nonisolated func shutdownSynchronously() {
        let transports = activeTransports.withLock { map -> [any ACPTransport] in
            let values = Array(map.values)
            map.removeAll()
            return values
        }
        for transport in transports {
            transport.terminateSynchronously()
        }
    }

    private func acquireClient(
        for key: ACPConnectionKey,
        connectTimeout: Duration
    ) async throws -> (client: ACPClient, wasReused: Bool) {
        if let existing = entries[key] {
            let candidate = existing.client
            if await candidate.isHealthy() {
                if var current = entries[key], current.client === candidate {
                    current.idleEvictionTask?.cancel()
                    current.idleEvictionTask = nil
                    current.inUseCount += 1
                    current.lastUsedAt = .now
                    entries[key] = current
                    return (candidate, true)
                }
            } else {
                await evictClientIfMatching(candidate, for: key)
            }
        }

        let freshClient = try await acquireFreshClient(
            for: key,
            connectTimeout: connectTimeout
        )
        return (freshClient, false)
    }

    private func acquireFreshClient(
        for key: ACPConnectionKey,
        connectTimeout: Duration
    ) async throws -> ACPClient {
        let transport = transportFactory(key)
        let client = ACPClient(transport: transport, clientInfo: clientInfo)
        registerActiveTransport(transport, for: client)

        do {
            _ = try await client.connect(timeout: connectTimeout)
        } catch {
            await disposeClient(client)
            throw error
        }

        while let existing = entries[key] {
            let existingClient = existing.client
            if await existingClient.isHealthy() {
                if var current = entries[key], current.client === existingClient {
                    current.idleEvictionTask?.cancel()
                    current.idleEvictionTask = nil
                    current.inUseCount += 1
                    current.lastUsedAt = .now
                    entries[key] = current
                    await disposeClient(client)
                    return existingClient
                }
                continue
            }
            await evictClientIfMatching(existingClient, for: key)
        }

        let evictedVictims = detachIdleEntriesIfNeededForCapacity(reservingSlotFor: key)
        entries[key] = PooledEntry(
            key: key,
            client: client,
            inUseCount: 1,
            lastUsedAt: .now,
            idleEvictionTask: nil
        )
        for victim in evictedVictims {
            await disposeClient(victim)
        }
        return client
    }

    private func releaseClient(_ client: ACPClient, for key: ACPConnectionKey) {
        guard var entry = entries[key], entry.client === client else {
            return
        }

        entry.inUseCount = max(0, entry.inUseCount - 1)
        entry.lastUsedAt = .now
        entry.idleEvictionTask?.cancel()
        entry.idleEvictionTask = nil

        if entry.inUseCount == 0 {
            let timeout = idleTimeout
            entry.idleEvictionTask = Task { [weak self] in
                do {
                    try await Task.sleep(for: timeout)
                } catch {
                    return
                }
                await self?.evictIfIdle(client: client, for: key)
            }
        }

        entries[key] = entry
    }

    private func handleFailedTurn(
        for client: ACPClient,
        key: ACPConnectionKey,
        error: Error
    ) async {
        if Self.isRecoverableConnectionError(error) {
            await evictClientIfMatching(client, for: key)
            return
        }

        let isHealthy = await client.isHealthy()
        if !isHealthy {
            await evictClientIfMatching(client, for: key)
        } else {
            releaseClient(client, for: key)
        }
    }

    private func evictIfIdle(client: ACPClient, for key: ACPConnectionKey) async {
        guard let entry = entries[key],
              entry.client === client,
              entry.inUseCount == 0 else {
            return
        }
        entries.removeValue(forKey: key)
        entry.idleEvictionTask?.cancel()
        await disposeClient(client)
    }

    private func evictClientIfMatching(_ client: ACPClient, for key: ACPConnectionKey) async {
        if let entry = entries[key], entry.client === client {
            entries.removeValue(forKey: key)
            entry.idleEvictionTask?.cancel()
        }
        await disposeClient(client)
    }

    private func detachIdleEntriesIfNeededForCapacity(reservingSlotFor newKey: ACPConnectionKey) -> [ACPClient] {
        var victims: [ACPClient] = []
        while entries.count >= maxWarmClients {
            let idleCandidate = entries.values
                .filter { $0.key != newKey && $0.inUseCount == 0 }
                .min { lhs, rhs in lhs.lastUsedAt < rhs.lastUsedAt }

            guard let victim = idleCandidate else {
                break
            }

            entries.removeValue(forKey: victim.key)
            victim.idleEvictionTask?.cancel()
            victims.append(victim.client)
        }
        return victims
    }

    private func registerActiveTransport(
        _ transport: any ACPTransport,
        for client: ACPClient
    ) {
        let key = ObjectIdentifier(client)
        activeTransports.withLock { map in
            map[key] = transport
        }
    }

    private func unregisterActiveTransport(for client: ACPClient) {
        let key = ObjectIdentifier(client)
        activeTransports.withLock { map in
            _ = map.removeValue(forKey: key)
        }
    }

    private func disposeClient(_ client: ACPClient) async {
        unregisterActiveTransport(for: client)
        await client.close()
    }

    private static func isRecoverableConnectionError(_ error: Error) -> Bool {
        if error is CancellationError {
            return false
        }
        if let wireError = error as? ACPWireError {
            switch wireError {
            case .processTerminated, .launchFailed:
                return true
            case .cancelled, .timeout, .rpcError, .invalidJSON, .protocolViolation:
                return false
            }
        }
        return true
    }

    private static func formattedAgentLabel(from agentInfo: ACPAgentInfo?) -> String? {
        guard let agentInfo else { return nil }
        let title = agentInfo.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let name = agentInfo.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let primary = !title.isEmpty ? title : name
        guard !primary.isEmpty else { return nil }

        let version = agentInfo.version?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return version.isEmpty ? primary : "\(primary) \(version)"
    }
}
