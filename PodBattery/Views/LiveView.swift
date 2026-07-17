import SwiftUI
import Charts

struct LiveView: View {

    @EnvironmentObject var monitor: AirPodMonitor
    @EnvironmentObject var sessionVM: SessionViewModel
    @Environment(\.modelContext) private var modelContext

    let device: AirPodDevice
    @ObservedObject var drainController: DrainTestController

    @State private var showingDrainSetup = false
    @State private var toneVolume: Float = 0.5
    @State private var drainSession: BatterySession?
    @State private var chartHoverSnap: DrainTestController.DrainSnapshot? = nil
    @State private var showDrainLeft = true
    @State private var showDrainRight = true
    @State private var showPassiveLeft = true
    @State private var showPassiveRight = true
    @State private var showPassiveCase = true

    var isConnected: Bool {
        monitor.isConnected(device.bluetoothAddress)
    }

    var levels: BatteryLevels? {
        guard isConnected else { return nil }
        return monitor.batteryLevels(for: device.bluetoothAddress)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {

                // ── Battery gauges ─────────────────────────────────────────
                if isConnected {
                    let cs = monitor.chargingState(for: device.bluetoothAddress)
                    HStack(spacing: 32) {
                        BatteryGauge(label: "Left",  pct: levels?.left,    icon: "airpod.left",  isCharging: cs?.left     == true)
                        BatteryGauge(label: "Right", pct: levels?.right,   icon: "airpod.right", isCharging: cs?.right    == true)
                        BatteryGauge(label: "Case",  pct: levels?.casePct, icon: "case.fill",    isCharging: cs?.caseUnit == true)
                    }
                    .padding()
                    .background(RoundedRectangle(cornerRadius: 16).fill(.regularMaterial))

                    // Session timer
                    if let session = sessionVM.activeSession(for: device.bluetoothAddress) {
                        SessionInfoCard(session: session)
                    }

                    Divider()

                    // ── Drain test area ────────────────────────────────────
                    if drainController.isRunning {
                        inlineRunningView
                    } else if showingDrainSetup {
                        inlineSetupView
                    } else {
                        idleControlsView
                    }

                } else {
                    ContentUnavailableView(
                        "Not Connected",
                        systemImage: "airpodspro",
                        description: Text("Connect this pair via Bluetooth or place AirPods in range.")
                    )
                }
            }
            .padding()
        }
    }

    // MARK: - Idle

    private var idleControlsView: some View {
        VStack(spacing: 12) {
            if let session = sessionVM.activeSession(for: device.bluetoothAddress) {
                passiveTrendChart(session: session)
            }

            if sessionVM.isPassiveSessionRunning(for: device.bluetoothAddress) {
                Text("Recording battery every 30 s")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
            }

            Divider()

            HStack {
                Text("Optional: run a drain test for a controlled runtime comparison.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Drain Test…") {
                    showingDrainSetup = true
                }
                .buttonStyle(.bordered)
                .disabled(!isConnected)
            }
        }
    }

    private func passiveTrendChart(session: BatterySession) -> some View {
        let snaps = session.snapshots.sorted { $0.timestamp < $1.timestamp }
        return Group {
            if snaps.count >= 2 {
                HStack(spacing: 4) {
                    Spacer()
                    PodToggleButton(label: "L",    color: .blue,   isOn: $showPassiveLeft)
                    PodToggleButton(label: "R",    color: .green,  isOn: $showPassiveRight)
                    PodToggleButton(label: "Case", color: .orange, isOn: $showPassiveCase)
                }
                Chart {
                    ForEach(snaps) { snap in
                        if showPassiveLeft, let l = snap.leftPct {
                            LineMark(x: .value("Time", snap.timestamp), y: .value("%", l))
                                .foregroundStyle(by: .value("Pod", "Left"))
                                .interpolationMethod(.monotone)
                        }
                        if showPassiveRight, let r = snap.rightPct {
                            LineMark(x: .value("Time", snap.timestamp), y: .value("%", r))
                                .foregroundStyle(by: .value("Pod", "Right"))
                                .interpolationMethod(.monotone)
                        }
                        if showPassiveCase, let c = snap.casePct {
                            LineMark(x: .value("Time", snap.timestamp), y: .value("%", c))
                                .foregroundStyle(by: .value("Pod", "Case"))
                                .interpolationMethod(.monotone)
                        }
                    }
                }
                .chartYScale(domain: 0...100)
                .chartYAxis {
                    AxisMarks(values: [0, 50, 100]) { v in
                        AxisGridLine()
                        AxisValueLabel { Text("\(v.as(Int.self) ?? 0)%") }
                    }
                }
                .chartXAxis {
                    AxisMarks(preset: .automatic, values: .automatic(desiredCount: 3)) { _ in
                        AxisGridLine()
                        AxisValueLabel(format: .dateTime.hour().minute())
                    }
                }
                .chartForegroundStyleScale(["Left": Color.blue, "Right": Color.green, "Case": Color.orange])
                .frame(height: 140)
                .padding(.top, 4)
            } else {
                Text("Waiting for readings…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(height: 40)
            }
        }
    }

    // MARK: - Setup panel (pre-test)

    private var inlineSetupView: some View {
        VStack(spacing: 14) {
            HStack {
                Label("Drain Test Setup", systemImage: "bolt.circle")
                    .font(.headline)
                    .foregroundStyle(.orange)
                Spacer()
                Button("Cancel") { showingDrainSetup = false }
                    .foregroundStyle(.secondary)
            }

            if let l = levels {
                HStack(spacing: 24) {
                    startBadge("L",    pct: l.left)
                    startBadge("R",    pct: l.right)
                    startBadge("Case", pct: l.casePct)
                }
                if (l.left ?? 100) < 20 || (l.right ?? 100) < 20 {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.yellow)
                        Text("One or both pods are below 20% — the test may end quickly.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            HStack(spacing: 8) {
                Image(systemName: "speaker.wave.2")
                    .foregroundStyle(.secondary)
                    .frame(width: 18)
                Slider(value: $toneVolume, in: 0.05...1.0, step: 0.05)
                Text("\(Int(toneVolume * 100))%")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 36, alignment: .trailing)
            }

            VStack(alignment: .leading, spacing: 6) {
                Label("Before you start, turn off in Settings/Control Center:", systemImage: "checklist")
                    .font(.caption.bold())
                    .foregroundStyle(.secondary)
                ForEach([
                    "Noise Control (Active Noise Cancellation / Transparency)",
                    "Auto Ear Detection (pauses audio when a pod is removed)",
                    "Personalized Volume",
                    "Conversation Awareness",
                    "Adaptive Audio",
                ], id: \.self) { item in
                    HStack(alignment: .top, spacing: 6) {
                        Text("•").foregroundStyle(.secondary)
                        Text(item)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Text("Each of these can change power draw or pause playback mid-test, skewing your results.")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .padding(.top, 2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10).fill(.orange.opacity(0.08)))

            Button("Begin Test") {
                showingDrainSetup = false
                startDrainTest()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
        .padding()
        .background(RoundedRectangle(cornerRadius: 14).fill(.regularMaterial))
    }

    // MARK: - Running view (inline, non-modal)

    private var inlineRunningView: some View {
        VStack(spacing: 14) {
            if let warning = drainController.routingWarning {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.yellow)
                    Text(warning)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            // Status bar
            HStack {
                Image(systemName: "waveform")
                    .foregroundStyle(.orange)
                    .symbolEffect(.variableColor.iterative)
                Text("Drain test running · \(formatElapsed(drainController.elapsedSeconds))")
                    .monospacedDigit()
                Spacer()
                HStack(spacing: 4) {
                    Image(systemName: volumeIcon)
                        .foregroundStyle(.secondary)
                    Text("\(Int(toneVolume * 100))%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Button("Stop") {
                    drainController.stop()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            // Live chart
            if drainController.snapshots.count >= 2 {
                HStack(spacing: 4) {
                    Spacer()
                    PodToggleButton(label: "L", color: .blue,  isOn: $showDrainLeft)
                    PodToggleButton(label: "R", color: .green, isOn: $showDrainRight)
                }
                drainChart
            } else {
                Text("Collecting data…")
                    .foregroundStyle(.secondary)
                    .frame(height: 160)
            }
        }
        .padding()
        .background(RoundedRectangle(cornerRadius: 14).fill(.orange.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.orange.opacity(0.25)))
    }

    private var drainChart: some View {
        let snaps = drainController.snapshots
        return Chart {
            ForEach(snaps) { snap in
                if showDrainLeft, let l = snap.left {
                    LineMark(x: .value("Time", snap.timestamp), y: .value("%", l))
                        .foregroundStyle(by: .value("Pod", "Left"))
                        .interpolationMethod(.monotone)
                }
                if showDrainRight, let r = snap.right {
                    LineMark(x: .value("Time", snap.timestamp), y: .value("%", r))
                        .foregroundStyle(by: .value("Pod", "Right"))
                        .interpolationMethod(.monotone)
                }
            }
            // Hover marker
            if let h = chartHoverSnap {
                RuleMark(x: .value("Time", h.timestamp))
                    .foregroundStyle(.secondary.opacity(0.5))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4]))
                    .annotation(position: .top, alignment: .center, spacing: 4) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(h.timestamp.formatted(.dateTime.hour().minute().second()))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            if let l = h.left  { Text("L: \(l)%").font(.caption.bold()).foregroundStyle(.blue) }
                            if let r = h.right { Text("R: \(r)%").font(.caption.bold()).foregroundStyle(.green) }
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
            AxisMarks(preset: .automatic, values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine()
                AxisValueLabel(format: .dateTime.hour().minute())
            }
        }
        .chartForegroundStyleScale(["Left": Color.blue, "Right": Color.green])
        .chartOverlay { proxy in
            GeometryReader { geo in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let loc):
                            let x = loc.x - geo[proxy.plotFrame!].minX
                            if let date: Date = proxy.value(atX: x) {
                                chartHoverSnap = snaps.min(by: {
                                    abs($0.timestamp.timeIntervalSince(date)) <
                                    abs($1.timestamp.timeIntervalSince(date))
                                })
                            }
                        case .ended:
                            chartHoverSnap = nil
                        }
                    }
            }
        }
        .frame(height: 180)
    }

    // MARK: - Helpers

    private func startBadge(_ label: String, pct: Int?) -> some View {
        VStack(spacing: 2) {
            Text(pct.map { "\($0)%" } ?? "–")
                .font(.title3.bold())
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var volumeIcon: String {
        toneVolume < 0.34 ? "speaker.wave.1" :
        toneVolume < 0.67 ? "speaker.wave.2" : "speaker.wave.3"
    }

    private func formatElapsed(_ t: TimeInterval) -> String {
        let h = Int(t) / 3600
        let m = (Int(t) % 3600) / 60
        let s = Int(t) % 60
        return h > 0 ? "\(h)h \(m)m" : "\(m)m \(s)s"
    }

    private func startDrainTest() {
        drainController.toneVolume = toneVolume
        drainSession = sessionVM.startDrainTestSession(for: device.bluetoothAddress)
        drainController.start { endDate in
            if let sess = drainSession {
                for snap in drainController.snapshots {
                    let s = BatterySnapshot(
                        timestamp: snap.timestamp,
                        leftPct: snap.left,
                        rightPct: snap.right,
                        casePct: snap.casePct
                    )
                    s.session = sess
                    sess.snapshots.append(s)
                    modelContext.insert(s)
                }
                try? modelContext.save()
            }
            sessionVM.endDrainTestSession(for: device.bluetoothAddress, endDate: endDate)
        }
    }
}

// MARK: - Battery gauge

struct BatteryGauge: View {
    let label: String
    let pct: Int?
    let icon: String
    var isCharging: Bool = false

    var color: Color {
        guard let p = pct else { return .gray }
        return .battery(p)
    }

    var body: some View {
        VStack(spacing: 8) {
            ZStack(alignment: .bottomTrailing) {
                Image(systemName: icon)
                    .font(.system(size: 32))
                    .foregroundStyle(color)
                if isCharging {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.yellow)
                        .padding(2)
                        .background(Circle().fill(.black.opacity(0.55)))
                        .offset(x: 6, y: 4)
                }
            }

            if let p = pct {
                Text("\(p)%")
                    .font(.title.bold())
                    .foregroundStyle(color)

                Gauge(value: Double(p), in: 0...100) {
                    EmptyView()
                }
                .gaugeStyle(.accessoryLinear)
                .tint(color)
                .frame(width: 80)
            } else {
                Text("–")
                    .font(.title.bold())
                    .foregroundStyle(.secondary)
            }

            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Session info card

struct SessionInfoCard: View {
    let session: BatterySession

    var body: some View {
        TimelineView(.periodic(from: session.startDate, by: 1)) { ctx in
            HStack {
                Label(session.type.displayName, systemImage: session.type == .passive ? "eye" : "bolt")
                Spacer()
                Text(formattedElapsed(from: ctx.date))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
        .padding()
        .background(RoundedRectangle(cornerRadius: 10).fill(.quaternary))
    }

    private func formattedElapsed(from now: Date) -> String {
        let elapsed = max(0, now.timeIntervalSince(session.startDate))
        let h = Int(elapsed) / 3600
        let m = (Int(elapsed) % 3600) / 60
        let s = Int(elapsed) % 60
        return h > 0 ? "\(h)h \(m)m" : "\(m)m \(s)s"
    }
}
