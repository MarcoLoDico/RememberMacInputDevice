import Foundation

/// What to do after the default input device or the device list changed.
public enum PinAction: Equatable, Sendable {
    /// Leave everything as it is.
    case none
    /// Set the default input back to the pinned device.
    case restorePinned
    /// The user changed the input themselves: make the new default the pinned device.
    case adoptDefault
}

public enum PinPolicy {
    /// Decides how to react to the current state.
    ///
    /// The rule: a device that macOS switches to because it just connected
    /// (AirPods, a Bluetooth headset) is undone. A switch to a device that was
    /// already connected is the user's own choice, made in Sound settings or
    /// Control Center, and becomes the new pinned device when `learnManualChanges`
    /// is on.
    ///
    /// - Parameters:
    ///   - pinnedUID: the device to keep, or nil if none is pinned yet.
    ///   - pinnedPresent: whether that device is connected right now.
    ///   - defaultUID: the current default input, or nil if there is none.
    ///   - defaultJustArrived: whether the current default connected moments ago.
    ///   - paused: the user paused the app.
    ///   - learnManualChanges: adopt manual switches instead of undoing them.
    ///   - enforce: always restore (used once at launch, when there is no history).
    public static func decide(
        pinnedUID: String?,
        pinnedPresent: Bool,
        defaultUID: String?,
        defaultJustArrived: Bool,
        paused: Bool,
        learnManualChanges: Bool,
        enforce: Bool
    ) -> PinAction {
        guard !paused, let pinnedUID, pinnedPresent else {
            // Paused, nothing pinned, or the pinned device is unplugged. In the
            // last case macOS falls back to some other input, and that fallback
            // is not a choice the user made, so it is not adopted either.
            return .none
        }
        guard let defaultUID else { return .restorePinned }
        if defaultUID == pinnedUID { return .none }
        if defaultJustArrived || enforce || !learnManualChanges { return .restorePinned }
        return .adoptDefault
    }
}

/// Remembers which devices connected recently, by UID.
public struct ArrivalTracker: Sendable {
    private var known: Set<String>?
    private var arrivals: [String: Date] = [:]
    /// How long after connecting a device still counts as "just arrived".
    /// Bluetooth devices can take a few seconds between appearing and macOS
    /// switching to them.
    public let window: TimeInterval

    public init(window: TimeInterval = 10) {
        self.window = window
    }

    /// Records the devices connected now. The first call only sets the baseline:
    /// devices already there when the app starts did not "arrive".
    public mutating func update(current: Set<String>, now: Date) {
        if let known {
            for uid in current.subtracting(known) { arrivals[uid] = now }
        }
        known = current
        arrivals = arrivals.filter { now.timeIntervalSince($0.value) < window }
    }

    public func justArrived(_ uid: String, now: Date) -> Bool {
        guard let at = arrivals[uid] else { return false }
        return now.timeIntervalSince(at) < window
    }
}
