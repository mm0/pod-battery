import SwiftUI
import SwiftData
import Charts

struct StatsView: View {

    @EnvironmentObject var sessionVM: SessionViewModel
    @Environment(\.modelContext) private var modelContext
    let device: AirPodDevice

    @State private var statedHoursText: String = ""

    /// Apple's stated listening time converted to a %/hr rate, for the trend chart's
    /// reference line. `nil` when the user hasn't set (or has cleared) a value.
    private var specRatePerHour: Double? {
        guard let hours = device.statedListeningHours, hours > 0 else { return nil }
        return 100.0 / hours
    }

    var leftStats: SessionViewModel.PodStats  { sessionVM.stats(for: device, pod: .left) }
    var rightStats: SessionViewModel.PodStats { sessionVM.stats(for: device, pod: .right) }
    var caseStats: SessionViewModel.PodStats  { sessionVM.stats(for: device, pod: .case) }

    var drainTestCount: Int {
        device.sessions.filter { $0.type == .drainTest && $0.endDate != nil }.count
    }

    var chargeCycleCount: Int {
        device.sessions.filter { $0.type == .chargeTest && $0.endDate != nil }.count
    }

    var passiveSessionCount: Int {
        device.sessions.filter { $0.type == .passive && $0.endDate != nil }.count
    }

    // MARK: - Trend window

    enum TrendWindow: String, CaseIterable {
        case oneDay   = "1d"
        case threeDays = "3d"
        case oneWeek  = "1W"
        case all      = "All"

        func cutoff(from now: Date = Date()) -> Date? {
            let cal = Calendar.current
            switch self {
            case .oneDay:    return cal.date(byAdding: .day, value: -1, to: now)
            case .threeDays: return cal.date(byAdding: .day, value: -3, to: now)
            case .oneWeek:   return cal.date(byAdding: .day, value: -7, to: now)
            case .all:       return nil
            }
        }

        var axisFormat: Date.FormatStyle {
            switch self {
            case .oneDay:    return .dateTime.hour()
            case .threeDays: return .dateTime.month(.abbreviated).day().hour()
            case .oneWeek, .all: return .dateTime.month(.abbreviated).day()
            }
        }
    }

    @State private var trendWindow: TrendWindow = .all

    // MARK: - Trend data

    private struct RatePoint: Identifiable {
        let id: String
        let date: Date
        let pod: String
        let rate: Double
    }

    private var drainTestRatePoints: [RatePoint] {
        device.sessions
            .filter { $0.type == .drainTest && $0.endDate != nil }
            .sorted { $0.startDate < $1.startDate }
            .flatMap { s -> [RatePoint] in
                var pts: [RatePoint] = []
                if let r = s.drainRate(for: .left)  { pts.append(RatePoint(id: "\(s.id)-L", date: s.startDate, pod: "Left",  rate: r)) }
                if let r = s.drainRate(for: .right) { pts.append(RatePoint(id: "\(s.id)-R", date: s.startDate, pod: "Right", rate: r)) }
                return pts
            }
    }

    private var passiveRatePoints: [RatePoint] {
        device.sessions
            .filter { $0.type == .passive && $0.endDate != nil }
            .sorted { $0.startDate < $1.startDate }
            .flatMap { s -> [RatePoint] in
                var pts: [RatePoint] = []
                if let r = s.drainRate(for: .left)  { pts.append(RatePoint(id: "\(s.id)-L", date: s.startDate, pod: "Left",  rate: r)) }
                if let r = s.drainRate(for: .right) { pts.append(RatePoint(id: "\(s.id)-R", date: s.startDate, pod: "Right", rate: r)) }
                return pts
            }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                if drainTestCount == 0 && chargeCycleCount == 0 && passiveSessionCount == 0 {
                    ContentUnavailableView(
                        "No Data Yet",
                        systemImage: "chart.line.uptrend.xyaxis",
                        description: Text("Keep the app running with your AirPods connected — battery trends will appear here automatically.")
                    )
                    .padding()
                } else {
                    if drainTestCount > 0 {
                        statsGrid
                        drainRateSection
                        if drainTestCount >= 2 {
                            trendSection(
                                title: "Drain Rate Trend",
                                subtitle: "Controlled tests — lower is better",
                                points: drainTestRatePoints,
                                bestLeft: leftStats.bestDrainRatePerHour,
                                bestRight: rightStats.bestDrainRatePerHour,
                                specRate: specRatePerHour
                            )
                        }
                        specReferenceEditor
                        if drainTestCount >= 4 {
                            healthTrendSection
                        }
                    }
                    if chargeCycleCount > 0 {
                        chargeSection
                    }
                    if passiveSessionCount > 0 {
                        passiveDrainSection
                        if passiveSessionCount >= 2 {
                            trendSection(
                                title: "Passive Drain Trend",
                                subtitle: "Real-world use — lower is better",
                                points: passiveRatePoints,
                                bestLeft: nil,
                                bestRight: nil,
                                specRate: nil
                            )
                        }
                    }
                }
            }
            .padding()
        }
    }

    // MARK: - Health trend chart

    /// Firmware updates (excluding the first-seen baseline) that fall inside the plotted range.
    private func firmwareChanges(in points: [RatePoint]) -> [FirmwareHistoryEntry] {
        guard let first = points.map(\.date).min(), let last = points.map(\.date).max() else { return [] }
        return device.firmwareHistory
            .sorted { $0.recordedAt < $1.recordedAt }
            .dropFirst()
            .filter { $0.recordedAt >= first && $0.recordedAt <= last }
    }

    @ViewBuilder
    private func trendSection(title: String, subtitle: String, points: [RatePoint], bestLeft: Double?, bestRight: Double?, specRate: Double?) -> some View {
        let visible: [RatePoint] = {
            guard let cutoff = trendWindow.cutoff() else { return points }
            return points.filter { $0.date >= cutoff }
        }()

        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Picker("Window", selection: $trendWindow) {
                    ForEach(TrendWindow.allCases, id: \.self) { w in
                        Text(w.rawValue).tag(w)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 160)
            }

            if visible.isEmpty {
                Text("No data in this period.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 60, alignment: .center)
            } else {
                Chart {
                    // Vertical markers where the firmware changed, so drain shifts can be
                    // compared against updates. The first entry is the baseline, not a change.
                    ForEach(firmwareChanges(in: visible)) { entry in
                        RuleMark(x: .value("Firmware", entry.recordedAt))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                            .foregroundStyle(.orange.opacity(0.7))
                            .annotation(position: .top, alignment: .leading, spacing: 2) {
                                Text(entry.version)
                                    .font(.caption2)
                                    .foregroundStyle(.orange)
                            }
                    }
                    ForEach(visible) { pt in
                        LineMark(x: .value("Date", pt.date), y: .value("%/hr", pt.rate))
                            .foregroundStyle(by: .value("Pod", pt.pod))
                            .interpolationMethod(.monotone)
                        PointMark(x: .value("Date", pt.date), y: .value("%/hr", pt.rate))
                            .foregroundStyle(by: .value("Pod", pt.pod))
                    }
                    if let best = [bestLeft, bestRight].compactMap({ $0 }).min() {
                        RuleMark(y: .value("Best", best))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4]))
                            .foregroundStyle(.secondary.opacity(0.5))
                            .annotation(position: .top, alignment: .trailing) {
                                Text("personal best")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                    }
                    if let specRate {
                        RuleMark(y: .value("Apple spec", specRate))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 3]))
                            .foregroundStyle(.purple.opacity(0.5))
                            .annotation(position: .bottom, alignment: .trailing) {
                                Text("Apple spec (as-new estimate)")
                                    .font(.caption2)
                                    .foregroundStyle(.purple)
                            }
                    }
                }
                .chartForegroundStyleScale(["Left": Color.blue, "Right": Color.green])
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                        AxisGridLine()
                        AxisValueLabel(format: trendWindow.axisFormat)
                    }
                }
                .chartYAxisLabel("%/hr", position: .leading)
                .frame(height: 160)
            }
        }
    }

    private var statsGrid: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Average Runtime — \(drainTestCount) \(drainTestCount == 1 ? "drain test" : "drain tests")")
                .font(.headline)

            if drainTestCount < 3 {
                HStack(spacing: 6) {
                    Image(systemName: "info.circle")
                        .foregroundStyle(.secondary)
                    Text(drainTestCount == 1
                         ? "Based on 1 test — run a few more for reliable averages."
                         : "Based on \(drainTestCount) tests — run a few more for reliable averages.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 16) {
                PodStatCard(podName: "Left",  icon: "airpod.left",  stats: leftStats)
                PodStatCard(podName: "Right", icon: "airpod.right", stats: rightStats)
                PodStatCard(podName: "Case",  icon: "case.fill", stats: caseStats)
            }
        }
    }

    // MARK: - Apple spec reference (configurable)

    private var specReferenceEditor: some View {
        HStack(spacing: 8) {
            Image(systemName: "ruler")
                .foregroundStyle(.purple)
                .font(.caption)
            Text("Apple spec reference:")
                .font(.caption)
                .foregroundStyle(.secondary)
            TextField("hours", text: $statedHoursText)
                .textFieldStyle(.roundedBorder)
                .frame(width: 50)
                .onSubmit { saveStatedHours() }
            Text("h listening time")
                .font(.caption)
                .foregroundStyle(.secondary)
            if device.statedListeningHours != nil {
                Button("Clear") {
                    statedHoursText = ""
                    saveStatedHours()
                }
                .buttonStyle(.plain)
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .onAppear {
            // Auto-fill with a best-guess default (by generation) the first time this
            // device is viewed, so the reference line appears without requiring the user
            // to type anything — but it stays fully editable/clearable afterward.
            if device.statedListeningHours == nil {
                device.statedListeningHours = defaultStatedListeningHours(forGeneration: device.generation)
                try? modelContext.save()
            }
            if statedHoursText.isEmpty, let hours = device.statedListeningHours {
                statedHoursText = String(format: hours.truncatingRemainder(dividingBy: 1) == 0 ? "%.0f" : "%.1f", hours)
            }
        }
    }

    private func saveStatedHours() {
        let trimmed = statedHoursText.trimmingCharacters(in: .whitespaces)
        device.statedListeningHours = Double(trimmed).flatMap { $0 > 0 ? $0 : nil }
        try? modelContext.save()
    }

    // MARK: - Battery health trend (early tests vs. recent tests)

    struct DrainTrend {
        let percentChange: Double  // positive = drain rate increased (worse)
    }

    /// Compares the average drain rate of your earliest drain tests to your most recent
    /// ones, so degradation shows up as one headline number instead of requiring you to
    /// read the trend chart's slope yourself.
    private func drainTrend(for pod: BatterySession.Pod) -> DrainTrend? {
        let rates = device.sessions
            .filter { $0.type == .drainTest && $0.endDate != nil }
            .sorted { $0.startDate < $1.startDate }
            .compactMap { $0.drainRate(for: pod) }
        guard rates.count >= 4 else { return nil }

        let windowSize = max(2, rates.count / 3)
        let baselineAvg = rates.prefix(windowSize).reduce(0, +) / Double(windowSize)
        let recentAvg = rates.suffix(windowSize).reduce(0, +) / Double(windowSize)
        guard baselineAvg > 0 else { return nil }

        return DrainTrend(percentChange: (recentAvg - baselineAvg) / baselineAvg * 100)
    }

    private var healthTrendSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Battery Health Trend")
                .font(.headline)
            Text("Your earliest drain tests vs. your most recent ones")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack(spacing: 16) {
                HealthTrendCard(podName: "Left",  trend: drainTrend(for: .left))
                HealthTrendCard(podName: "Right", trend: drainTrend(for: .right))
            }
        }
    }

    private var drainRateSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Drain Rate (drain tests only)")
                .font(.headline)

            HStack(spacing: 16) {
                DrainRateCard(podName: "Left",  rate: leftStats.avgDrainRatePerHour,  bestRate: leftStats.bestDrainRatePerHour)
                DrainRateCard(podName: "Right", rate: rightStats.avgDrainRatePerHour, bestRate: rightStats.bestDrainRatePerHour)
            }
        }
    }

    // MARK: - Charge section

    private var chargeSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Charge Performance — \(chargeCycleCount) \(chargeCycleCount == 1 ? "event" : "events") recorded")
                .font(.headline)

            Text("Full cycles (≤20% → ≥85%) shown per pod below — partial top-ups count as events but not full cycles")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack(spacing: 16) {
                ChargeTimeCard(podName: "Left",  stats: chargeStats(for: .left))
                ChargeTimeCard(podName: "Right", stats: chargeStats(for: .right))
            }

            if chargeStats(for: .left).isBadBattery || chargeStats(for: .right).isBadBattery {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                    Text("Fast charge detected — stems that charge 0→100 in under 30 min likely have degraded battery cells.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8).fill(.red.opacity(0.08)))
            }
        }
    }

    // MARK: - Passive drain section

    private var passiveDrainSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Passive Drain Rate — \(passiveSessionCount) \(passiveSessionCount == 1 ? "session" : "sessions")")
                .font(.headline)
            Text("Measured during normal use. Run a drain test for a controlled comparison.")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(spacing: 16) {
                DrainRateCard(podName: "Left",  rate: passiveDrainRate(for: .left))
                DrainRateCard(podName: "Right", rate: passiveDrainRate(for: .right))
            }
        }
    }

    private func passiveDrainRate(for pod: BatterySession.Pod) -> Double? {
        let sessions = device.sessions.filter { $0.type == .passive && $0.endDate != nil }
        let rates = sessions.compactMap { $0.drainRate(for: pod) }
        guard !rates.isEmpty else { return nil }
        return rates.reduce(0, +) / Double(rates.count)
    }

    struct ChargeCycleStats {
        var avgMinutes: Double?
        var fastestMinutes: Double?
        var cycleCount: Int
        var isBadBattery: Bool  // charges full cycle in < 30 min
    }

    private func chargeStats(for pod: BatterySession.Pod) -> ChargeCycleStats {
        let cycles = device.sessions.filter { $0.type == .chargeTest && $0.endDate != nil }

        let fullCycles = cycles.filter { session in
            let start: Int?
            let endPct: Int?
            let endSnap = session.snapshots.sorted { $0.timestamp < $1.timestamp }.last
            switch pod {
            case .left:
                start = session.startLeftPct
                endPct = endSnap?.leftPct
            case .right:
                start = session.startRightPct
                endPct = endSnap?.rightPct
            case .case:
                start = session.startCasePct
                endPct = endSnap?.casePct
            }
            return (start ?? 100) <= 20 && (endPct ?? 0) >= 85
        }

        let minutes = fullCycles.compactMap { $0.duration.map { $0 / 60 } }
        let avg = minutes.isEmpty ? nil : minutes.reduce(0, +) / Double(minutes.count)
        let isBad = (avg ?? 999) < 30 && !minutes.isEmpty

        return ChargeCycleStats(
            avgMinutes: avg,
            fastestMinutes: minutes.min(),
            cycleCount: fullCycles.count,
            isBadBattery: isBad
        )
    }
}

// MARK: - Charge time card

struct ChargeTimeCard: View {
    let podName: String
    let stats: StatsView.ChargeCycleStats

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Text(podName)
                    .font(.caption.bold())
                Spacer()
                if stats.isBadBattery {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                        .font(.caption)
                }
            }

            if let avg = stats.avgMinutes {
                Text(formatMinutes(avg))
                    .font(.title3.bold())
                    .foregroundStyle(stats.isBadBattery ? .red : .primary)
                Text("avg 0→100")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if let fastest = stats.fastestMinutes, stats.cycleCount > 1 {
                    Text("Fastest: \(formatMinutes(fastest))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Text("\(stats.cycleCount) full \(stats.cycleCount == 1 ? "cycle" : "cycles")")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            } else {
                Text("–")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                Text("no full cycles yet")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding()
        .frame(maxWidth: .infinity)
        .background {
            RoundedRectangle(cornerRadius: 12)
                .fill(stats.isBadBattery ? AnyShapeStyle(.red.opacity(0.07)) : AnyShapeStyle(.regularMaterial))
        }
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(stats.isBadBattery ? Color.red.opacity(0.3) : Color.clear, lineWidth: 1)
        )
    }

    private func formatMinutes(_ m: Double) -> String {
        let h = Int(m) / 60
        let min = Int(m) % 60
        return h > 0 ? "\(h)h \(min)m" : "\(min)m"
    }
}

struct HealthTrendCard: View {
    let podName: String
    let trend: StatsView.DrainTrend?

    var body: some View {
        VStack(spacing: 6) {
            Text(podName)
                .font(.caption.bold())

            if let trend {
                let worse = trend.percentChange > 0.5
                let better = trend.percentChange < -0.5
                Text(String(format: "%@%.0f%%", trend.percentChange >= 0 ? "+" : "", trend.percentChange))
                    .font(.title3.bold())
                    .foregroundStyle(worse ? (trend.percentChange >= 15 ? .red : .orange) : (better ? .green : .secondary))
                Text(worse ? "faster drain vs. early tests" : (better ? "improved vs. early tests" : "steady"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else {
                Text("–")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                Text("not enough data")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding()
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 12).fill(.regularMaterial))
    }
}

struct PodStatCard: View {
    let podName: String
    let icon: String
    let stats: SessionViewModel.PodStats

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(.blue)

            Text(podName)
                .font(.caption.bold())

            if let avg = stats.avgRuntime {
                Text(formatDuration(avg))
                    .font(.title3.bold())
                Text("avg")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("–")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }

            Divider()

            HStack {
                VStack {
                    Text(stats.bestRuntime.map { formatDuration($0) } ?? "–")
                        .font(.caption.monospacedDigit())
                    Text("best")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                VStack {
                    Text(stats.worstRuntime.map { formatDuration($0) } ?? "–")
                        .font(.caption.monospacedDigit())
                    Text("worst")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding()
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 12).fill(.regularMaterial))
    }

    private func formatDuration(_ t: TimeInterval) -> String {
        let h = Int(t) / 3600
        let m = (Int(t) % 3600) / 60
        if h > 0 { return "\(h)h \(m)m" }
        return "\(m)m"
    }
}

struct DrainRateCard: View {
    let podName: String
    let rate: Double?
    var bestRate: Double? = nil

    var body: some View {
        HStack {
            Text(podName)
                .font(.subheadline.bold())
            Spacer()
            if let r = rate {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(String(format: "%.1f%%/hr", r))
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.orange)
                    if let best = bestRate, best > 0, r > best {
                        let delta = (r - best) / best * 100
                        Text(String(format: "+%.0f%% vs best", delta))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(delta >= 20 ? .red : .secondary)
                    }
                }
            } else {
                Text("–")
                    .foregroundStyle(.secondary)
            }
        }
        .padding()
        .background(RoundedRectangle(cornerRadius: 10).fill(.regularMaterial))
    }
}
