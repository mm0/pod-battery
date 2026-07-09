import Foundation
import CoreAudio
import os.log

private let logger = Logger(subsystem: "com.mapple.podbattery", category: "AudioDeviceResolver")

/// Maps a Bluetooth AirPods pair to its CoreAudio output `AudioDeviceID`, so a
/// tone can be routed directly to that specific pair instead of through the
/// single global default output device.
enum AudioDeviceResolver {

    struct OutputDevice {
        let id: AudioDeviceID
        let name: String
        let uid: String
    }

    /// Resolves a Bluetooth address to an output `AudioDeviceID`.
    ///
    /// Tries CoreAudio device-UID correlation first (macOS derives a Bluetooth
    /// audio device's UID from its BT address), then falls back to matching by
    /// device name if a `fallbackName` is supplied and UID correlation fails or
    /// is ambiguous.
    static func deviceID(forBluetoothAddress address: String, fallbackName: String? = nil) -> AudioDeviceID? {
        let target = normalizeBluetoothAddress(address)
        let outputs = outputDevices()

        let uidMatches = outputs.filter { normalizeBluetoothAddress($0.uid) == target }
        if uidMatches.count == 1 {
            logger.info("Resolved \(address) -> device id=\(uidMatches[0].id) via UID match")
            return uidMatches[0].id
        }
        if uidMatches.count > 1 {
            logger.warning("Multiple output devices matched UID for \(address) — falling back to name")
        }

        if let name = fallbackName {
            let nameMatches = outputs.filter { $0.name.localizedCaseInsensitiveContains(name) }
            if nameMatches.count == 1 {
                logger.info("Resolved \(address) -> device id=\(nameMatches[0].id) via name fallback ('\(name)')")
                return nameMatches[0].id
            }
            if nameMatches.count > 1 {
                logger.warning("Multiple output devices named '\(name)' — cannot disambiguate for \(address)")
            }
        }

        logger.warning("No output device resolved for \(address)")
        return nil
    }

    static func outputDevices() -> [OutputDevice] {
        allDeviceIDs().compactMap { id -> OutputDevice? in
            guard id != 0, hasOutputChannels(id), let name = deviceName(for: id) else { return nil }
            return OutputDevice(id: id, name: name, uid: deviceUID(for: id) ?? "")
        }
    }

    // MARK: - CoreAudio HAL helpers

    private static func allDeviceIDs() -> [AudioDeviceID] {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr,
              size > 0 else { return [] }
        let count = Int(size) / MemoryLayout<AudioDeviceID>.size
        var ids = [AudioDeviceID](repeating: 0, count: count)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &ids)
        return ids
    }

    private static func deviceName(for id: AudioDeviceID) -> String? {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceNameCFString,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        return cfStringProperty(id, &addr)
    }

    private static func deviceUID(for id: AudioDeviceID) -> String? {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceUID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        return cfStringProperty(id, &addr)
    }

    private static func cfStringProperty(_ id: AudioDeviceID, _ addr: inout AudioObjectPropertyAddress) -> String? {
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = withUnsafeMutablePointer(to: &value) { ptr -> OSStatus in
            AudioObjectGetPropertyData(id, &addr, 0, nil, &size, ptr)
        }
        guard status == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }

    private static func hasOutputChannels(_ id: AudioDeviceID) -> Bool {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        AudioObjectGetPropertyDataSize(id, &addr, 0, nil, &size)
        return size > 0
    }
}
