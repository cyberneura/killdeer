import Darwin
import Foundation

/// Writes JSON lines off the main actor without waiting indefinitely for a CLI
/// that stopped reading. The queue keeps protocol messages in wire order.
struct AgentInput: Sendable {
    private let handle: FileHandle
    private let queue = DispatchQueue(label: "com.cyberneura.killdeer.agent-input")

    init(_ handle: FileHandle) throws {
        let fd = handle.fileDescriptor
        let flags = fcntl(fd, F_GETFL)
        guard flags != -1, fcntl(fd, F_SETFL, flags | O_NONBLOCK) != -1,
              fcntl(fd, F_SETNOSIGPIPE, 1) != -1 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        self.handle = handle
    }

    func writeLine(_ line: String) async -> Bool {
        await withCheckedContinuation { continuation in
            queue.async {
                let data = Data((line + "\n").utf8)
                continuation.resume(returning: Self.write(data, to: handle.fileDescriptor))
            }
        }
    }

    func close() {
        queue.async { try? handle.close() }
    }

    private static func write(_ data: Data, to fd: Int32) -> Bool {
        guard fd >= 0 else { return false }
        let deadline = ProcessInfo.processInfo.systemUptime + 2
        return data.withUnsafeBytes { buffer in
            guard let base = buffer.baseAddress else { return true }
            var offset = 0
            while offset < buffer.count, ProcessInfo.processInfo.systemUptime < deadline {
                let count = Darwin.write(fd, base.advanced(by: offset), buffer.count - offset)
                if count > 0 {
                    offset += count
                } else if count < 0, errno == EINTR {
                    continue
                } else if count < 0, errno == EAGAIN {
                    var ready = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                    let result = Darwin.poll(&ready, 1, 100)
                    if result < 0, errno != EINTR { return false }
                    if ready.revents & Int16(POLLERR | POLLHUP | POLLNVAL) != 0 { return false }
                } else {
                    return false
                }
            }
            return offset == buffer.count
        }
    }
}
