import Synchronization

/// True for the first caller of `claim()` only. Used to settle races between a task and a timer.
final class Once: Sendable {
    private let claimed = Mutex(false)

    func claim() -> Bool {
        claimed.withLock { flag in
            defer { flag = true }
            return !flag
        }
    }
}
