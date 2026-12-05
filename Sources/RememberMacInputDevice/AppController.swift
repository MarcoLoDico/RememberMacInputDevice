import AppKit
import CoreAudio
import OSLog
import PinPolicy
import ServiceManagement

private let log = Logger(subsystem: "io.github.marcolodico.RememberMacInputDevice", category: "pin")

private enum Key {
    static let pinnedUID = "pinnedUID"
    static let pinnedName = "pinnedName"
    static let paused = "paused"
    static let learn = "learnManualChanges"
}

/// A pinned device that was replaced because the input was changed in Sound settings.
private struct Adoption {
    let previousUID: String
    let previousName: String
    let newName: String
}

/// A Bluetooth mic recording for an app that chose it itself.
private struct DirectRecording: Equatable {
    let deviceName: String
    let apps: [String]

    var who: String {
        switch apps.count {
        case 0: "Another app"
        case 1: apps[0]
        default: apps.dropLast().joined(separator: ", ") + " and " + apps.last!
        }
    }
}

@MainActor
final class AppController: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let defaults = UserDefaults.standard
    private var statusItem: NSStatusItem!
    private var arrivals = ArrivalTracker()
    private var limiter = RestoreLimiter()
    private var lastAdoption: Adoption?
    private var runningListeners: [AudioDeviceID: AudioObjectPropertyListenerBlock] = [:]
    private var directRecording: DirectRecording?
    private var directCheck: Task<Void, Never>?

    private var pinnedUID: String? {
        get { defaults.string(forKey: Key.pinnedUID) }
        set { defaults.set(newValue, forKey: Key.pinnedUID) }
    }
    private var pinnedName: String? {
        get { defaults.string(forKey: Key.pinnedName) }
        set { defaults.set(newValue, forKey: Key.pinnedName) }
    }
    private var paused: Bool {
        get { defaults.bool(forKey: Key.paused) }
        set { defaults.set(newValue, forKey: Key.paused) }
    }
    private var learnManualChanges: Bool {
        get { defaults.bool(forKey: Key.learn) }
        set { defaults.set(newValue, forKey: Key.learn) }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        defaults.register(defaults: [Key.learn: true])

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        // Anything that took over while the app was not running is undone once.
        reconcile(enforce: true)
        Audio.observeChanges { [weak self] in self?.reconcile(enforce: false) }
    }

    // MARK: - Core

    private func reconcile(enforce: Bool) {
        // If the list cannot be read, skip this round rather than act on an empty
        // list, which would make every device look newly connected next time.
        guard let devices = Audio.inputDevices() else {
            log.error("Could not read the audio device list")
            return
        }
        let now = Date()
        arrivals.update(current: Set(devices.map(\.uid)), now: now)

        if pinnedUID == nil,
           let first = PinPolicy.initialChoice(devices, isBuiltIn: \.isBuiltIn, isWired: \.isWired) {
            // First launch, or a Mac whose own mic only shows up later.
            pin(first)
        }

        let pinned = devices.first { $0.uid == pinnedUID }
        let current = Audio.defaultInputID().flatMap { id in devices.first { $0.id == id } }

        let action = PinPolicy.decide(
            pinnedUID: pinnedUID,
            pinnedPresent: pinned != nil,
            pinnedIsBluetooth: pinned?.isBluetooth ?? false,
            defaultUID: current?.uid,
            defaultJustArrived: current.map { arrivals.justArrived($0.uid, now: now) } ?? false,
            defaultIsWired: current?.isWired ?? false,
            paused: paused,
            learnManualChanges: learnManualChanges,
            enforce: enforce
        )

        switch action {
        case .none:
            break
        case .restorePinned:
            guard let pinned else { break }
            restore(pinned, from: current, now: now)
        case .adoptDefault:
            guard let current else { break }
            log.notice("Input changed in Sound settings to \(current.name, privacy: .public); keeping it from now on")
            if let pinnedUID {
                lastAdoption = Adoption(previousUID: pinnedUID, previousName: pinnedName ?? pinnedUID, newName: current.name)
            }
            pin(current)
        }
        watchBluetoothMics(devices)
        scheduleDirectRecordingCheck()
        updateIcon()
    }

    // MARK: - Apps recording from a Bluetooth mic directly

    /// Listens for recording starting or stopping on each Bluetooth mic.
    /// Device IDs change when devices reconnect, so this is redone on every change.
    private func watchBluetoothMics(_ devices: [InputDevice]) {
        let ids = Set(devices.filter(\.isBluetooth).map(\.id))
        for (id, block) in runningListeners where !ids.contains(id) {
            Audio.stopObservingRunning(id, block)
            runningListeners[id] = nil
        }
        for id in ids where runningListeners[id] == nil {
            runningListeners[id] = Audio.observeRunning(id) { [weak self] in
                self?.scheduleDirectRecordingCheck()
            }
        }
    }

    /// Checks after a short delay. When macOS briefly makes the AirPods the
    /// input, apps that follow the input setting record from them for a moment
    /// before the switch back; that is not worth a warning.
    private func scheduleDirectRecordingCheck() {
        directCheck?.cancel()
        directCheck = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            self?.checkDirectRecording()
        }
    }

    private func checkDirectRecording() {
        guard let devices = Audio.inputDevices() else { return }
        let pinned = devices.first { $0.uid == pinnedUID }
        let busy = devices.first { device in
            DirectUse.shouldWarn(
                deviceIsBluetooth: device.isBluetooth,
                deviceIsPinned: device.uid == pinnedUID,
                deviceIsRecording: Audio.isRunningSomewhere(device.id),
                pinnedIsBluetooth: pinned?.isBluetooth ?? false,
                paused: paused
            )
        }
        let found = busy.map { DirectRecording(deviceName: $0.name, apps: appNames(recordingFrom: $0.id)) }
        guard found != directRecording else { return }
        directRecording = found
        if let found {
            log.notice("\(found.who, privacy: .public) is recording from \(found.deviceName, privacy: .public) directly")
        } else {
            log.notice("No app is recording from a Bluetooth mic directly anymore")
        }
        updateIcon()
    }

    private func appNames(recordingFrom id: AudioDeviceID) -> [String] {
        let apps = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { app in app.bundleIdentifier.map { (bundleID: $0, name: app.localizedName ?? $0) } }
        var names: [String] = []
        for bundleID in Audio.bundleIDsRecording(from: id) {
            let name = DirectUse.appName(forBundleID: bundleID, among: apps) ?? bundleID
            if !names.contains(name) { names.append(name) }
        }
        return names
    }

    private func restore(_ pinned: InputDevice, from current: InputDevice?, now: Date) {
        let wasBlocked = limiter.isBlocked(now: now)
        guard limiter.allow(now: now) else {
            if !wasBlocked {
                log.error("Something else keeps changing the input; not switching back for \(Int(self.limiter.cooldown))s")
                // Try once more when the cooldown ends, in case the other app stopped.
                DispatchQueue.main.asyncAfter(deadline: .now() + limiter.cooldown + 0.5) { [weak self] in
                    self?.reconcile(enforce: true)
                }
            }
            return
        }
        let status = Audio.setDefaultInput(pinned.id)
        if status == noErr {
            log.notice("Switched input from \(current?.name ?? "none", privacy: .public) back to \(pinned.name, privacy: .public)")
        } else {
            log.error("Could not set input to \(pinned.name, privacy: .public): OSStatus \(status)")
        }
    }

    private func pin(_ device: InputDevice) {
        pinnedUID = device.uid
        pinnedName = device.name
    }

    private func updateIcon() {
        let symbol: String
        if paused {
            symbol = "mic.slash"
        } else if limiter.isBlocked(now: Date()) {
            symbol = "exclamationmark.triangle"
        } else if directRecording != nil {
            symbol = "mic.badge.xmark"
        } else {
            symbol = "mic"
        }
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Remember Mac Input Device")
        image?.isTemplate = true
        statusItem.button?.image = image
    }

    // MARK: - Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let devices = Audio.inputDevices() ?? []

        if let direct = directRecording {
            menu.addItem(note("⚠︎ \(direct.who) is using the \(direct.deviceName) mic"))
            let pinnedName = devices.first { $0.uid == pinnedUID }?.name ?? "your Mac's mic"
            menu.addItem(note("This app can't change that. In \(direct.apps.count == 1 ? direct.who : "each app")'s"))
            menu.addItem(note("settings, set the mic to \(pinnedName) or Default."))
            menu.addItem(.separator())
        }
        if limiter.isBlocked(now: Date()) {
            menu.addItem(note("Another app keeps changing the input."))
            menu.addItem(note("Not switching back for a minute."))
            menu.addItem(.separator())
        }
        if let adoption = lastAdoption {
            menu.addItem(note("Changed to \(adoption.newName) in Sound settings"))
            let undo = NSMenuItem(title: "Go Back to \(adoption.previousName)", action: #selector(undoAdoption), keyEquivalent: "")
            undo.target = self
            undo.isEnabled = devices.contains { $0.uid == adoption.previousUID }
            menu.addItem(undo)
            menu.addItem(.separator())
        }

        menu.addItem(note("Keep input on"))
        for device in devices {
            let item = NSMenuItem(title: device.name, action: #selector(choose(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = device.uid
            item.state = device.uid == pinnedUID ? .on : .off
            menu.addItem(item)
        }
        if let pinnedUID, !devices.contains(where: { $0.uid == pinnedUID }) {
            let item = note("\(pinnedName ?? "Saved device") (not connected)")
            item.state = .on
            menu.addItem(item)
        }
        if devices.first(where: { $0.uid == pinnedUID })?.isBluetooth == true {
            menu.addItem(note("Bluetooth mic chosen: macOS decides when it is used"))
        }

        menu.addItem(.separator())
        menu.addItem(toggle("Pause", on: paused, action: #selector(togglePause)))
        menu.addItem(toggle("Remember Wired Mics Picked in Sound Settings", on: learnManualChanges, action: #selector(toggleLearn)))
        menu.addItem(toggle("Open at Login", on: SMAppService.mainApp.status == .enabled, action: #selector(toggleLogin)))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    private func note(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    private func toggle(_ title: String, on: Bool, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.state = on ? .on : .off
        return item
    }

    /// Makes `uid` the pinned device and the current input, as a direct choice.
    private func choose(uid: String) {
        guard let device = Audio.inputDevices()?.first(where: { $0.uid == uid }) else { return }
        pin(device)
        lastAdoption = nil
        limiter.reset()
        // Set directly rather than through the policy: the policy stays hands-off
        // with Bluetooth devices, but choosing one here is an explicit request.
        Audio.setDefaultInput(device.id)
        log.notice("Chosen in menu: \(device.name, privacy: .public)")
        updateIcon()
    }

    @objc private func choose(_ sender: NSMenuItem) {
        guard let uid = sender.representedObject as? String else { return }
        choose(uid: uid)
    }

    @objc private func undoAdoption() {
        guard let adoption = lastAdoption else { return }
        choose(uid: adoption.previousUID)
    }

    @objc private func togglePause() {
        paused.toggle()
        limiter.reset()
        reconcile(enforce: true)
        checkDirectRecording()
    }

    @objc private func toggleLearn() {
        learnManualChanges.toggle()
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            log.error("Open at Login failed: \(error.localizedDescription, privacy: .public)")
            let alert = NSAlert()
            alert.messageText = "Couldn't change Open at Login"
            alert.informativeText = "\(error.localizedDescription)\n\nMove the app to /Applications and try again, or add it in System Settings → General → Login Items."
            alert.runModal()
        }
    }
}
