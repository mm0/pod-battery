import Foundation
import SwiftData

enum SessionType: String, Codable {
    case passive   = "passive"
    case drainTest = "drainTest"
    case chargeTest = "chargeTest"

    var displayName: String {
        switch self {
        case .passive:    return "Passive"
        case .drainTest:  return "Drain Test"
        case .chargeTest: return "Charge Cycle"
        }
    }
}

@Model
final class BatterySession {
    var id: UUID
    var type: SessionType
    var startDate: Date
    var endDate: Date?
    var startLeftPct: Int?
    var startRightPct: Int?
    var startCasePct: Int?

    @Relationship(deleteRule: .cascade)
    var snapshots: [BatterySnapshot]

    var device: AirPodDevice?

    init(type: SessionType, startDate: Date = Date()) {
        self.id = UUID()
        self.type = type
        self.startDate = startDate
        self.snapshots = []
    }

    var duration: TimeInterval? {
        guard let end = endDate else { return nil }
        return end.timeIntervalSince(startDate)
    }

    var isActive: Bool { endDate == nil }

    /// Drain rate in % per hour (positive = battery falling). Used for drainTest sessions.
    func drainRate(for pod: Pod) -> Double? {
        let levels = podLevels(for: pod)
        guard levels.count >= 2, let dur = duration, dur > 0 else { return nil }
        return Double(levels.first! - levels.last!) / (dur / 3600)
    }

    /// Charge rate in % per hour (positive = battery rising). Used for chargeTest sessions.
    func chargeRate(for pod: Pod) -> Double? {
        let levels = podLevels(for: pod)
        guard levels.count >= 2, let dur = duration, dur > 0 else { return nil }
        return Double(levels.last! - levels.first!) / (dur / 3600)
    }

    // MARK: - Pod helpers

    enum Pod { case left, right, `case` }

    private func podLevels(for pod: Pod) -> [Int] {
        snapshots.compactMap { snap -> Int? in
            switch pod {
            case .left:  return snap.leftPct
            case .right: return snap.rightPct
            case .case:  return snap.casePct
            }
        }
    }
}
