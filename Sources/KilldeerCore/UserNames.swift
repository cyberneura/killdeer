import Darwin
import Foundation

/// Names for user IDs.
///
/// A lookup can go out to a directory server and wait for it, so it is made
/// away from the interface, and the interface reads only what is already
/// known (`displayName`), never waiting.
public final class UserNames: @unchecked Sendable {
    public static let shared = UserNames()

    private let lock = NSLock()
    private var names: [uid_t: String] = [:]
    /// Being looked up now. Claimed before any work is queued, so a directory
    /// server that hangs holds at most one waiting lookup per user however
    /// many scans ask.
    private var pending: Set<uid_t> = []
    /// When a user with no name yet may be asked about again. A directory
    /// that is briefly unreachable can answer "no such user", so that answer
    /// is not taken as final either.
    private var retryAfter: [uid_t: TimeInterval] = [:]
    private let retryDelay: TimeInterval
    /// One thread at most waits on the directory. Lookups on the shared
    /// pool could take every one of its threads and starve the reads of
    /// `ps` and `nettop` that run there too.
    private let queue = DispatchQueue(label: "UserNames", qos: .utility)

    init(retryDelay: TimeInterval = 300) {
        self.retryDelay = retryDelay
    }

    /// Queues the users for lookup on a background thread and returns at once.
    public func resolveInBackground(_ uids: some Sequence<uid_t>) {
        for uid in claim(uids) {
            queue.async { self.lookUpClaimed(uid) }
        }
    }

    /// Looks the users up on this thread, waiting for the directory. For
    /// tests; the app uses `resolveInBackground`.
    func resolve(_ uids: some Sequence<uid_t>) {
        for uid in claim(uids) { lookUpClaimed(uid) }
    }

    private func claim(_ uids: some Sequence<uid_t>) -> [uid_t] {
        // Read before the lock: a sequence may itself read the cache.
        let wanted = Set(uids)
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        defer { lock.unlock() }
        // Users no longer seen would otherwise stay here for good.
        retryAfter = retryAfter.filter { now < $0.value }
        let claimed = wanted.filter {
            names[$0] == nil && !pending.contains($0) && (retryAfter[$0].map { now >= $0 } ?? true)
        }
        pending.formUnion(claimed)
        return Array(claimed)
    }

    private func lookUpClaimed(_ uid: uid_t) {
        let name = Self.lookUp(uid)
        lock.lock()
        defer { lock.unlock() }
        pending.remove(uid)
        if let name {
            names[uid] = name
            retryAfter[uid] = nil
        } else {
            retryAfter[uid] = ProcessInfo.processInfo.systemUptime + retryDelay
        }
    }

    public func cachedName(for uid: uid_t) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return names[uid]
    }

    /// The name if known, otherwise the number.
    public func displayName(for uid: uid_t) -> String {
        cachedName(for: uid) ?? String(uid)
    }

    private static func lookUp(_ uid: uid_t) -> String? {
        var size = 1024
        while size <= 1 << 20 {
            var entry = passwd()
            var result: UnsafeMutablePointer<passwd>?
            var buffer = [CChar](repeating: 0, count: size)
            // `pw_name` points into the buffer, so it is read while the
            // buffer is certainly alive: past the call alone, the optimiser
            // may free it.
            let (status, name) = buffer.withUnsafeMutableBufferPointer { storage -> (Int32, String?) in
                let status = getpwuid_r(uid, &entry, storage.baseAddress!, storage.count, &result)
                guard status == 0, result != nil, let name = entry.pw_name else { return (status, nil) }
                return (status, String(cString: name))
            }
            guard status == ERANGE else { return name }
            size *= 2
        }
        return nil
    }
}
