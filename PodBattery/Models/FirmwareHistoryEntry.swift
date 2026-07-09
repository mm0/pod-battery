import Foundation
import SwiftData

@Model
final class FirmwareHistoryEntry {
    var version: String
    var recordedAt: Date
    var device: AirPodDevice?

    init(version: String) {
        self.version = version
        self.recordedAt = Date()
    }
}
