import Foundation

/// The hash of the last clipboard value that crossed the hub, in either direction, for `window` seconds.
/// A copy of that same value does not go out again in that time. Without this, two Macs on one Apple ID loop:
/// Universal Clipboard writes each value LiteBridge delivered back onto the sender, seconds or minutes later,
/// and the sender sends it again. The window lets a value go out again once a peer that was asleep may need it.
public struct LastSyncedClip: Sendable {
    public let window: TimeInterval
    private var last: (hash: String, at: Date)?

    public init(window: TimeInterval = 600) {
        self.window = window
    }

    public mutating func note(_ hash: String, at now: Date = Date()) {
        last = (hash, now)
    }

    public mutating func forget() {
        last = nil
    }

    public func isSame(_ hash: String, at now: Date = Date()) -> Bool {
        guard let last else { return false }
        return last.hash == hash && now.timeIntervalSince(last.at) < window
    }
}
