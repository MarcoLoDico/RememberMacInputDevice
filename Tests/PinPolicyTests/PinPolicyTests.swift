import Foundation
import Testing
@testable import PinPolicy

// Defaults describe the usual case: the Mac mic is pinned and connected, and the
// input just moved to a wired device that was already connected.
private func decide(
    pinned: String? = "mac",
    pinnedPresent: Bool = true,
    pinnedBluetooth: Bool = false,
    current: String? = "usb",
    justArrived: Bool = false,
    wired: Bool = true,
    paused: Bool = false,
    learn: Bool = true,
    enforce: Bool = false
) -> PinAction {
    PinPolicy.decide(
        pinnedUID: pinned, pinnedPresent: pinnedPresent, pinnedIsBluetooth: pinnedBluetooth,
        defaultUID: current, defaultJustArrived: justArrived, defaultIsWired: wired,
        paused: paused, learnManualChanges: learn, enforce: enforce
    )
}

// MARK: - decide

@Test func newlyConnectedDeviceIsUndone() {
    #expect(decide(justArrived: true) == .restorePinned)
}

@Test func manualSwitchToWiredDeviceIsAdopted() {
    #expect(decide() == .adoptDefault)
}

@Test func switchToBluetoothIsUndoneEvenWithoutArrival() {
    // AirPods auto-switching back from an iPhone: they never left the device list.
    #expect(decide(current: "airpods", wired: false) == .restorePinned)
}

@Test func switchToContinuityOrVirtualMicIsUndone() {
    // iPhone mic over Continuity, Krisp, Teams: always listed, not wired, never adopted.
    #expect(decide(current: "iphone", wired: false) == .restorePinned)
}

@Test func bluetoothPinIsHandsOff() {
    // AirPods chosen in the menu, then they move to the iPhone while still listed
    // and macOS falls back to the Mac mic: neither force them back nor adopt.
    #expect(decide(pinned: "airpods", pinnedBluetooth: true, current: "mac") == .none)
    #expect(decide(pinned: "airpods", pinnedBluetooth: true, current: "mac", learn: false) == .none)
    #expect(decide(pinned: "airpods", pinnedBluetooth: true, current: "mac", enforce: true) == .none)
}

@Test func manualSwitchIsUndoneWhenLearningIsOff() {
    #expect(decide(learn: false) == .restorePinned)
}

@Test func enforceAlwaysRestores() {
    #expect(decide(enforce: true) == .restorePinned)
}

@Test func alreadyOnPinnedDoesNothing() {
    #expect(decide(current: "mac", justArrived: true) == .none)
}

@Test func pausedDoesNothing() {
    #expect(decide(current: "airpods", wired: false, paused: true) == .none)
}

@Test func fallbackAfterPinnedUnplugsIsNotAdopted() {
    // Pinned USB mic unplugged, macOS falls back to the Mac mic: keep the USB pin.
    #expect(decide(pinned: "usb", pinnedPresent: false, current: "mac") == .none)
}

@Test func noDefaultInputRestores() {
    #expect(decide(current: nil) == .restorePinned)
}

@Test func nothingPinnedDoesNothing() {
    #expect(decide(pinned: nil) == .none)
}

// MARK: - initialChoice

private struct Dev { let name: String; let builtIn: Bool; let wired: Bool }

private func initial(_ devices: [Dev]) -> String? {
    PinPolicy.initialChoice(devices, isBuiltIn: \.builtIn, isWired: \.wired)?.name
}

@Test func initialChoicePrefersBuiltIn() {
    #expect(initial([
        Dev(name: "airpods", builtIn: false, wired: false),
        Dev(name: "usb", builtIn: false, wired: true),
        Dev(name: "mac", builtIn: true, wired: true),
    ]) == "mac")
}

@Test func initialChoiceFallsBackToWired() {
    // Mac mini, or a MacBook with the lid closed: no built-in mic.
    #expect(initial([
        Dev(name: "airpods", builtIn: false, wired: false),
        Dev(name: "usb", builtIn: false, wired: true),
    ]) == "usb")
}

@Test func initialChoiceNeverPicksBluetooth() {
    #expect(initial([Dev(name: "airpods", builtIn: false, wired: false)]) == nil)
}

// MARK: - ArrivalTracker

@Test func trackerIgnoresDevicesPresentAtStart() {
    var t = ArrivalTracker(window: 10)
    let start = Date()
    t.update(current: ["mac"], now: start)
    #expect(!t.justArrived("mac", now: start))
}

@Test func trackerFlagsArrivalsWithinWindowOnly() {
    var t = ArrivalTracker(window: 10)
    let start = Date()
    t.update(current: ["mac"], now: start)
    t.update(current: ["mac", "usb"], now: start.addingTimeInterval(1))
    #expect(t.justArrived("usb", now: start.addingTimeInterval(5)))
    #expect(!t.justArrived("usb", now: start.addingTimeInterval(12)))
}

@Test func trackerFlagsReconnect() {
    var t = ArrivalTracker(window: 10)
    let start = Date()
    t.update(current: ["mac", "usb"], now: start)
    t.update(current: ["mac"], now: start.addingTimeInterval(60))
    t.update(current: ["mac", "usb"], now: start.addingTimeInterval(120))
    #expect(t.justArrived("usb", now: start.addingTimeInterval(121)))
}

// MARK: - RestoreLimiter

@Test func limiterAllowsUpToLimitThenBlocks() {
    var l = RestoreLimiter(limit: 5, window: 10, cooldown: 60)
    let start = Date()
    for i in 0..<5 {
        let ok = l.allow(now: start.addingTimeInterval(Double(i)))
        #expect(ok)
    }
    let sixth = l.allow(now: start.addingTimeInterval(5))
    #expect(!sixth)
    #expect(l.isBlocked(now: start.addingTimeInterval(30)))
    let during = l.allow(now: start.addingTimeInterval(30))
    #expect(!during)
}

@Test func limiterRecoversAfterCooldown() {
    var l = RestoreLimiter(limit: 5, window: 10, cooldown: 60)
    let start = Date()
    for i in 0..<6 { _ = l.allow(now: start.addingTimeInterval(Double(i))) }
    #expect(!l.isBlocked(now: start.addingTimeInterval(66)))
    let after = l.allow(now: start.addingTimeInterval(66))
    #expect(after)
}

@Test func limiterIgnoresSpreadOutRestores() {
    // AirPods switching back a few times an hour is normal, not a fight.
    var l = RestoreLimiter(limit: 5, window: 10, cooldown: 60)
    let start = Date()
    for i in 0..<20 {
        let ok = l.allow(now: start.addingTimeInterval(Double(i) * 30))
        #expect(ok)
    }
}

// MARK: - DirectUse

private func warn(
    bluetooth: Bool = true, pinned: Bool = false, recording: Bool = true,
    pinnedBluetooth: Bool = false, paused: Bool = false
) -> Bool {
    DirectUse.shouldWarn(
        deviceIsBluetooth: bluetooth, deviceIsPinned: pinned, deviceIsRecording: recording,
        pinnedIsBluetooth: pinnedBluetooth, paused: paused
    )
}

@Test func warnsWhenAppRecordsFromAirPodsDirectly() {
    #expect(warn())
}

@Test func noWarningWhenNothingRecords() {
    #expect(!warn(recording: false))
}

@Test func noWarningForWiredMics() {
    #expect(!warn(bluetooth: false))
}

@Test func noWarningWhenBluetoothMicWasChosen() {
    #expect(!warn(pinned: true, pinnedBluetooth: true))
    // Chose one Bluetooth mic, another one records: still hands-off.
    #expect(!warn(pinnedBluetooth: true))
}

@Test func noWarningWhilePaused() {
    #expect(!warn(paused: true))
}

@Test func helperProcessMapsToItsApp() {
    let apps = [(bundleID: "com.hnc.Discord", name: "Discord"), (bundleID: "us.zoom.xos", name: "zoom.us")]
    #expect(DirectUse.appName(forBundleID: "com.hnc.Discord.helper.Renderer", among: apps) == "Discord")
    #expect(DirectUse.appName(forBundleID: "us.zoom.xos", among: apps) == "zoom.us")
}

@Test func appNameNeedsWholeComponentMatch() {
    // "com.hnc.Discordant" is not part of "com.hnc.Discord".
    let apps = [(bundleID: "com.hnc.Discord", name: "Discord")]
    #expect(DirectUse.appName(forBundleID: "com.hnc.Discordant", among: apps) == nil)
}

@Test func appNamePrefersMostSpecificApp() {
    let apps = [(bundleID: "com.google", name: "Google thing"), (bundleID: "com.google.Chrome", name: "Google Chrome")]
    #expect(DirectUse.appName(forBundleID: "com.google.Chrome.helper", among: apps) == "Google Chrome")
}
