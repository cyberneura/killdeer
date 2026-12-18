import Darwin
import Foundation

enum ExternalCommand {
    private final class Output: @unchecked Sendable {
        var data: Data?
    }

    /// The standard output of a command that exited with status 0, or nil.
    ///
    /// The deadline holds whatever the command does. The output is read on
    /// another thread and the exit is waited for with the same deadline, so
    /// a kill that security software refuses, or a descendant still holding
    /// the pipe, cannot keep the caller waiting. A setuid tool started here
    /// keeps this user as its real user, so the kill is normally allowed.
    static func output(
        of executable: String, arguments: [String], environment: [String: String]? = nil,
        timeout: TimeInterval
    ) -> Data? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        if let environment { process.environment = environment }
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return nil
        }
        let deadline = DispatchTime.now() + timeout
        let output = Output()
        let reading = DispatchGroup()
        let handle = pipe.fileHandleForReading
        DispatchQueue.global().async(group: reading) {
            // The throwing read: `readDataToEndOfFile` raises an Objective-C
            // exception on a read error, which Swift cannot catch.
            output.data = try? handle.readToEnd() ?? Data()
        }
        var finished = reading.wait(timeout: deadline) == .success
        while finished, process.isRunning {
            guard DispatchTime.now() < deadline else {
                finished = false
                break
            }
            usleep(5_000)
        }
        guard finished else {
            if process.isRunning { Darwin.kill(process.processIdentifier, SIGKILL) }
            return nil
        }
        guard process.terminationReason == .exit, process.terminationStatus == 0 else { return nil }
        return output.data
    }
}
