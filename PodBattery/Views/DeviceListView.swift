import SwiftUI
import SwiftData

struct DeviceListView: View {

    @EnvironmentObject var monitor: AirPodMonitor
    @EnvironmentObject var sessionVM: SessionViewModel
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \AirPodDevice.firstSeen) private var devices: [AirPodDevice]
    @Binding var selectedDevices: Set<AirPodDevice>

    @State private var deviceToDelete: AirPodDevice?
    @State private var deviceToRename: AirPodDevice?

    var body: some View {
        List(devices, selection: $selectedDevices) { device in
            DeviceRowView(device: device, isConnected: isConnected(device))
                .tag(device)
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    Button(role: .destructive) {
                        deviceToDelete = device
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                }
                .contextMenu {
                    Button { deviceToRename = device } label: {
                        Label("Rename…", systemImage: "pencil")
                    }
                    Divider()
                    Button(role: .destructive) {
                        deviceToDelete = device
                    } label: {
                        Label("Delete Pair", systemImage: "trash")
                    }
                }
        }
        .navigationTitle("AirPods Pairs")
        .confirmationDialog(
            "Delete \"\(deviceToDelete?.userLabel ?? "")\"?",
            isPresented: Binding(get: { deviceToDelete != nil }, set: { if !$0 { deviceToDelete = nil } }),
            titleVisibility: .visible
        ) {
            Button("Delete Pair and All History", role: .destructive) {
                if let d = deviceToDelete { delete(d) }
                deviceToDelete = nil
            }
        } message: {
            Text("This permanently deletes all sessions and battery history for this pair.")
        }
        .sheet(item: $deviceToRename) { device in
            LabelNewDeviceSheet(
                suggestedName: device.userLabel,
                onSave: { newLabel in
                    device.userLabel = newLabel
                    try? modelContext.save()
                    deviceToRename = nil
                },
                onCancel: { deviceToRename = nil }
            )
        }
        .overlay {
            if devices.isEmpty {
                ContentUnavailableView(
                    "No Pairs Yet",
                    systemImage: "airpodspro",
                    description: Text("Connect your AirPods to get started.")
                )
            }
        }
    }

    private func isConnected(_ device: AirPodDevice) -> Bool {
        monitor.isConnected(device.bluetoothAddress)
    }

    private func delete(_ device: AirPodDevice) {
        selectedDevices.remove(device)
        sessionVM.unregister(address: device.bluetoothAddress)
        modelContext.delete(device)
        try? modelContext.save()
    }
}

struct DeviceRowView: View {
    let device: AirPodDevice
    let isConnected: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: modelIcon)
                .font(.title2)
                .foregroundStyle(isConnected ? .blue : .secondary)
                .frame(width: 28)

            VStack(alignment: .leading, spacing: 2) {
                Text(device.userLabel)
                    .font(.headline)

                if let gen = device.generation {
                    Text(gen)
                        .font(.caption)
                        .foregroundStyle(.primary.opacity(0.75))
                }

                if isConnected {
                    Text("Connected")
                        .font(.caption)
                        .foregroundStyle(.green)
                } else if let last = device.lastConnected {
                    Text("Last seen \(last.formatted(.relative(presentation: .named)))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text(device.bluetoothAddress)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if let fw = device.firmwareVersion {
                    Text("FW \(fw)")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }

            Spacer()

            if isConnected {
                Circle()
                    .fill(.green)
                    .frame(width: 10, height: 10)
            }
        }
        .padding(.vertical, 3)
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
