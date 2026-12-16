import Darwin
import Foundation
import Testing
@testable import VoicePi

struct ACPProcessTransportTests {
    @Test
    func stdioTransportScrubsNestedAgentEnvironmentVariablesBeforeLaunch() async throws {
        let pythonPath = "/usr/bin/python3"
        guard FileManager.default.isExecutableFile(atPath: pythonPath) else { return }

        let script = #"""
import json, os, sys
payload = {
    "claudecode": os.environ.get("CLAUDECODE"),
    "claude_session": os.environ.get("CLAUDE_CODE_SESSION_ID"),
    "electron_node": os.environ.get("ELECTRON_RUN_AS_NODE"),
    "kept": os.environ.get("VOICEPI_KEEP_ENV"),
}
sys.stdout.write(json.dumps(payload) + "\n")
sys.stdout.flush()
"""#

        var env = ProcessInfo.processInfo.environment
        env["CLAUDECODE"] = "1"
        env["CLAUDE_CODE_SESSION_ID"] = "nested-session"
        env["ELECTRON_RUN_AS_NODE"] = "1"
        env["VOICEPI_KEEP_ENV"] = "preserved"

        let transport = ACPStdioProcessTransport(
            executablePath: pythonPath,
            arguments: ["-u", "-c", script],
            workingDirectory: NSTemporaryDirectory(),
            environment: env
        )

        try await transport.start()
        defer { transport.terminateSynchronously() }

        var firstLine: Data?
        for try await line in transport.incomingLines {
            firstLine = line
            break
        }

        let lineData = try #require(firstLine)
        let payload = try #require(
            try JSONSerialization.jsonObject(with: lineData) as? [String: Any]
        )
        #expect(payload["claudecode"] is NSNull)
        #expect(payload["claude_session"] is NSNull)
        #expect(payload["electron_node"] is NSNull)
        #expect((payload["kept"] as? String) == "preserved")
    }

    @Test
    func stdioTransportIsolatesChildProcessGroupAndTerminatesGrandchildren() async throws {
        let pythonPath = "/usr/bin/python3"
        guard FileManager.default.isExecutableFile(atPath: pythonPath) else { return }

        let script = #"""
import json, os, subprocess, sys
grandchild = subprocess.Popen(["/bin/sleep", "30"])
sys.stdout.write(json.dumps({
    "pid": os.getpid(),
    "pgid": os.getpgrp(),
    "grandchildPid": grandchild.pid,
    "cwd": os.getcwd(),
}) + "\n")
sys.stdout.flush()
sys.stdin.read()
"""#

        let tempDir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("voicepi-acp-pgid-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let transport = ACPStdioProcessTransport(
            executablePath: pythonPath,
            arguments: ["-u", "-c", script],
            workingDirectory: tempDir.path
        )

        try await transport.start()

        var grandchildPID: pid_t = 0
        defer {
            transport.terminateSynchronously()
            if grandchildPID > 0 {
                _ = Darwin.kill(grandchildPID, SIGKILL)
            }
        }

        var firstLine: Data?
        for try await line in transport.incomingLines {
            firstLine = line
            break
        }

        let lineData = try #require(firstLine)
        let payload = try #require(
            try JSONSerialization.jsonObject(with: lineData) as? [String: Any]
        )
        let childPID = try #require((payload["pid"] as? Int).map(pid_t.init))
        let childPGID = try #require((payload["pgid"] as? Int).map(pid_t.init))
        grandchildPID = try #require((payload["grandchildPid"] as? Int).map(pid_t.init))
        let reportedCWD = try #require(payload["cwd"] as? String)

        #expect(childPGID == childPID)
        #expect(childPGID != getpgrp())
        #expect(URL(fileURLWithPath: reportedCWD).resolvingSymlinksInPath().path == tempDir.resolvingSymlinksInPath().path)
        #expect(Darwin.kill(grandchildPID, 0) == 0)

        await transport.terminate()

        var grandchildExited = false
        for _ in 0..<40 {
            if Darwin.kill(grandchildPID, 0) == -1 && errno == ESRCH {
                grandchildExited = true
                break
            }
            try await Task.sleep(for: .milliseconds(25))
        }

        #expect(grandchildExited)
        #expect(await transport.isAlive() == false)
    }

    @Test
    func stdioTransportKillsTermIgnoringGrandchildEvenAfterDirectChildExits() async throws {
        let pythonPath = "/usr/bin/python3"
        guard FileManager.default.isExecutableFile(atPath: pythonPath) else { return }

        let grandchildScript = #"""
import signal, time
signal.signal(signal.SIGTERM, signal.SIG_IGN)
time.sleep(30)
"""#
        let script = #"""
import json, os, subprocess, sys
grandchild = subprocess.Popen([sys.executable, "-c", sys.argv[1]])
sys.stdout.write(json.dumps({
    "pid": os.getpid(),
    "pgid": os.getpgrp(),
    "grandchildPid": grandchild.pid,
}) + "\n")
sys.stdout.flush()
sys.stdin.read()
"""#

        let transport = ACPStdioProcessTransport(
            executablePath: pythonPath,
            arguments: ["-u", "-c", script, grandchildScript],
            workingDirectory: NSTemporaryDirectory()
        )

        try await transport.start()

        var grandchildPID: pid_t = 0
        defer {
            transport.terminateSynchronously()
            if grandchildPID > 0 {
                _ = Darwin.kill(grandchildPID, SIGKILL)
            }
        }

        var firstLine: Data?
        for try await line in transport.incomingLines {
            firstLine = line
            break
        }

        let lineData = try #require(firstLine)
        let payload = try #require(
            try JSONSerialization.jsonObject(with: lineData) as? [String: Any]
        )
        grandchildPID = try #require((payload["grandchildPid"] as? Int).map(pid_t.init))

        // Give grandchild a brief moment to install its SIGTERM handler before terminating.
        try await Task.sleep(for: .milliseconds(80))
        #expect(Darwin.kill(grandchildPID, 0) == 0)

        await transport.terminate()

        var grandchildExited = false
        for _ in 0..<40 {
            if Darwin.kill(grandchildPID, 0) == -1 && errno == ESRCH {
                grandchildExited = true
                break
            }
            try await Task.sleep(for: .milliseconds(25))
        }

        #expect(grandchildExited)
    }
}
