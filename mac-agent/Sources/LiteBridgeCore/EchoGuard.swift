import Foundation

/// Remembers hashes of clipboard values that came from the other device, so the
/// local clipboard watcher does not send them straight back.
public struct EchoGuard: Sendable {
    public let window: TimeInterval
    private var received: [String: Date] = [:]

    public init(window: TimeInterval = 3) {
        self.window = window
    }

    public mutating func noteReceived(_ hash: String, at now: Date = Date()) {
        received = received.filter { now.timeIntervalSince($0.value) < window }
        received[hash] = now
    }

    public mutating func isEcho(_ hash: String, at now: Date = Date()) -> Bool {
        received = received.filter { now.timeIntervalSince($0.value) < window }
        return received[hash] != nil
    }
}
