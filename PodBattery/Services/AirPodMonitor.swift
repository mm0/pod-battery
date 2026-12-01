import Foundation
import CoreAudio
import Combine
import IOBluetooth
import os.log

private let logger = Logger(subsystem: "com.mapple.podbattery", category: "AirPodMonitor")

struct BatteryLevels: Equatable {
    var left: Int?
    var right: Int?
    var casePct: Int?
}

struct DiscoveredDevice: Equatable {
    var bluetoothAddress: String
    var name: String
    var batteryLevels: BatteryLevels
    var generation: String?
    var firmwareVersion: String?
    var productID: String?
}

/// Normalizes a Bluetooth or CoreAudio device-UID address string into `AA:BB:CC:DD:EE:FF` form
/// so addresses from different sources (IOBluetooth, CoreAudio, system_profiler) can be compared.
func normalizeBluetoothAddress(_ raw: String) -> String {
    let clean = raw.uppercased().filter { $0.isHexDigit }
    guard clean.count >= 12 else { return raw.uppercased() }
    let first12 = clean.prefix(12)
    return stride(from: 0, to: 12, by: 2).map { i -> String in
        let start = first12.index(first12.startIndex, offsetBy: i)
        return String(first12[start..<first12.index(start, offsetBy: 2)])
    }.joined(separator: ":")
}

// MARK: - Product ID → Generation mapping

func airPodsGeneration(fromProductID productID: String) -> String? {
    switch productID.lowercased() {
    case "0x2002": return "AirPods (1st gen)"
    case "0x2012": return "AirPods (2nd gen)"
    case "0x200f": return "AirPods (3rd gen)"
    case "0x2024": return "AirPods 4"
    case "0x201b": return "AirPods 4 ANC"        // confirmed via system_profiler
    case "0x2013": return "AirPods Pro (1st gen)"
    case "0x2029": return "AirPods Pro (2nd gen)"
    case "0x200e": return "AirPods Max"
    case "0x202b": return "AirPods Max (2nd gen)"
    default:       return nil
    }
}

/// Rough, low-confidence starting points for Apple's stated listening time (hours) by
/// generation — only meant to pre-fill the editable reference field in Stats, since
/// Apple's own published figures depend on test conditions (volume, ANC state) that
/// won't exactly match a given user's setup. Always editable/overridable per device.
func defaultStatedListeningHours(forGeneration generation: String?) -> Double? {
    guard let generation else { return nil }
    switch generation {
    case "AirPods (1st gen)":     return 5
    case "AirPods (2nd gen)":     return 5
    case "AirPods (3rd gen)":     return 6
    case "AirPods 4":             return 5
    case "AirPods 4 ANC":         return 5.5
    case "AirPods Pro (1st gen)": return 4.5
    case "AirPods Pro (2nd gen)": return 6
    case "AirPods Max":           return 20
    case "AirPods Max (2nd gen)": return 20
    default:                      return nil
    }
}

@MainActor
final class AirPodMonitor: ObservableObject {

    struct DeviceChargingState: Equatable {
        var left: Bool
        var right: Bool
        var caseUnit: Bool
        var any: Bool { left || right || caseUnit }
    }

    @Published private(set) var connectedDevices: [DiscoveredDevice] = []
    @Published private(set) var chargingStates: [String: DeviceChargingState] = [:]
    @Published private(set) var isMonitoring = false
    @Published private(set) var hasCompletedFirstPoll = false
    @Published private(set) var quickConnectedAddresses: Set<String> = []

    private var pollTimer: Timer?
    private var isRefreshing = false
    private var pendingAudioRefreshTask: Task<Void, Never>?
    private var audioDeviceListenerAdded = false
    private var audioPropertyAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDevices,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )

    func performQuickCheck() {
        let paired = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? []
        quickConnectedAddresses = Set(
            paired
                .filter { $0.isConnected() && ($0.name ?? "").localizedCaseInsensitiveContains("AirPods") }
                .compactMap { device -> String? in
                    guard let raw = device.addressString else { return nil }
                    return normalizeBluetoothAddress(raw)
                }
        )
    }

    func startMonitoring(interval: TimeInterval = 30) {
        guard !isMonitoring else { return }
        isMonitoring = true
        performQuickCheck()
        refreshNow()
        pollTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshNow() }
        }
        addAudioDeviceListener()
    }

    func stopMonitoring() {
        isMonitoring = false
        pollTimer?.invalidate()
        pollTimer = nil
        pendingAudioRefreshTask?.cancel()
        pendingAudioRefreshTask = nil
        removeAudioDeviceListener()
    }

    /// Debounces bursts of CoreAudio device-list-changed notifications (e.g. from
    /// connecting a second AirPods pair) into a single refresh, instead of firing one
    /// independently-timed refresh per notification. Overlapping refreshes can complete
    /// out of order and make `connectedDevices` flicker, which cascades into spurious
    /// "newly connected" events downstream (duplicate naming prompts, premature drain-test
    /// disconnect detection, etc).
    private func scheduleDebouncedRefresh() {
        pendingAudioRefreshTask?.cancel()
        pendingAudioRefreshTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            self?.refreshNow()
        }
    }

    func refreshNow() {
        guard !isRefreshing else { return }
        isRefreshing = true
        Task {
            let result = await Self.detectAllConnectedAirPods()
            await MainActor.run {
                self.updateChargingState(from: self.connectedDevices, to: result)
                self.connectedDevices = result
                self.hasCompletedFirstPoll = true
                self.isRefreshing = false
            }
        }
    }

    func batteryLevels(for address: String) -> BatteryLevels? {
        connectedDevices.first(where: { $0.bluetoothAddress == address })?.batteryLevels
    }

    func isConnected(_ address: String) -> Bool {
        if connectedDevices.contains(where: { $0.bluetoothAddress == address }) { return true }
        if !hasCompletedFirstPoll { return quickConnectedAddresses.contains(address) }
        return false
    }

    func chargingState(for address: String) -> DeviceChargingState? {
        chargingStates[address]
    }

    // MARK: - Charging detection (compare consecutive polls)

    private func updateChargingState(from oldDevices: [DiscoveredDevice], to newDevices: [DiscoveredDevice]) {
        var updated: [String: DeviceChargingState] = [:]
        for new in newDevices {
            guard let old = oldDevices.first(where: { $0.bluetoothAddress == new.bluetoothAddress }) else { continue }
            updated[new.bluetoothAddress] = DeviceChargingState(
                left:     isRising(old.batteryLevels.left,    new.batteryLevels.left),
                right:    isRising(old.batteryLevels.right,   new.batteryLevels.right),
                caseUnit: isRising(old.batteryLevels.casePct, new.batteryLevels.casePct)
            )
        }
        chargingStates = updated
    }

    private func isRising(_ old: Int?, _ new: Int?) -> Bool {
        guard let o = old, let n = new else { return false }
        return n > o
    }

    // MARK: - system_profiler battery/connection reading

    static func detectAllConnectedAirPods() async -> [DiscoveredDevice] {
        return await Task.detached(priority: .utility) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
            process.arguments = ["SPBluetoothDataType", "-xml"]
            let outPipe = Pipe()
            process.standardOutput = outPipe
            process.standardError = Pipe()
            do {
                try process.run()
            } catch {
                return []
            }
            process.waitUntilExit()
            let data = outPipe.fileHandleForReading.readDataToEndOfFile()

            guard let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [[String: Any]],
                  let firstItem = plist.first,
                  let items = firstItem["_items"] as? [[String: Any]],
                  let btItem = items.first else { return [] }

            guard let connectedList = btItem["device_connected"] as? [[String: Any]] else { return [] }

            var results: [DiscoveredDevice] = []
            for entry in connectedList {
                for (name, propsAny) in entry {
                    guard name.localizedCaseInsensitiveContains("AirPods"),
                          let props = propsAny as? [String: Any],
                          let rawAddress = props["device_address"] as? String else { continue }
                    let address = normalizeBluetoothAddress(rawAddress)

                    // Skip BLE-only companion entries — they lack a product ID and per-pod
                    // battery keys, showing up as a duplicate address for the same physical pair.
                    let hasProductID  = props["device_productID"] is String
                    let hasPodBattery = props["device_batteryLevelLeft"] != nil
                                     || props["device_batteryLevelRight"] != nil
                    logger.notice("system_profiler entry: name='\(name, privacy: .public)' rawAddress=\(rawAddress, privacy: .public) normalized=\(address, privacy: .public) hasProductID=\(hasProductID, privacy: .public) hasPodBattery=\(hasPodBattery, privacy: .public)")
                    guard hasProductID || hasPodBattery else { continue }

                    let battery = BatteryLevels(
                        left:    parsePct(props["device_batteryLevelLeft"] as? String),
                        right:   parsePct(props["device_batteryLevelRight"] as? String),
                        casePct: parsePct(props["device_batteryLevelCase"] as? String)
                    )
                    let productID  = props["device_productID"] as? String
                    let generation = productID.flatMap { airPodsGeneration(fromProductID: $0) }
                    // Prefer `device_firmwareVersion` (the pods' own version, e.g. "9B47"). Reading
                    // `device_fw_version` first picked up a different, dotted value ("0.10.81")
                    // right after each connect, which then flipped back and polluted the history.
                    let firmware   = props["device_firmwareVersion"] as? String
                                  ?? props["device_fw_version"] as? String

                    results.append(DiscoveredDevice(
                        bluetoothAddress: address,
                        name: name,
                        batteryLevels: battery,
                        generation: generation,
                        firmwareVersion: firmware,
                        productID: productID
                    ))
                }
            }
            return mergeDuplicatePairs(results)
        }.value
    }

    /// AirPods frequently register as more than one Bluetooth entry at once — e.g. an A2DP
    /// stereo-audio profile and a Hands-Free profile — each with a *different* address, in the
    /// same `system_profiler` poll. Left unmerged, that surfaces as the same physical pair
    /// appearing twice with different addresses, which downstream caused an already-known pair
    /// to show as "Connected" (matched the old address) while simultaneously triggering a
    /// "New AirPods Detected" prompt (the other address looked unrecognized). Collapse entries
    /// that share a name into a single result, preferring whichever entry actually carries
    /// per-pod battery data.
    ///
    /// Grouping by name alone (not product ID) is deliberate: one of the duplicate profile
    /// entries frequently omits the product ID, which previously gave the two entries
    /// different dictionary keys and defeated the merge entirely.
    private static nonisolated func mergeDuplicatePairs(_ devices: [DiscoveredDevice]) -> [DiscoveredDevice] {
        var order: [String] = []
        var merged: [String: DiscoveredDevice] = [:]
        for device in devices {
            let key = device.name.lowercased()
            if let existing = merged[key] {
                let existingIsRicher = existing.batteryLevels.left != nil || existing.batteryLevels.right != nil
                let newIsRicher = device.batteryLevels.left != nil || device.batteryLevels.right != nil
                // Whichever entry has actual per-pod battery data wins as the base (its
                // address is the one we keep), but always backfill any gaps — product ID,
                // firmware, battery fields — from the other entry rather than only doing so
                // when richness happens to be equal. Otherwise a product ID present solely on
                // the *losing* entry would silently get dropped.
                var winner = newIsRicher && !existingIsRicher ? device : existing
                let loser  = winner.bluetoothAddress == existing.bluetoothAddress ? device : existing
                winner.batteryLevels.left = winner.batteryLevels.left ?? loser.batteryLevels.left
                winner.batteryLevels.right = winner.batteryLevels.right ?? loser.batteryLevels.right
                winner.batteryLevels.casePct = winner.batteryLevels.casePct ?? loser.batteryLevels.casePct
                winner.firmwareVersion = winner.firmwareVersion ?? loser.firmwareVersion
                winner.productID = winner.productID ?? loser.productID
                winner.generation = winner.generation ?? loser.generation
                merged[key] = winner
            } else {
                merged[key] = device
                order.append(key)
            }
        }
        return order.compactMap { merged[$0] }
    }

    private static nonisolated func parsePct(_ s: String?) -> Int? {
        guard let s else { return nil }
        return Int(s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "%", with: ""))
    }

    // MARK: - CoreAudio device change listener

    private func addAudioDeviceListener() {
        guard !audioDeviceListenerAdded else { return }
        let status = AudioObjectAddPropertyListener(
            AudioObjectID(kAudioObjectSystemObject),
            &audioPropertyAddress,
            { _, _, _, context in
                guard let ctx = context else { return noErr }
                let monitor = Unmanaged<AirPodMonitor>.fromOpaque(ctx).takeUnretainedValue()
                Task { @MainActor in
                    monitor.scheduleDebouncedRefresh()
                }
                return noErr
            },
            Unmanaged.passUnretained(self).toOpaque()
        )
        if status == noErr { audioDeviceListenerAdded = true }
    }

    private func removeAudioDeviceListener() {
        guard audioDeviceListenerAdded else { return }
        AudioObjectRemovePropertyListener(
            AudioObjectID(kAudioObjectSystemObject),
            &audioPropertyAddress,
            { _, _, _, _ in noErr },
            Unmanaged.passUnretained(self).toOpaque()
        )
        audioDeviceListenerAdded = false
    }
}
