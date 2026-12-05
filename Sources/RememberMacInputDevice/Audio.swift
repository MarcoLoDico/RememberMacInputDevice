import CoreAudio
import Foundation

struct InputDevice: Equatable {
    let id: AudioDeviceID
    /// Stable across reconnects and reboots, unlike `id`. This is what gets saved.
    let uid: String
    let name: String
    let isBuiltIn: Bool
    let isBluetooth: Bool
    /// Built in, or connected by a cable (USB, Thunderbolt, a display's mic...).
    /// Only these are remembered when picked in Sound settings.
    let isWired: Bool
}

/// Thin wrappers over the CoreAudio HAL calls this app needs.
enum Audio {
    private static let system = AudioObjectID(kAudioObjectSystemObject)

    private static func address(
        _ selector: AudioObjectPropertySelector,
        _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static let wiredTransports: Set<UInt32> = [
        kAudioDeviceTransportTypeBuiltIn, kAudioDeviceTransportTypeUSB,
        kAudioDeviceTransportTypeFireWire, kAudioDeviceTransportTypePCI,
        kAudioDeviceTransportTypeThunderbolt, kAudioDeviceTransportTypeHDMI,
        kAudioDeviceTransportTypeDisplayPort,
    ]

    /// The connected input devices, or nil if the device list could not be read.
    static func inputDevices() -> [InputDevice]? {
        guard let ids = allDeviceIDs() else { return nil }
        return ids.compactMap { id in
            guard hasInputStreams(id), let uid = string(id, kAudioDevicePropertyDeviceUID) else { return nil }
            let transport = transportType(id)
            return InputDevice(
                id: id,
                uid: uid,
                name: string(id, kAudioObjectPropertyName) ?? uid,
                isBuiltIn: transport == kAudioDeviceTransportTypeBuiltIn,
                isBluetooth: transport == kAudioDeviceTransportTypeBluetooth
                    || transport == kAudioDeviceTransportTypeBluetoothLE,
                isWired: transport.map(wiredTransports.contains) ?? false
            )
        }
    }

    static func defaultInputID() -> AudioDeviceID? {
        var addr = address(kAudioHardwarePropertyDefaultInputDevice)
        var id = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(system, &addr, 0, nil, &size, &id)
        return status == noErr && id != kAudioObjectUnknown ? id : nil
    }

    @discardableResult
    static func setDefaultInput(_ id: AudioDeviceID) -> OSStatus {
        var addr = address(kAudioHardwarePropertyDefaultInputDevice)
        var id = id
        return AudioObjectSetPropertyData(system, &addr, 0, nil, UInt32(MemoryLayout<AudioDeviceID>.size), &id)
    }

    /// Calls `handler` on the main queue whenever the device list or the default
    /// input changes. Delivering on the main queue matters: the handler touches AppKit.
    static func observeChanges(_ handler: @escaping @MainActor () -> Void) {
        for selector in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultInputDevice] {
            addListener(system, selector, handler)
        }
    }

    /// Calls `handler` on the main queue when any process starts or stops
    /// recording or playing on `id`. Keep the result to remove the listener.
    static func observeRunning(_ id: AudioDeviceID, _ handler: @escaping @MainActor () -> Void) -> AudioObjectPropertyListenerBlock {
        addListener(id, kAudioDevicePropertyDeviceIsRunningSomewhere, handler)
    }

    static func stopObservingRunning(_ id: AudioDeviceID, _ block: @escaping AudioObjectPropertyListenerBlock) {
        var addr = address(kAudioDevicePropertyDeviceIsRunningSomewhere)
        // Fails harmlessly when the device is already gone.
        AudioObjectRemovePropertyListenerBlock(id, &addr, DispatchQueue.main, block)
    }

    /// Whether any process is recording from or playing to `id`. For an
    /// input-only device, such as the AirPods' mic, that means recording.
    static func isRunningSomewhere(_ id: AudioDeviceID) -> Bool {
        var addr = address(kAudioDevicePropertyDeviceIsRunningSomewhere)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &value) == noErr && value != 0
    }

    /// Bundle IDs of the processes recording from `id`. Empty before macOS 14.2,
    /// which added per-process audio information.
    static func bundleIDsRecording(from id: AudioDeviceID) -> [String] {
        guard #available(macOS 14.2, *) else { return [] }
        return objectList(system, kAudioHardwarePropertyProcessObjectList).compactMap { process in
            var runAddr = address(kAudioProcessPropertyIsRunningInput)
            var running: UInt32 = 0
            var size = UInt32(MemoryLayout<UInt32>.size)
            guard AudioObjectGetPropertyData(process, &runAddr, 0, nil, &size, &running) == noErr, running != 0,
                  objectList(process, kAudioProcessPropertyDevices, kAudioObjectPropertyScopeInput).contains(id)
            else { return nil }
            return string(process, kAudioProcessPropertyBundleID)
        }
    }

    @discardableResult
    private static func addListener(
        _ object: AudioObjectID,
        _ selector: AudioObjectPropertySelector,
        _ handler: @escaping @MainActor () -> Void
    ) -> AudioObjectPropertyListenerBlock {
        var addr = address(selector)
        let block: AudioObjectPropertyListenerBlock = { _, _ in
            MainActor.assumeIsolated { handler() }
        }
        AudioObjectAddPropertyListenerBlock(object, &addr, DispatchQueue.main, block)
        return block
    }

    // MARK: - Property helpers

    private static func objectList(
        _ object: AudioObjectID,
        _ selector: AudioObjectPropertySelector,
        _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> [AudioObjectID] {
        var addr = address(selector, scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(object, &addr, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(object, &addr, 0, nil, &size, &ids) == noErr else { return [] }
        return Array(ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    private static func allDeviceIDs() -> [AudioDeviceID]? {
        var addr = address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &addr, 0, nil, &size) == noErr else { return nil }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &addr, 0, nil, &size, &ids) == noErr else { return nil }
        // The list can shrink between the two calls; trust the size returned last.
        return Array(ids.prefix(Int(size) / MemoryLayout<AudioDeviceID>.size))
    }

    private static func hasInputStreams(_ id: AudioDeviceID) -> Bool {
        var addr = address(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeInput)
        var size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(id, &addr, 0, nil, &size) == noErr && size > 0
    }

    private static func transportType(_ id: AudioDeviceID) -> UInt32? {
        var addr = address(kAudioDevicePropertyTransportType)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &value) == noErr ? value : nil
    }

    private static func string(_ id: AudioDeviceID, _ selector: AudioObjectPropertySelector) -> String? {
        var addr = address(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &value) == noErr, let value else { return nil }
        // These properties follow the CoreFoundation copy rule: the caller owns the string.
        return value.takeRetainedValue() as String
    }
}
