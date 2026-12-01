import SwiftUI

struct HelpView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {

                helpSection("What Pod Battery Does", icon: "airpodspro") {
                    helpText("Tracks battery drain speed, charge time, and health across multiple AirPods pairs. All data stays on your Mac.")
                }

                Divider()

                helpSection("Session Types", icon: "clock.arrow.2.circlepath") {
                    helpRow(icon: "eye", color: .blue, title: "Passive monitoring",
                            description: "Runs automatically whenever your AirPods are connected. Snapshots battery every 30 seconds so you can see drain trends over a day of normal use.")
                    helpRow(icon: "bolt", color: .orange, title: "Drain test",
                            description: "Plays a continuous tone through your AirPods and records battery until a pod hits 0%. Gives you repeatable, comparable runtime numbers.")
                    helpRow(icon: "battery.100.bolt", color: .green, title: "Charge cycle",
                            description: "Records how long a pod takes to charge. Captured automatically — no setup needed.")
                }

                Divider()

                helpSection("Running a Drain Test", icon: "bolt.circle") {
                    (
                        Text("1. Connect your AirPods and select them in the sidebar.\n2. Go to the ") +
                        Text("Live").bold() +
                        Text(" tab.\n3. Tap ") +
                        Text("Start Drain Test").bold() +
                        Text(", set volume, tap ") +
                        Text("Begin Test").bold() +
                        Text(".\n4. The app plays a tone to keep the audio session active. Leave it running.\n5. Stops automatically when either pod reaches 0%, or tap ") +
                        Text("Stop").bold() +
                        Text(" to end early.")
                    )
                    .font(.body)
                    .fixedSize(horizontal: false, vertical: true)
                    helpText("Run at least two or three drain tests to get stable averages in Stats.")
                }

                Divider()

                helpSection("Measuring Charge Time", icon: "battery.100.bolt") {
                    helpRow(icon: "airpod.left", color: .green, title: "One pod at a time (recommended)",
                            description: "Put one pod in the case while keeping the other in your ear. The app detects the rising battery and records the full charge curve in real time. After ~90 seconds of no further rise, the session closes automatically.")
                    helpRow(icon: "case.fill", color: .secondary, title: "Both pods in case (inferred)",
                            description: "If both pods go in the case, the device disconnects. When you reconnect with meaningfully higher battery (>5% gain, 2 min–4 hr elapsed), the app infers a charge cycle from the before/after readings. Less precise than the one-pod method.")
                }

                Divider()

                helpSection("Reading Your Stats", icon: "chart.bar") {
                    helpRow(icon: "timer", color: .blue, title: "Runtime",
                            description: "Average, best, and worst drain-test durations per pod. Reflects real-world playback at the volume you tested.")
                    helpRow(icon: "speedometer", color: .orange, title: "Drain rate",
                            description: "Battery percentage lost per hour. Useful for comparing across different firmware versions.")
                    helpRow(icon: "exclamationmark.triangle", color: .red, title: "Fast charge warning",
                            description: "If a full charge cycle (≤20% → ≥85%) completes in under 30 minutes, the pod's battery is likely degraded — lower-capacity cells accept charge faster.")
                }

                Divider()

                helpSection("Exporting Data", icon: "square.and.arrow.up") {
                    helpRow(icon: "doc.text", color: .blue, title: "JSON — personal backup",
                            description: "Complete export: all sessions, every snapshot, timestamps, and device info. Good for archiving or custom analysis.")
                    helpRow(icon: "tablecells", color: .blue, title: "CSV — personal backup",
                            description: "One row per snapshot. Drop it into Numbers or Excel to chart battery curves.")
                    helpRow(icon: "person.3", color: .green, title: "Share Stats — anonymized",
                            description: "Aggregated stats only: model, firmware, runtime averages, charge times. No label, no Bluetooth address, no timestamps. Designed for community comparison.")
                }

                Divider()

                helpSection("Legal", icon: "info.circle") {
                    helpText("Pod Battery is an independent, unofficial project — not affiliated with, endorsed by, or sponsored by Apple Inc. AirPods is a trademark of Apple Inc., referenced here only to describe hardware compatibility. Battery and drain figures are estimates read from macOS system APIs and may not exactly match numbers reported elsewhere.")
                }
            }
            .padding(28)
        }
        .safeAreaInset(edge: .bottom) {
            Divider()
            HStack {
                Spacer()
                Button("Report a Bug…") { BugReport.open() }
                    .buttonStyle(.link)
                    .padding()
            }
        }
        .frame(minWidth: 520, idealWidth: 560, minHeight: 400)
    }

    // MARK: - Helpers

    @ViewBuilder
    private func helpSection<Content: View>(
        _ title: String,
        icon: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: icon)
                .font(.title3.bold())
            content()
        }
    }

    private func helpText(_ text: String) -> some View {
        Text(text)
            .font(.body)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func helpRow(icon: String, color: Color, title: String, description: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.body)
                .foregroundStyle(color)
                .frame(width: 20)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.body.bold())
                Text(description).font(.body).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
