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

    /// User-editable reference point for the drain-rate trend chart — Apple's stated
    /// listening time in hours for this pair when new. Pre-filled with a rough guess by
    /// generation, but left editable since Apple's published figures depend on test
    /// conditions (volume, ANC state) that won't exactly match the user's own setup.
    var statedListeningHours: Double?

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
