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
    /// The rule: a switch macOS makes on its own is undone. That covers any
    /// switch to a Bluetooth input, and a switch to a device that just connected.
    /// Bluetooth is judged by kind rather than by arrival because AirPods stay in
    /// the Mac's device list while they are with another device: when automatic
    /// switching brings them back, nothing "connects", the default just changes.
    /// Any other switch is the user's own choice, made in Sound settings or
    /// Control Center, and becomes the new pinned device when `learnManualChanges`
    /// is on. To use a Bluetooth mic on purpose, pick it in the app's menu.
    ///
    /// - Parameters:
    ///   - pinnedUID: the device to keep, or nil if none is pinned yet.
    ///   - pinnedPresent: whether that device is connected right now.
    ///   - defaultUID: the current default input, or nil if there is none.
    ///   - defaultJustArrived: whether the current default connected moments ago.
    ///   - defaultIsBluetooth: whether the current default is a Bluetooth device.
    ///   - paused: the user paused the app.
    ///   - learnManualChanges: adopt manual switches instead of undoing them.
    ///   - enforce: always restore (used once at launch, when there is no history).
    public static func decide(
        pinnedUID: String?,
        pinnedPresent: Bool,
        defaultUID: String?,
        defaultJustArrived: Bool,
        defaultIsBluetooth: Bool,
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
        if defaultJustArrived || defaultIsBluetooth || enforce || !learnManualChanges { return .restorePinned }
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
