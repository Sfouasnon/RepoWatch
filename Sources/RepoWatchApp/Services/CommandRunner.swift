import Foundation

struct CommandResult: Sendable {
    let exitCode: Int32
    let stdout: String
    let stderr: String
    let timedOut: Bool

    var succeeded: Bool { exitCode == 0 && !timedOut }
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
        await Task.detached(priority: .utility) {
            let process = Process()
            let outputPipe = Pipe()
            let errorPipe = Pipe()

            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            process.arguments = [command] + arguments
            process.standardOutput = outputPipe
            process.standardError = errorPipe
            process.standardInput = FileHandle.nullDevice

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
            } catch {
                return CommandResult(
                    exitCode: -1,
                    stdout: "",
                    stderr: error.localizedDescription,
                    timedOut: false
                )
            }

            let deadline = Date().addingTimeInterval(timeout)
            while process.isRunning && Date() < deadline {
                try? await Task.sleep(for: .milliseconds(50))
            }

            let timedOut = process.isRunning
            if timedOut {
                process.terminate()
                try? await Task.sleep(for: .milliseconds(100))
                if process.isRunning {
                    process.interrupt()
                }
            }

            let stdoutData = outputPipe.fileHandleForReading.readDataToEndOfFile()
            let stderrData = errorPipe.fileHandleForReading.readDataToEndOfFile()

            return CommandResult(
                exitCode: timedOut ? -2 : process.terminationStatus,
                stdout: String(data: stdoutData, encoding: .utf8) ?? "",
                stderr: String(data: stderrData, encoding: .utf8) ?? "",
                timedOut: timedOut
            )
        }.value
    }

    func isAvailable(_ command: String) async -> Bool {
        let result = await run("which", arguments: [command], timeout: 5)
        return result.succeeded && !result.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
