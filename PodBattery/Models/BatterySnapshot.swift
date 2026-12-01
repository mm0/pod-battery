import Foundation
import SwiftData

@Model
final class BatterySnapshot {
    var timestamp: Date
    var leftPct: Int?
    var rightPct: Int?
    var casePct: Int?

    var session: BatterySession?

    init(timestamp: Date = Date(), leftPct: Int?, rightPct: Int?, casePct: Int?) {
        self.timestamp = timestamp
        self.leftPct = leftPct
        self.rightPct = rightPct
        self.casePct = casePct
    }
}
