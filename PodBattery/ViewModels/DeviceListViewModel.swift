import Foundation
import SwiftData
import Combine
import os.log

private let logger = Logger(subsystem: "com.mapple.podbattery", category: "DeviceListViewModel")

@MainActor
final class DeviceListViewModel: ObservableObject {

    @Published var pendingLabelAddress: String?
    @Published var pendingLabelName: String = ""

    private let monitor: AirPodMonitor
    private var cancellables = Set<AnyCancellable>()

    init(monitor: AirPodMonitor) {
        self.monitor = monitor
    }

    func handleConnectedDevice(_ discovered: DiscoveredDevice, context: ModelContext) -> AirPodDevice? {
        let address = discovered.bluetoothAddress
        let allDevices = (try? context.fetch(FetchDescriptor<AirPodDevice>())) ?? []
        logger.notice("handleConnectedDevice: incoming name='\(discovered.name, privacy: .public)' address=\(address, privacy: .public) — known addresses=\(allDevices.map(\.bluetoothAddress), privacy: .public) match=\(allDevices.contains { $0.bluetoothAddress == address }, privacy: .public)")

        if let device = allDevices.first(where: { $0.bluetoothAddress == address }) {
            applyUpdate(discovered, to: device, context: context)
            return device
        }

        // No exact address match — but AirPods sometimes surface a genuinely different
        // address for a pair we already know (e.g. a Hands-Free-profile address that wasn't
        // caught by the same-poll merge in AirPodMonitor). Rather than treat this as a brand
        // new pair, fold it into the one existing device with a matching product ID (or name,
        // if no product ID), as long as that device isn't itself already connected under a
        // different address right now — which would mean this really is a second, distinct
        // physical pair of the same model.
        let connectedAddresses = Set(monitor.connectedDevices.map(\.bluetoothAddress))
        let candidates = allDevices.filter { device in
            let sameModel = discovered.productID != nil
                ? device.productID == discovered.productID
                : device.userLabel.localizedCaseInsensitiveCompare(discovered.name) == .orderedSame
            guard sameModel else { return false }
            return !connectedAddresses.contains(device.bluetoothAddress)
        }
        if candidates.count == 1, let device = candidates.first {
            logger.notice("handleConnectedDevice: merging new address \(address, privacy: .public) into existing device previously at \(device.bluetoothAddress, privacy: .public)")
            device.bluetoothAddress = address
            applyUpdate(discovered, to: device, context: context)
            return device
        }

        pendingLabelAddress = address
        pendingLabelName = discovered.name
        return nil
    }

    private func applyUpdate(_ discovered: DiscoveredDevice, to device: AirPodDevice, context: ModelContext) {
        device.lastConnected = Date()
        if let gen = discovered.generation { device.generation = gen }
        if let fw = discovered.firmwareVersion {
            // Record a version only the first time it is seen. Comparing against just the most
            // recent entry logged a new row every time two alternating readings flipped.
            if !device.firmwareHistory.contains(where: { $0.version == fw }) {
                let entry = FirmwareHistoryEntry(version: fw)
                entry.device = device
                device.firmwareHistory.append(entry)
                context.insert(entry)
            }
            device.firmwareVersion = fw
        }
        if let pid = discovered.productID { device.productID = pid }
        try? context.save()
    }

    func createDevice(bluetoothAddress: String, label: String, context: ModelContext,
                      generation: String? = nil, firmwareVersion: String? = nil,
                      productID: String? = nil) -> AirPodDevice {
        let device = AirPodDevice(bluetoothAddress: bluetoothAddress, userLabel: label)
        device.generation = generation
        device.firmwareVersion = firmwareVersion
        device.productID = productID
        device.lastConnected = Date()
        context.insert(device)
        if let fw = firmwareVersion {
            let entry = FirmwareHistoryEntry(version: fw)
            entry.device = device
            device.firmwareHistory.append(entry)
            context.insert(entry)
        }
        try? context.save()
        pendingLabelAddress = nil
        return device
    }
}
