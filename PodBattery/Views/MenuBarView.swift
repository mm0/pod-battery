import SwiftUI
import SwiftData

struct MenuBarView: View {
    @EnvironmentObject var monitor: AirPodMonitor
    @Query(sort: \AirPodDevice.firstSeen) private var devices: [AirPodDevice]
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let connected = monitor.connectedDevices

        if connected.isEmpty {
            Text("No AirPods connected")
        } else {
            ForEach(connected, id: \.bluetoothAddress) { discovered in
                let label = devices.first { $0.bluetoothAddress == discovered.bluetoothAddress }?.userLabel
                    ?? discovered.name
                Section(label) {
                    if let l = discovered.batteryLevels.left    { Text("Left    \(l)%") }
                    if let r = discovered.batteryLevels.right   { Text("Right   \(r)%") }
                    if let c = discovered.batteryLevels.casePct { Text("Case    \(c)%") }
                }
            }
        }

        Divider()

        Button("Open Pod Battery…") {
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
        }

        Divider()

        Button("Quit Pod Battery") {
            NSApplication.shared.terminate(nil)
        }
    }
}
