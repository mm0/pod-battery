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
        let channelCount: Int
    }

    /// Resolves a Bluetooth address to an output `AudioDeviceID`.
    ///
    /// Tries CoreAudio device-UID correlation first (macOS derives a Bluetooth
    /// audio device's UID from its BT address), then falls back to matching by
    /// device name if a `fallbackName` is supplied and UID correlation fails.
    ///
    /// AirPods (and most Bluetooth headsets) commonly register as *two* separate
    /// CoreAudio output devices for the same physical pair: a stereo A2DP device
    /// used for media playback, and a mono "Hands-Free" device used for calls —
    /// both can share the same UID/name. When more than one candidate matches,
    /// this picks the one with the most output channels, since that's reliably
    /// the full-quality media device rather than the call-quality one.
    static func deviceID(forBluetoothAddress address: String, fallbackName: String? = nil) -> AudioDeviceID? {
        let target = normalizeBluetoothAddress(address)
        let outputs = outputDevices()

        let uidMatches = outputs.filter { normalizeBluetoothAddress($0.uid) == target }
        if let best = preferred(among: uidMatches) {
            logger.info("Resolved \(address) -> device id=\(best.id) via UID match (\(uidMatches.count) candidate(s), picked \(best.channelCount)ch '\(best.name)')")
            return best.id
        }

        if let name = fallbackName {
            let nameMatches = outputs.filter { $0.name.localizedCaseInsensitiveContains(name) }
            if let best = preferred(among: nameMatches) {
                logger.info("Resolved \(address) -> device id=\(best.id) via name fallback ('\(name)', \(nameMatches.count) candidate(s), picked \(best.channelCount)ch)")
                return best.id
            }
        }

        logger.warning("No output device resolved for \(address)")
        return nil
    }

    /// Picks the candidate with the most output channels (favors stereo A2DP over mono Hands-Free).
    private static func preferred(among candidates: [OutputDevice]) -> OutputDevice? {
        candidates.max(by: { $0.channelCount < $1.channelCount })
    }

    static func outputDevices() -> [OutputDevice] {
        allDeviceIDs().compactMap { id -> OutputDevice? in
            guard id != 0, let name = deviceName(for: id) else { return nil }
            let channels = outputChannelCount(id)
            guard channels > 0 else { return nil }
            return OutputDevice(id: id, name: name, uid: deviceUID(for: id) ?? "", channelCount: channels)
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

    private static func outputChannelCount(_ id: AudioDeviceID) -> Int {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &addr, 0, nil, &size) == noErr, size > 0 else { return 0 }

        let rawPtr = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { rawPtr.deallocate() }
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, rawPtr) == noErr else { return 0 }

        let bufferList = rawPtr.assumingMemoryBound(to: AudioBufferList.self)
        return UnsafeMutableAudioBufferListPointer(bufferList).reduce(0) { $0 + Int($1.mNumberChannels) }
    }
}
