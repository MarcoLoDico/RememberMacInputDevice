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
    /// The rules:
    /// - A switch to a device that just connected is undone.
    /// - A switch to a device that is not wired (Bluetooth, an iPhone mic over
    ///   Continuity, AirPlay, virtual and aggregate devices) is undone. macOS and
    ///   other apps make these switches on their own, and some of these devices
    ///   stay in the device list while they are away (AirPods with an iPhone),
    ///   so a switch to them cannot be told apart from a manual one.
    /// - A switch to a wired or built-in device that was already connected is the
    ///   user's own choice and becomes the pinned device when `learnManualChanges`
    ///   is on.
    /// - When the pinned device itself is Bluetooth, the app stays hands-off:
    ///   it may be listed while it is with another device, so forcing it could
    ///   pull it back from that device, and a switch away from it may only be
    ///   macOS falling back after it left.
    ///
    /// - Parameters:
    ///   - pinnedUID: the device to keep, or nil if none is pinned yet.
    ///   - pinnedPresent: whether that device is in the device list right now.
    ///   - pinnedIsBluetooth: whether that device is Bluetooth.
    ///   - defaultUID: the current default input, or nil if there is none.
    ///   - defaultJustArrived: whether the current default connected moments ago.
    ///   - defaultIsWired: whether the current default is built in or connected by cable.
    ///   - paused: the user paused the app.
    ///   - learnManualChanges: adopt manual switches instead of undoing them.
    ///   - enforce: always restore (at launch, after unpausing, after a cooldown).
    public static func decide(
        pinnedUID: String?,
        pinnedPresent: Bool,
        pinnedIsBluetooth: Bool,
        defaultUID: String?,
        defaultJustArrived: Bool,
        defaultIsWired: Bool,
        paused: Bool,
        learnManualChanges: Bool,
        enforce: Bool
    ) -> PinAction {
        guard !paused, let pinnedUID, pinnedPresent, !pinnedIsBluetooth else {
            // Paused, nothing pinned, the pinned device is unplugged, or it is
            // Bluetooth. When it is unplugged macOS falls back to some other
            // input, and that fallback is not a choice the user made, so it is
            // not adopted either.
            return .none
        }
        guard let defaultUID else { return .restorePinned }
        if defaultUID == pinnedUID { return .none }
        if defaultJustArrived || !defaultIsWired || enforce || !learnManualChanges { return .restorePinned }
        return .adoptDefault
    }

    /// The device to pin when nothing is pinned yet: the Mac's own microphone,
    /// else another wired one. Never a Bluetooth or virtual device, which would
    /// make the app force exactly what it exists to prevent.
    public static func initialChoice<D>(
        _ devices: [D], isBuiltIn: (D) -> Bool, isWired: (D) -> Bool
    ) -> D? {
        devices.first(where: isBuiltIn) ?? devices.first(where: isWired)
    }
}

/// Remembers which devices connected recently, by UID.
public struct ArrivalTracker: Sendable {
    private var known: Set<String>?
    private var arrivals: [String: Date] = [:]
    /// How long after connecting a device still counts as "just arrived".
    /// Devices can take a few seconds between appearing and macOS switching to them.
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

/// Stops a tug-of-war with another app that keeps setting the input.
///
/// Each switch back is allowed until `limit` of them happen within `window`;
/// then switching back stops for `cooldown`.
public struct RestoreLimiter: Sendable {
    public let limit: Int
    public let window: TimeInterval
    public let cooldown: TimeInterval
    private var recent: [Date] = []
    public private(set) var blockedUntil: Date?

    public init(limit: Int = 5, window: TimeInterval = 10, cooldown: TimeInterval = 60) {
        self.limit = limit
        self.window = window
        self.cooldown = cooldown
    }

    /// Whether a switch back may happen now; records it if so.
    public mutating func allow(now: Date) -> Bool {
        if let blockedUntil {
            if now < blockedUntil { return false }
            reset()
        }
        recent = recent.filter { now.timeIntervalSince($0) < window }
        if recent.count >= limit {
            blockedUntil = now.addingTimeInterval(cooldown)
            return false
        }
        recent.append(now)
        return true
    }

    public func isBlocked(now: Date) -> Bool {
        blockedUntil.map { now < $0 } ?? false
    }

    public mutating func reset() {
        recent = []
        blockedUntil = nil
    }
}

/// Spotting an app that records from a Bluetooth mic directly, bypassing the
/// Mac's input setting (Discord, Zoom or Meet with their own mic choice).
public enum DirectUse {
    /// Whether to warn that `device` is recording outside the Mac's input setting.
    /// No warning while paused or when a Bluetooth mic was chosen on purpose.
    public static func shouldWarn(
        deviceIsBluetooth: Bool,
        deviceIsPinned: Bool,
        deviceIsRecording: Bool,
        pinnedIsBluetooth: Bool,
        paused: Bool
    ) -> Bool {
        deviceIsBluetooth && deviceIsRecording && !deviceIsPinned && !pinnedIsBluetooth && !paused
    }

    /// The app a recording process belongs to, from its bundle ID.
    ///
    /// Recording often happens in a helper (`com.hnc.Discord.helper.Renderer`),
    /// so this finds the app whose bundle ID is the longest prefix of it.
    /// - Parameter apps: bundle ID and name of each running regular app.
    public static func appName(forBundleID bundleID: String, among apps: [(bundleID: String, name: String)]) -> String? {
        apps
            .filter { bundleID == $0.bundleID || bundleID.hasPrefix($0.bundleID + ".") }
            .max { $0.bundleID.count < $1.bundleID.count }?
            .name
    }
}
