import Foundation

/// Coalesces rapid volume changes into network sends with latest-wins
/// semantics: at most one request in flight plus one queued target. A long
/// key-hold produces a continuous HUD ramp but only a handful of HTTP calls,
/// and the final value is always delivered.
@MainActor
final class VolumeDebouncer {
    private let send: (Int) async -> Void
    private let delay: Duration

    private var pending: Int?
    private var inFlight = false
    private var debounceTask: Task<Void, Never>?

    /// True when there is no queued or in-flight send, i.e. no user change is
    /// racing. Background reconciliation checks this before overwriting state.
    var isIdle: Bool { pending == nil && !inFlight }

    init(delay: Duration = .milliseconds(90), send: @escaping (Int) async -> Void) {
        self.delay = delay
        self.send = send
    }

    /// Request that `value` be sent. Replaces any not-yet-sent target.
    func set(_ value: Int) {
        pending = value
        debounceTask?.cancel()
        debounceTask = Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: self.delay)
            guard !Task.isCancelled else { return }
            await self.flush()
        }
    }

    /// Drain the pending value(s). If a send is already running this returns
    /// immediately — the running loop will pick up the newest pending value.
    func flush() async {
        guard !inFlight else { return }
        while let value = pending {
            pending = nil
            inFlight = true
            await send(value)
            inFlight = false
        }
    }
}
