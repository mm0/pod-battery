import SwiftUI
import SwiftData

struct HistoryView: View {

    let device: AirPodDevice
    @Environment(\.modelContext) private var modelContext

    private var sortedSessions: [BatterySession] {
        device.sessions.sorted { $0.startDate > $1.startDate }
    }

    var body: some View {
        NavigationStack {
            if sortedSessions.isEmpty {
                ContentUnavailableView(
                    "No History Yet",
                    systemImage: "clock",
                    description: Text("Session data will appear here as you use your AirPods.")
                )
            } else {
                List(sortedSessions) { session in
                    NavigationLink(destination: SessionDetailView(session: session)) {
                        SessionRowView(session: session)
                    }
                }
            }
        }
    }
}

struct SessionRowView: View {
    let session: BatterySession

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(session.type.displayName, systemImage: typeIcon)
                    .font(.headline)
                    .foregroundStyle(sessionColor)

                Spacer()

                if let dur = session.duration {
                    Text(formatDuration(dur))
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                } else {
                    TimelineView(.periodic(from: session.startDate, by: 1)) { ctx in
                        Text(formatElapsed(from: ctx.date))
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.green)
                    }
                }
            }

            Text(session.startDate.formatted(date: .abbreviated, time: .shortened))
                .font(.caption)
                .foregroundStyle(.secondary)

            if let start = startSummary {
                Text(start)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let drain = drainSummary {
                Text(drain)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .padding(.vertical, 4)
    }

    private var sessionColor: Color {
        switch session.type {
        case .drainTest:  return .orange
        case .chargeTest: return .green
        case .passive:    return .blue
        }
    }

    private var typeIcon: String {
        switch session.type {
        case .drainTest:  return "bolt"
        case .chargeTest: return "battery.100.bolt"
        case .passive:    return "eye"
        }
    }

    private var startSummary: String? {
        var parts: [String] = []
        if let l = session.startLeftPct  { parts.append("L:\(l)%") }
        if let r = session.startRightPct { parts.append("R:\(r)%") }
        if let c = session.startCasePct  { parts.append("Case:\(c)%") }
        guard !parts.isEmpty else { return nil }
        let label = session.type == .chargeTest ? "In case" : "Start"
        return "\(label) — " + parts.joined(separator: "  ")
    }

    private var drainSummary: String? {
        guard session.endDate != nil else { return nil }
        switch session.type {
        case .drainTest:
            var parts: [String] = []
            if let r = session.drainRate(for: .left)  { parts.append("L: \(String(format: "%.1f", r))%/h") }
            if let r = session.drainRate(for: .right) { parts.append("R: \(String(format: "%.1f", r))%/h") }
            return parts.isEmpty ? nil : "Drain — " + parts.joined(separator: "  ")
        case .chargeTest:
            let endSnap = session.snapshots.sorted { $0.timestamp < $1.timestamp }.last
            var parts: [String] = []
            if let l = endSnap?.leftPct  { parts.append("L:\(l)%") }
            if let r = endSnap?.rightPct { parts.append("R:\(r)%") }
            if let c = endSnap?.casePct  { parts.append("Case:\(c)%") }
            return parts.isEmpty ? nil : "Out of case — " + parts.joined(separator: "  ")
        case .passive:
            guard session.endDate != nil else { return nil }
            var parts: [String] = []
            if let r = session.drainRate(for: .left)  { parts.append("L: \(String(format: "%.1f", r))%/h") }
            if let r = session.drainRate(for: .right) { parts.append("R: \(String(format: "%.1f", r))%/h") }
            return parts.isEmpty ? nil : "Drain — " + parts.joined(separator: "  ")
        }
    }

    private func formatDuration(_ t: TimeInterval) -> String {
        let h = Int(t) / 3600
        let m = (Int(t) % 3600) / 60
        if h > 0 { return "\(h)h \(m)m" }
        return "\(m)m"
    }

    private func formatElapsed(from now: Date) -> String {
        let elapsed = max(0, now.timeIntervalSince(session.startDate))
        let h = Int(elapsed) / 3600
        let m = (Int(elapsed) % 3600) / 60
        let s = Int(elapsed) % 60
        return h > 0 ? "\(h)h \(m)m" : "\(m)m \(s)s"
    }
}
