import Foundation
import Darwin

struct CommandResult: Sendable {
    let exitCode: Int32
    let stdout: String
    let stderr: String
    let timedOut: Bool
    let cancelled: Bool

    var succeeded: Bool { exitCode == 0 && !timedOut && !cancelled }

    init(exitCode: Int32, stdout: String, stderr: String, timedOut: Bool, cancelled: Bool = false) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
        self.timedOut = timedOut
        self.cancelled = cancelled
    }
}

private final class CommandOutputBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    private let limit = 4 * 1024 * 1024

    func append(_ value: Data) {
        guard !value.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        if data.count < limit {
            data.append(value.prefix(limit - data.count))
        }
    }

    func string() -> String {
        lock.lock()
        defer { lock.unlock() }
        return String(data: data, encoding: .utf8) ?? ""
    }
}

private final class CommandProcessControl: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var cancelled = false

    func attach(_ process: Process) {
        lock.lock()
        self.process = process
        let shouldCancel = cancelled
        lock.unlock()
        if shouldCancel { process.terminate() }
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let process = process
        lock.unlock()
        if process?.isRunning == true { process?.terminate() }
    }

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }
}

private func waitForPipeReaders(_ group: DispatchGroup) {
    _ = group.wait(timeout: .now() + 2)
}

struct CommandRunner: Sendable {
    private var defaultPath: String {
        [
            "/opt/homebrew/bin",
            "/usr/local/bin",
            NSHomeDirectory() + "/.npm-global/bin",
            "/usr/bin",
            "/bin",
            "/usr/sbin",
            "/sbin"
        ].joined(separator: ":")
    }

    func run(
        _ command: String,
        arguments: [String] = [],
        in directory: String? = nil,
        timeout: TimeInterval = 30
    ) async -> CommandResult {
        let control = CommandProcessControl()
        return await withTaskCancellationHandler {
            await Task.detached(priority: .utility) {
            let process = Process()
            let outputPipe = Pipe()
            let errorPipe = Pipe()

            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            process.arguments = [command] + arguments
            process.standardOutput = outputPipe
            process.standardError = errorPipe
            process.standardInput = FileHandle.nullDevice
            let stdoutBuffer = CommandOutputBuffer()
            let stderrBuffer = CommandOutputBuffer()

            if let directory {
                process.currentDirectoryURL = URL(fileURLWithPath: directory)
            }

            var environment = ProcessInfo.processInfo.environment
            let inheritedPath = environment["PATH"] ?? ""
            environment["PATH"] = inheritedPath.isEmpty
                ? defaultPath
                : defaultPath + ":" + inheritedPath
            environment["NO_COLOR"] = "1"
            environment["CI"] = "1"
            process.environment = environment

            do {
                try process.run()
                control.attach(process)
            } catch {
                return CommandResult(
                    exitCode: -1,
                    stdout: "",
                    stderr: error.localizedDescription,
                    timedOut: false,
                    cancelled: false
                )
            }

            let readers = DispatchGroup()
            readers.enter()
            DispatchQueue.global(qos: .utility).async {
                stdoutBuffer.append(outputPipe.fileHandleForReading.readDataToEndOfFile())
                readers.leave()
            }
            readers.enter()
            DispatchQueue.global(qos: .utility).async {
                stderrBuffer.append(errorPipe.fileHandleForReading.readDataToEndOfFile())
                readers.leave()
            }

            let deadline = Date().addingTimeInterval(timeout)
            while process.isRunning && Date() < deadline && !control.isCancelled {
                try? await Task.sleep(for: .milliseconds(50))
            }

            let cancelled = control.isCancelled
            let timedOut = process.isRunning && !cancelled && Date() >= deadline
            if timedOut || cancelled {
                process.terminate()
                let terminationDeadline = Date().addingTimeInterval(1)
                while process.isRunning && Date() < terminationDeadline {
                    try? await Task.sleep(for: .milliseconds(25))
                }
                if process.isRunning {
                    process.interrupt()
                    try? await Task.sleep(for: .milliseconds(100))
                }
                if process.isRunning {
                    Darwin.kill(process.processIdentifier, SIGKILL)
                }
            }

            waitForPipeReaders(readers)

            return CommandResult(
                exitCode: cancelled ? -3 : (timedOut ? -2 : process.terminationStatus),
                stdout: stdoutBuffer.string(),
                stderr: stderrBuffer.string(),
                timedOut: timedOut,
                cancelled: cancelled
            )
            }.value
        } onCancel: {
            control.cancel()
        }
    }

    func isAvailable(_ command: String) async -> Bool {
        let result = await run("which", arguments: [command], timeout: 5)
        return result.succeeded && !result.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
