import Foundation
import Testing
@testable import PinPolicy

private func decide(
    pinned: String? = "mac",
    pinnedPresent: Bool = true,
    current: String? = "airpods",
    justArrived: Bool = false,
    bluetooth: Bool = false,
    paused: Bool = false,
    learn: Bool = true,
    enforce: Bool = false
) -> PinAction {
    PinPolicy.decide(
        pinnedUID: pinned, pinnedPresent: pinnedPresent, defaultUID: current,
        defaultJustArrived: justArrived, defaultIsBluetooth: bluetooth, paused: paused, learnManualChanges: learn, enforce: enforce
    )
}

@Test func newlyConnectedDeviceIsUndone() {
    #expect(decide(justArrived: true) == .restorePinned)
}

@Test func manualSwitchIsAdopted() {
    #expect(decide(justArrived: false) == .adoptDefault)
}

@Test func switchToBluetoothIsUndoneEvenWithoutArrival() {
    // AirPods auto-switching back from an iPhone: they never left the device list.
    #expect(decide(justArrived: false, bluetooth: true) == .restorePinned)
}

@Test func pinnedBluetoothDeviceIsKept() {
    // The user picked the AirPods in the app's menu: nothing to undo.
    #expect(decide(pinned: "airpods", current: "airpods", bluetooth: true) == .none)
}

@Test func manualSwitchIsUndoneWhenLearningIsOff() {
    #expect(decide(learn: false) == .restorePinned)
}

@Test func launchAlwaysEnforces() {
    #expect(decide(enforce: true) == .restorePinned)
}

@Test func alreadyOnPinnedDoesNothing() {
    #expect(decide(current: "mac", justArrived: true) == .none)
}

@Test func pausedDoesNothing() {
    #expect(decide(justArrived: true, paused: true) == .none)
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
    t.update(current: ["mac", "airpods"], now: start.addingTimeInterval(1))
    #expect(t.justArrived("airpods", now: start.addingTimeInterval(5)))
    #expect(!t.justArrived("airpods", now: start.addingTimeInterval(12)))
}

@Test func trackerFlagsReconnect() {
    var t = ArrivalTracker(window: 10)
    let start = Date()
    t.update(current: ["mac", "airpods"], now: start)
    t.update(current: ["mac"], now: start.addingTimeInterval(60))
    t.update(current: ["mac", "airpods"], now: start.addingTimeInterval(120))
    #expect(t.justArrived("airpods", now: start.addingTimeInterval(121)))
}
