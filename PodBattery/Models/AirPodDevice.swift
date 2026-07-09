import Foundation
import SwiftData

@Model
final class AirPodDevice {
    var id: UUID
    var bluetoothAddress: String
    var userLabel: String
    var firstSeen: Date
    var lastConnected: Date?
    var generation: String?
    var firmwareVersion: String?
    var productID: String?

    @Relationship(deleteRule: .cascade)
    var sessions: [BatterySession]

    @Relationship(deleteRule: .cascade)
    var firmwareHistory: [FirmwareHistoryEntry]

    init(bluetoothAddress: String, userLabel: String) {
        self.id = UUID()
        self.bluetoothAddress = bluetoothAddress
        self.userLabel = userLabel
        self.firstSeen = Date()
        self.sessions = []
        self.firmwareHistory = []
    }
}
