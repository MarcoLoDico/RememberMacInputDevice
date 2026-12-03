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

@MainActor
final class AppController: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let defaults = UserDefaults.standard
    private var statusItem: NSStatusItem!
    private var arrivals = ArrivalTracker()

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

        let devices = Audio.inputDevices()
        if pinnedUID == nil {
            // First launch: keep the Mac's own microphone, or whatever is in use now.
            let initial = devices.first(where: \.isBuiltIn)
                ?? devices.first(where: { $0.id == Audio.defaultInputID() })
            if let initial { pin(initial) }
        }

        // Anything that took over while the app was not running is undone once.
        reconcile(enforce: true)
        Audio.observeChanges { [weak self] in self?.reconcile(enforce: false) }
    }

    // MARK: - Core

    private func reconcile(enforce: Bool) {
        let devices = Audio.inputDevices()
        let now = Date()
        arrivals.update(current: Set(devices.map(\.uid)), now: now)

        let pinned = devices.first { $0.uid == pinnedUID }
        let current = Audio.defaultInputID().flatMap { id in devices.first { $0.id == id } }

        let action = PinPolicy.decide(
            pinnedUID: pinnedUID,
            pinnedPresent: pinned != nil,
            defaultUID: current?.uid,
            defaultJustArrived: current.map { arrivals.justArrived($0.uid, now: now) } ?? false,
            defaultIsBluetooth: current?.isBluetooth ?? false,
            paused: paused,
            learnManualChanges: learnManualChanges,
            enforce: enforce
        )

        switch action {
        case .none:
            break
        case .restorePinned:
            guard let pinned else { break }
            let status = Audio.setDefaultInput(pinned.id)
            if status == noErr {
                log.info("Switched input from \(current?.name ?? "none", privacy: .public) back to \(pinned.name, privacy: .public)")
            } else {
                log.error("Could not set input to \(pinned.name, privacy: .public): OSStatus \(status)")
            }
        case .adoptDefault:
            guard let current else { break }
            log.info("Input changed by hand to \(current.name, privacy: .public); keeping it from now on")
            pin(current)
        }
        updateIcon()
    }

    private func pin(_ device: InputDevice) {
        pinnedUID = device.uid
        pinnedName = device.name
    }

    private func updateIcon() {
        let symbol = paused ? "mic.slash" : "mic"
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Remember Mac Input Device")
        image?.isTemplate = true
        statusItem.button?.image = image
    }

    // MARK: - Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let header = NSMenuItem(title: "Keep input on", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)

        let devices = Audio.inputDevices()
        for device in devices {
            let item = NSMenuItem(title: device.name, action: #selector(choose(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = device.uid
            item.state = device.uid == pinnedUID ? .on : .off
            menu.addItem(item)
        }
        if let pinnedUID, !devices.contains(where: { $0.uid == pinnedUID }) {
            let item = NSMenuItem(title: "\(pinnedName ?? "Saved device") (not connected)", action: nil, keyEquivalent: "")
            item.state = .on
            item.isEnabled = false
            menu.addItem(item)
        }

        menu.addItem(.separator())
        menu.addItem(toggle("Pause", on: paused, action: #selector(togglePause)))
        menu.addItem(toggle("Remember Changes Made in Sound Settings", on: learnManualChanges, action: #selector(toggleLearn)))
        menu.addItem(toggle("Open at Login", on: SMAppService.mainApp.status == .enabled, action: #selector(toggleLogin)))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    private func toggle(_ title: String, on: Bool, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.state = on ? .on : .off
        return item
    }

    @objc private func choose(_ sender: NSMenuItem) {
        guard let uid = sender.representedObject as? String,
              let device = Audio.inputDevices().first(where: { $0.uid == uid }) else { return }
        pin(device)
        reconcile(enforce: true)
    }

    @objc private func togglePause() {
        paused.toggle()
        reconcile(enforce: true)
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
