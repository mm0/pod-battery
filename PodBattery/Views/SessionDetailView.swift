import SwiftUI
import Charts

struct SessionDetailView: View {

    let session: BatterySession

    private var sortedSnapshots: [BatterySnapshot] {
        session.snapshots.sorted { $0.timestamp < $1.timestamp }
    }

    @State private var hoverSnap: BatterySnapshot? = nil
    @State private var chartWindow: ChartWindow = .all
    @State private var showLeft = true
    @State private var showRight = true
    @State private var showCase = true

    enum ChartWindow: String, CaseIterable {
        case all    = "All"
        case threeH = "3h"
        case oneH   = "1h"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                summaryCard
                if !sortedSnapshots.isEmpty {
                    chartCard
                } else {
                    ContentUnavailableView(
                        "No Snapshot Data",
                        systemImage: "chart.line.downtrend.xyaxis",
                        description: Text("No battery readings were recorded for this session.")
                    )
                }
            }
            .padding()
        }
        .navigationTitle(sessionTitle)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Export CSV", systemImage: "square.and.arrow.up") {
                    exportCSV()
                }
                .disabled(sortedSnapshots.isEmpty)
            }
        }
    }

    private func exportCSV() {
        let data = ExportService.csvData(for: session)
        let date = DateFormatter.localizedString(from: session.startDate, dateStyle: .short, timeStyle: .none)
            .replacingOccurrences(of: "/", with: "-")
        ExportService.save(data: data,
                           suggestedName: "session-\(session.type.rawValue)-\(date).csv",
                           type: .commaSeparatedText)
    }

    // MARK: - Summary

    private var summaryCard: some View {
        VStack(spacing: 12) {
            HStack {
                Label(session.type.displayName, systemImage: typeIcon)
                    .font(.headline)
                    .foregroundStyle(typeColor)
                Spacer()
                if let dur = session.duration {
                    Text(formatDuration(dur))
                        .font(.headline.monospacedDigit())
                }
            }

            Divider()

            HStack(spacing: 0) {
                statCol("Start", left: session.startLeftPct, right: session.startRightPct, cas: session.startCasePct)
                Divider().frame(height: 44)
                statCol("End", left: endLeft, right: endRight, cas: endCase)
                if session.type == .drainTest {
                    Divider().frame(height: 44)
                    rateCol
                } else if session.type == .chargeTest {
                    Divider().frame(height: 44)
                    chargeRateCol
                }
            }
        }
        .padding()
        .background(RoundedRectangle(cornerRadius: 12).fill(.regularMaterial))
    }

    private func statCol(_ title: String, left: Int?, right: Int?, cas: Int?) -> some View {
        VStack(spacing: 4) {
            Text(title)
                .font(.caption.bold())
                .foregroundStyle(.secondary)
            HStack(spacing: 12) {
                podStat("L", pct: left)
                podStat("R", pct: right)
                podStat("Case", pct: cas)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func podStat(_ label: String, pct: Int?) -> some View {
        VStack(spacing: 2) {
            Text(pct.map { "\($0)%" } ?? "–")
                .font(.subheadline.monospacedDigit().bold())
                .foregroundStyle(pct.map { Color.battery($0) } ?? Color.secondary)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private var chargeRateCol: some View {
        VStack(spacing: 4) {
            Text("Charge rate")
                .font(.caption.bold())
                .foregroundStyle(.secondary)
            HStack(spacing: 12) {
                if let r = session.chargeRate(for: .left)  { rateStat("L", rate: r) }
                if let r = session.chargeRate(for: .right) { rateStat("R", rate: r) }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var rateCol: some View {
        VStack(spacing: 4) {
            Text("Drain rate")
                .font(.caption.bold())
                .foregroundStyle(.secondary)
            HStack(spacing: 12) {
                if let r = session.drainRate(for: .left) {
                    rateStat("L", rate: r)
                }
                if let r = session.drainRate(for: .right) {
                    rateStat("R", rate: r)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func rateStat(_ label: String, rate: Double) -> some View {
        VStack(spacing: 2) {
            Text(String(format: "%.1f%%/h", rate))
                .font(.subheadline.monospacedDigit().bold())
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Chart

    private func visibleSnapshots(for window: ChartWindow) -> [BatterySnapshot] {
        let all = sortedSnapshots
        guard window != .all, let last = all.last else { return all }
        let hours: Double = window == .oneH ? 1 : 3
        let cutoff = last.timestamp.addingTimeInterval(-hours * 3600)
        return all.filter { $0.timestamp >= cutoff }
    }

    private var chartCard: some View {
        let snaps = visibleSnapshots(for: chartWindow)
        let showWindowPicker = (session.duration ?? 0) > 3600
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Battery over time")
                    .font(.headline)
                Spacer()
                HStack(spacing: 4) {
                    PodToggleButton(label: "L",    color: .blue,   isOn: $showLeft)
                    PodToggleButton(label: "R",    color: .green,  isOn: $showRight)
                    PodToggleButton(label: "Case", color: .orange, isOn: $showCase)
                }
                if showWindowPicker {
                    Picker("Window", selection: $chartWindow) {
                        ForEach(ChartWindow.allCases, id: \.self) { w in
                            Text(w.rawValue).tag(w)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 140)
                    .padding(.leading, 4)
                }
            }

            Chart {
                ForEach(snaps) { snap in
                    if showLeft, let l = snap.leftPct {
                        LineMark(x: .value("Time", snap.timestamp), y: .value("%", l))
                            .foregroundStyle(by: .value("Pod", "Left"))
                            .interpolationMethod(.monotone)
                    }
                    if showRight, let r = snap.rightPct {
                        LineMark(x: .value("Time", snap.timestamp), y: .value("%", r))
                            .foregroundStyle(by: .value("Pod", "Right"))
                            .interpolationMethod(.monotone)
                    }
                    if showCase, let c = snap.casePct {
                        LineMark(x: .value("Time", snap.timestamp), y: .value("%", c))
                            .foregroundStyle(by: .value("Pod", "Case"))
                            .interpolationMethod(.monotone)
                    }
                }
                if let h = hoverSnap {
                    RuleMark(x: .value("Time", h.timestamp))
                        .foregroundStyle(.secondary.opacity(0.5))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4]))
                        .annotation(position: .top, alignment: .center, spacing: 4) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(h.timestamp.formatted(.dateTime.hour().minute().second()))
                                    .font(.caption2).foregroundStyle(.secondary)
                                if let l = h.leftPct  { Text("L: \(l)%").font(.caption.bold()).foregroundStyle(.blue) }
                                if let r = h.rightPct { Text("R: \(r)%").font(.caption.bold()).foregroundStyle(.green) }
                                if let c = h.casePct  { Text("Case: \(c)%").font(.caption.bold()).foregroundStyle(.orange) }
                            }
                            .padding(6)
                            .background(RoundedRectangle(cornerRadius: 6).fill(.regularMaterial))
                        }
                }
            }
            .chartYScale(domain: 0...100)
            .chartYAxis {
                AxisMarks(values: [0, 25, 50, 75, 100]) { v in
                    AxisGridLine()
                    AxisValueLabel { Text("\(v.as(Int.self) ?? 0)%") }
                }
            }
            .chartXAxis {
                AxisMarks(preset: .automatic, values: .automatic(desiredCount: 5)) { _ in
                    AxisGridLine()
                    AxisValueLabel(format: xAxisFormat)
                }
            }
            .chartForegroundStyleScale(["Left": Color.blue, "Right": Color.green, "Case": Color.orange])
            .chartOverlay { proxy in
                GeometryReader { geo in
                    Rectangle().fill(.clear).contentShape(Rectangle())
                        .onContinuousHover { phase in
                            switch phase {
                            case .active(let loc):
                                let x = loc.x - geo[proxy.plotFrame!].minX
                                if let date: Date = proxy.value(atX: x) {
                                    hoverSnap = snaps.min(by: {
                                        abs($0.timestamp.timeIntervalSince(date)) <
                                        abs($1.timestamp.timeIntervalSince(date))
                                    })
                                }
                            case .ended:
                                hoverSnap = nil
                            }
                        }
                }
            }
            .frame(height: 220)
        }
        .padding()
        .background(RoundedRectangle(cornerRadius: 12).fill(.regularMaterial))
    }

    // MARK: - Helpers

    private var sessionTitle: String {
        session.startDate.formatted(date: .abbreviated, time: .shortened)
    }

    private var endLeft: Int?  { sortedSnapshots.last?.leftPct }
    private var endRight: Int? { sortedSnapshots.last?.rightPct }
    private var endCase: Int?  { sortedSnapshots.last?.casePct }

    private var xAxisFormat: Date.FormatStyle {
        guard let duration = session.duration else { return .dateTime.hour().minute() }
        return duration > 3600 ? .dateTime.hour().minute() : .dateTime.minute().second()
    }

    private var typeIcon: String {
        switch session.type {
        case .drainTest:  return "bolt"
        case .chargeTest: return "battery.100.bolt"
        case .passive:    return "eye"
        }
    }

    private var typeColor: Color {
        switch session.type {
        case .drainTest:  return .orange
        case .chargeTest: return .green
        case .passive:    return .blue
        }
    }

    private func formatDuration(_ t: TimeInterval) -> String {
        let h = Int(t) / 3600
        let m = (Int(t) % 3600) / 60
        if h > 0 { return "\(h)h \(m)m" }
        return "\(m)m"
    }
}
