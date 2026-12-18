import Foundation

public struct GitCommandResult: Sendable {
    public let bytes: Data
    public var stdout: String { String(decoding: bytes, as: UTF8.self) }
    public let stderr: String
    public let exitCode: Int32

    public var succeeded: Bool {
        exitCode == 0
    }
}

public final class GitCommandRunner: Sendable {
    public let gitExecutablePath: String

    public init(gitExecutablePath: String? = nil) {
        if let provided = gitExecutablePath {
            self.gitExecutablePath = provided
        } else {
            self.gitExecutablePath = Self.detectGitExecutable()
        }
    }

    public static func detectGitExecutable() -> String {
        #if arch(arm64)
        let candidates = [
            "/opt/homebrew/bin/git",
            "/usr/local/bin/git",
            "/usr/bin/git"
        ]
        #else
        let candidates = [
            "/usr/local/bin/git",
            "/opt/homebrew/bin/git",
            "/usr/bin/git"
        ]
        #endif
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            return path
        }
        return "/usr/bin/git"
    }

    /// Executes a git subcommand asynchronously without risking pipe buffer deadlocks.
    public func run(
        arguments: [String],
        in directory: String,
        stdinData: Data? = nil,
        timeoutSeconds: TimeInterval = 30
    ) async throws -> GitCommandResult {
        try Task.checkCancellation()
        guard FileManager.default.isExecutableFile(atPath: gitExecutablePath) else {
            throw GitError.gitNotFound
        }

        let execPath = self.gitExecutablePath
        let fullArgs = [
            "-c", "core.quotepath=false",
            "-c", "color.ui=false"
        ] + arguments

        return try await withCheckedThrowingContinuation { continuation in
            let workQueue = DispatchQueue.global(qos: .userInitiated)
            workQueue.async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: execPath)
                process.arguments = fullArgs
                process.currentDirectoryURL = URL(fileURLWithPath: directory)

                var env = ProcessInfo.processInfo.environment
                env["GIT_TERMINAL_PROMPT"] = "0"
                env["LC_MESSAGES"] = "C"
                if env["LANG"] == nil {
                    env["LANG"] = "en_US.UTF-8"
                }
                // Ensure common Apple Silicon & Intel Homebrew / usr/local paths exist for credential helpers, gpg, or LFS
                let existingPath = env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
                let extraPaths = [
                    "/opt/homebrew/bin",
                    "/opt/homebrew/sbin",
                    "/usr/local/bin",
                    "/usr/local/sbin",
                    "/usr/bin",
                    "/bin"
                ]
                let mergedPath = (extraPaths + existingPath.split(separator: ":").map(String.init))
                    .reduce(into: [String]()) { acc, item in
                        if !acc.contains(item) { acc.append(item) }
                    }
                    .joined(separator: ":")
                env["PATH"] = mergedPath
                process.environment = env

                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                process.standardOutput = stdoutPipe
                process.standardError = stderrPipe

                let stdinPipe = Pipe()
                process.standardInput = stdinPipe

                do {
                    try process.run()
                } catch {
                    continuation.resume(throwing: GitError.commandFailed(
                        command: "git \(arguments.joined(separator: " "))",
                        exitCode: -1,
                        stderr: error.localizedDescription
                    ))
                    return
                }

                // Write stdin (if provided) on a separate queue and always close EOF
                let ioGroup = DispatchGroup()
                ioGroup.enter()
                DispatchQueue.global(qos: .userInitiated).async {
                    defer {
                        try? stdinPipe.fileHandleForWriting.close()
                        ioGroup.leave()
                    }
                    if let data = stdinData, !data.isEmpty {
                        stdinPipe.fileHandleForWriting.write(data)
                    }
                }

                // Drain stdout and stderr concurrently to avoid pipe deadlocks on large outputs
                final class Box: @unchecked Sendable {
                    var stdoutData = Data()
                    var stderrData = Data()
                }
                let box = Box()
                // Drain even on overflow so a full pipe cannot block process exit.
                @Sendable func drain(_ handle: FileHandle) -> Data {
                    var result = Data()
                    while true {
                        let chunk = handle.readData(ofLength: 65536)
                        if chunk.isEmpty { return result }
                        if result.count <= 16_777_216 { result.append(chunk) }
                    }
                }

                ioGroup.enter()
                DispatchQueue.global(qos: .userInitiated).async {
                    box.stdoutData = drain(stdoutPipe.fileHandleForReading)
                    ioGroup.leave()
                }

                ioGroup.enter()
                DispatchQueue.global(qos: .userInitiated).async {
                    box.stderrData = drain(stderrPipe.fileHandleForReading)
                    ioGroup.leave()
                }

                // Timeout watchdog
                let didTimeoutLock = NSLock()
                var didTimeout = false
                let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
                timer.schedule(deadline: .now() + timeoutSeconds)
                timer.setEventHandler {
                    didTimeoutLock.lock()
                    didTimeout = true
                    didTimeoutLock.unlock()
                    if process.isRunning {
                        process.terminate()
                    }
                }
                timer.resume()

                process.waitUntilExit()
                timer.cancel()
                ioGroup.wait()

                didTimeoutLock.lock()
                let timedOut = didTimeout
                didTimeoutLock.unlock()

                if timedOut {
                    continuation.resume(throwing: GitError.timedOut(
                        command: "git \(arguments.prefix(3).joined(separator: " "))"
                    ))
                    return
                }

                guard max(box.stdoutData.count, box.stderrData.count) <= 16_777_216 else {
                    continuation.resume(throwing: GitError.commandFailed(command: "git", exitCode: -1, stderr: "Git 输出超过 16 MiB，请缩小查询范围"))
                    return
                }
                let stderr = String(decoding: box.stderrData, as: UTF8.self)
                continuation.resume(returning: GitCommandResult(
                    bytes: box.stdoutData,
                    stderr: stderr,
                    exitCode: process.terminationStatus
                ))
            }
        }
    }

    /// Runs a git command and throws `GitError.commandFailed` if exitCode != 0.
    @discardableResult
    public func runChecked(
        arguments: [String],
        in directory: String,
        stdinData: Data? = nil,
        timeoutSeconds: TimeInterval = 30
    ) async throws -> String {
        let result = try await run(
            arguments: arguments,
            in: directory,
            stdinData: stdinData,
            timeoutSeconds: timeoutSeconds
        )
        guard result.succeeded else {
            throw GitError.commandFailed(
                command: "git \(arguments.prefix(4).joined(separator: " "))",
                exitCode: result.exitCode,
                stderr: result.stderr.isEmpty ? result.stdout : result.stderr
            )
        }
        return result.stdout
    }
}
