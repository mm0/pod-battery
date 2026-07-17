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
        let descriptor = FetchDescriptor<AirPodDevice>(
            predicate: #Predicate { $0.bluetoothAddress == address }
        )
        let existing = try? context.fetch(descriptor)

        let allKnown = (try? context.fetch(FetchDescriptor<AirPodDevice>()))?.map(\.bluetoothAddress) ?? []
        logger.notice("handleConnectedDevice: incoming name='\(discovered.name)' address=\(address) — known addresses=\(allKnown) match=\(existing?.first != nil)")

        if let device = existing?.first {
            device.lastConnected = Date()
            if let gen = discovered.generation { device.generation = gen }
            if let fw = discovered.firmwareVersion {
                let lastRecorded = device.firmwareHistory.sorted { $0.recordedAt > $1.recordedAt }.first?.version
                if lastRecorded != fw {
                    let entry = FirmwareHistoryEntry(version: fw)
                    entry.device = device
                    device.firmwareHistory.append(entry)
                    context.insert(entry)
                }
                device.firmwareVersion = fw
            }
            if let pid = discovered.productID { device.productID = pid }
            try? context.save()
            return device
        }
        pendingLabelAddress = address
        pendingLabelName = discovered.name
        return nil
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
