import SwiftUI

/// Shown when more than one AirPods pair is selected in the sidebar. Lays out
/// one compact, independently-running card per device so several drain tests
/// (each with its own `DrainTestController`/`AudioTonePlayer`, routed to that
/// pair's own CoreAudio output) can be watched side by side.
struct MultiDeviceDetailView: View {

    let devices: [AirPodDevice]

    private let columns = [GridItem(.adaptive(minimum: 360), spacing: 16)]

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, alignment: .leading, spacing: 16) {
                ForEach(devices, id: \.id) { device in
                    MultiDeviceCard(device: device)
                }
            }
            .padding()
        }
        .navigationTitle("\(devices.count) Pairs Selected")
    }
}

private struct MultiDeviceCard: View {

    @EnvironmentObject var monitor: AirPodMonitor
    let device: AirPodDevice

    @StateObject private var drainController = DrainTestController()

    var isConnected: Bool {
        monitor.isConnected(device.bluetoothAddress)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Image(systemName: modelIcon)
                    .font(.title3)
                    .foregroundStyle(isConnected ? .blue : .secondary)
                VStack(alignment: .leading, spacing: 1) {
                    Text(device.userLabel)
                        .font(.headline)
                    Text(isConnected ? "Connected" : "Not connected")
                        .font(.caption2)
                        .foregroundStyle(isConnected ? .green : .secondary)
                }
                Spacer()
            }
            .padding()
            .background(.regularMaterial)

            Divider()

            if let warning = drainController.routingWarning {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.yellow)
                    Text(warning)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .padding(8)
            }

            LiveView(device: device, drainController: drainController)
                .frame(height: 420)
        }
        .background(RoundedRectangle(cornerRadius: 14).fill(.background))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(.separator))
        .onAppear {
            drainController.monitor = monitor
            drainController.deviceAddress = device.bluetoothAddress
        }
    }

    private var modelIcon: String {
        guard let gen = device.generation else { return "airpodspro" }
        if gen.contains("Max") { return "airpodsmax" }
        if gen.contains("Pro") { return "airpodspro" }
        if gen.contains("4")   { return "airpods.gen4" }
        if gen.contains("3")   { return "airpods.gen3" }
        return "airpods"
    }
}
