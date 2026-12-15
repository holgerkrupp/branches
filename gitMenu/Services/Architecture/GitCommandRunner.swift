#if os(macOS)
import Foundation

nonisolated public struct GitCommandError: LocalizedError, Equatable, Sendable {
    public let command: String
    public let message: String

    public var errorDescription: String? {
        "Git command failed (\(command)): \(message)"
    }
}

/// Cancellable, off-main-thread Git invocation used by the read-only features.
nonisolated public struct GitCommandRunner: Sendable {
    /// `/usr/bin/git` is an `xcrun` shim that refuses to run inside the app sandbox,
    /// so prefer a real binary.
    public static let executablePath: String = [
        "/Applications/Xcode.app/Contents/Developer/usr/bin/git",
        "/Library/Developer/CommandLineTools/usr/bin/git"
    ].first(where: FileManager.default.isExecutableFile(atPath:)) ?? "/usr/bin/git"

    public init() {}

    public func data(_ arguments: [String], in directory: URL, input: Data? = nil) async throws -> Data {
        try Task.checkCancellation()
        let box = ProcessBox()

        let result: Data = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    continuation.resume(with: Result { try Self.execute(arguments, in: directory, input: input, box: box) })
                }
            }
        } onCancel: {
            box.cancel()
        }

        try Task.checkCancellation()
        return result
    }

    public func string(_ arguments: [String], in directory: URL) async throws -> String {
        String(decoding: try await data(arguments, in: directory), as: UTF8.self)
    }

    private static func execute(_ arguments: [String], in directory: URL, input: Data?, box: ProcessBox) throws -> Data {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = ["-C", directory.path, "-c", "core.fsmonitor=false"] + arguments
        process.environment = ProcessInfo.processInfo.environment.merging(
            ["GIT_TERMINAL_PROMPT": "0", "GIT_OPTIONAL_LOCKS": "0"]
        ) { _, new in new }

        let output = Pipe()
        let errors = Pipe()
        let inputPipe = Pipe()
        process.standardOutput = output
        process.standardError = errors
        process.standardInput = inputPipe

        guard try box.launch(process) else { throw CancellationError() }

        // Both pipes must be drained while Git runs, or large output deadlocks.
        let group = DispatchGroup()
        let errorData = DataBox()
        DispatchQueue.global(qos: .userInitiated).async(group: group) {
            errorData.value = errors.fileHandleForReading.readDataToEndOfFile()
        }
        DispatchQueue.global(qos: .userInitiated).async(group: group) {
            if let input { try? inputPipe.fileHandleForWriting.write(contentsOf: input) }
            try? inputPipe.fileHandleForWriting.close()
        }

        let result = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        group.wait()

        guard process.terminationStatus == 0 else {
            throw GitCommandError(
                command: arguments.joined(separator: " "),
                message: String(decoding: errorData.value, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }
        return result
    }
}

nonisolated private final class ProcessBox: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var isCancelled = false

    func launch(_ process: Process) throws -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !isCancelled else { return false }
        try process.run()
        self.process = process
        return true
    }

    func cancel() {
        lock.lock()
        defer { lock.unlock() }
        isCancelled = true
        if let process, process.isRunning { process.terminate() }
    }
}

nonisolated private final class DataBox: @unchecked Sendable {
    var value = Data()
}
#endif
