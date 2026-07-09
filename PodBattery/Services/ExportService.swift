import Foundation
import AppKit
import UniformTypeIdentifiers

// MARK: - Full personal export model

private struct DeviceExport: Encodable {
    let exportedAt: Date
    let appVersion: String
    let device: DeviceInfo
    let sessions: [SessionExport]

    struct DeviceInfo: Encodable {
        let label: String
        let generation: String?
        let firmwareVersion: String?
        let productID: String?
        let bluetoothAddress: String
        let firstSeen: Date
        let lastConnected: Date?
    }

    struct SessionExport: Encodable {
        let id: String
        let type: String
        let startDate: Date
        let endDate: Date?
        let durationSeconds: Double?
        let startBattery: BatteryPoint
        let snapshots: [SnapshotExport]
    }

    struct BatteryPoint: Encodable {
        let left: Int?
        let right: Int?
        let `case`: Int?
    }

    struct SnapshotExport: Encodable {
        let timestamp: Date
        let left: Int?
        let right: Int?
        let `case`: Int?
    }
}

// MARK: - Community (anonymized) export model
//
// Schema designed for web aggregation: no personal identifiers, no raw snapshots.
// All timestamps omitted. Suitable for multi-user stat comparison by model/firmware.

private struct CommunityExport: Encodable {
    let schema: String            // "airpod-tester/v1" — lets web tool version-gate ingestion
    let exportedAt: String        // date only (no time) to limit precision
    let appVersion: String
    let device: DeviceStats

    struct DeviceStats: Encodable {
        let generation: String?
        let firmwareVersion: String?
        let productID: String?
        let drainTests: DrainStats?
        let chargeCycles: ChargeStats?
    }

    struct DrainStats: Encodable {
        let count: Int
        let left: PodDrainStats?
        let right: PodDrainStats?
    }

    struct PodDrainStats: Encodable {
        let avgRuntimeSeconds: Double
        let bestRuntimeSeconds: Double
        let worstRuntimeSeconds: Double
        let avgDrainRatePerHour: Double?
    }

    struct ChargeStats: Encodable {
        let totalCyclesRecorded: Int
        let left: PodChargeStats
        let right: PodChargeStats
    }

    struct PodChargeStats: Encodable {
        let fullCycleCount: Int         // cycles that went ≤20% → ≥85%
        let avgMinutes: Double?
        let fastestMinutes: Double?
        let isBadBattery: Bool          // avg full cycle < 30 min
    }
}

// MARK: - Export service

enum ExportService {

    // MARK: Single-session CSV

    static func csvData(for session: BatterySession) -> Data {
        let iso = ISO8601DateFormatter()
        var rows = ["timestamp,left_pct,right_pct,case_pct"]
        for snap in session.snapshots.sorted(by: { $0.timestamp < $1.timestamp }) {
            rows.append([
                iso.string(from: snap.timestamp),
                snap.leftPct.map(String.init) ?? "",
                snap.rightPct.map(String.init) ?? "",
                snap.casePct.map(String.init) ?? ""
            ].joined(separator: ","))
        }
        return rows.joined(separator: "\n").data(using: .utf8) ?? Data()
    }

    // MARK: Full personal JSON

    static func jsonData(for device: AirPodDevice) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]

        let completed = device.sessions
            .filter { $0.endDate != nil }
            .sorted { $0.startDate < $1.startDate }

        let export = DeviceExport(
            exportedAt: Date(),
            appVersion: appVersion,
            device: DeviceExport.DeviceInfo(
                label: device.userLabel,
                generation: device.generation,
                firmwareVersion: device.firmwareVersion,
                productID: device.productID,
                bluetoothAddress: device.bluetoothAddress,
                firstSeen: device.firstSeen,
                lastConnected: device.lastConnected
            ),
            sessions: completed.map { session in
                let snaps = session.snapshots
                    .sorted { $0.timestamp < $1.timestamp }
                    .map { DeviceExport.SnapshotExport(
                        timestamp: $0.timestamp,
                        left: $0.leftPct,
                        right: $0.rightPct,
                        case: $0.casePct
                    )}
                return DeviceExport.SessionExport(
                    id: session.id.uuidString,
                    type: session.type.rawValue,
                    startDate: session.startDate,
                    endDate: session.endDate,
                    durationSeconds: session.duration,
                    startBattery: DeviceExport.BatteryPoint(
                        left: session.startLeftPct,
                        right: session.startRightPct,
                        case: session.startCasePct
                    ),
                    snapshots: snaps
                )
            }
        )
        return try encoder.encode(export)
    }

    // MARK: Full personal CSV (one row per snapshot)

    static func csvData(for device: AirPodDevice) -> Data {
        let iso = ISO8601DateFormatter()
        var rows = ["session_id,session_type,timestamp,left_pct,right_pct,case_pct"]

        let completed = device.sessions
            .filter { $0.endDate != nil }
            .sorted { $0.startDate < $1.startDate }

        for session in completed {
            for snap in session.snapshots.sorted(by: { $0.timestamp < $1.timestamp }) {
                rows.append([
                    session.id.uuidString,
                    session.type.rawValue,
                    iso.string(from: snap.timestamp),
                    snap.leftPct.map(String.init) ?? "",
                    snap.rightPct.map(String.init) ?? "",
                    snap.casePct.map(String.init) ?? ""
                ].joined(separator: ","))
            }
        }
        return rows.joined(separator: "\n").data(using: .utf8) ?? Data()
    }

    // MARK: Community anonymized JSON

    static func communityExportData(for device: AirPodDevice) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]

        let drainSessions  = device.sessions.filter { $0.endDate != nil && $0.type == .drainTest }
        let chargeSessions = device.sessions.filter { $0.endDate != nil && $0.type == .chargeTest }

        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withFullDate]

        let drainStats: CommunityExport.DrainStats? = drainSessions.isEmpty ? nil :
            CommunityExport.DrainStats(
                count: drainSessions.count,
                left:  podDrainStats(drainSessions, pod: .left),
                right: podDrainStats(drainSessions, pod: .right)
            )

        let chargeStats: CommunityExport.ChargeStats? = chargeSessions.isEmpty ? nil :
            CommunityExport.ChargeStats(
                totalCyclesRecorded: chargeSessions.count,
                left:  podChargeStats(chargeSessions, pod: .left),
                right: podChargeStats(chargeSessions, pod: .right)
            )

        let export = CommunityExport(
            schema: "airpod-tester/v1",
            exportedAt: iso.string(from: Date()),
            appVersion: appVersion,
            device: CommunityExport.DeviceStats(
                generation: device.generation,
                firmwareVersion: device.firmwareVersion,
                productID: device.productID,
                drainTests: drainStats,
                chargeCycles: chargeStats
            )
        )
        return try encoder.encode(export)
    }

    // MARK: Save panel

    @MainActor
    static func save(data: Data, suggestedName: String, type utType: UTType) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = suggestedName
        panel.allowedContentTypes = [utType]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? data.write(to: url)
    }

    // MARK: - Private helpers

    private static var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
    }

    private static func podDrainStats(_ sessions: [BatterySession], pod: BatterySession.Pod) -> CommunityExport.PodDrainStats? {
        let runtimes = sessions.compactMap { $0.duration }
        guard !runtimes.isEmpty else { return nil }
        let rates = sessions.compactMap { $0.drainRate(for: pod) }
        return CommunityExport.PodDrainStats(
            avgRuntimeSeconds:    runtimes.reduce(0, +) / Double(runtimes.count),
            bestRuntimeSeconds:   runtimes.max()!,
            worstRuntimeSeconds:  runtimes.min()!,
            avgDrainRatePerHour:  rates.isEmpty ? nil : rates.reduce(0, +) / Double(rates.count)
        )
    }

    private static func podChargeStats(_ sessions: [BatterySession], pod: BatterySession.Pod) -> CommunityExport.PodChargeStats {
        let full = sessions.filter { session in
            let start: Int?
            let endPct: Int?
            let lastSnap = session.snapshots.sorted { $0.timestamp < $1.timestamp }.last
            switch pod {
            case .left:  start = session.startLeftPct;  endPct = lastSnap?.leftPct
            case .right: start = session.startRightPct; endPct = lastSnap?.rightPct
            case .case:  start = session.startCasePct;  endPct = lastSnap?.casePct
            }
            return (start ?? 100) <= 20 && (endPct ?? 0) >= 85
        }
        let minutes = full.compactMap { $0.duration.map { $0 / 60 } }
        let avg = minutes.isEmpty ? nil : minutes.reduce(0, +) / Double(minutes.count)
        return CommunityExport.PodChargeStats(
            fullCycleCount:  full.count,
            avgMinutes:      avg,
            fastestMinutes:  minutes.min(),
            isBadBattery:    (avg ?? 999) < 30 && !minutes.isEmpty
        )
    }
}
