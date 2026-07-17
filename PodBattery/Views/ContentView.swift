import SwiftUI
import SwiftData

struct ContentView: View {

    @EnvironmentObject var monitor: AirPodMonitor
    @EnvironmentObject var deviceListVM: DeviceListViewModel
    @EnvironmentObject var sessionVM: SessionViewModel
    @Environment(\.modelContext) private var modelContext

    @Query(sort: \AirPodDevice.firstSeen) private var devices: [AirPodDevice]

    @State private var selectedDevices: Set<AirPodDevice> = []
    @State private var showLabelSheet = false
    @State private var newLabelText = ""

    var body: some View {
        NavigationSplitView {
            DeviceListView(selectedDevices: $selectedDevices)
                .navigationSplitViewColumnWidth(min: 220, ideal: 240)
        } detail: {
            switch selectedDevices.count {
            case 0:
                ContentUnavailableView(
                    "Select a Pair",
                    systemImage: "airpodspro",
                    description: Text("Choose an AirPods pair from the sidebar, or connect your AirPods to detect them automatically.")
                )
            case 1:
                DeviceDetailView(device: selectedDevices.first!)
            default:
                MultiDeviceDetailView(devices: Array(selectedDevices))
            }
        }
        .onAppear {
            migrateAddressFormatIfNeeded()
            monitor.startMonitoring()
            cleanupOrphanedSessions()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
            sessionVM.endAllPassiveSessions()
        }
        .onChange(of: monitor.connectedDevices) { oldDevices, newDevices in
            let oldAddresses = Set(oldDevices.map(\.bluetoothAddress))
            let newAddresses = Set(newDevices.map(\.bluetoothAddress))

            // Handle newly connected devices
            for discovered in newDevices where !oldAddresses.contains(discovered.bluetoothAddress) {
                if let device = deviceListVM.handleConnectedDevice(discovered, context: modelContext) {
                    if selectedDevices.isEmpty { selectedDevices = [device] }
                    sessionVM.registerIfNeeded(device: device, context: modelContext)
                    sessionVM.inferChargeSessionIfNeeded(for: device.bluetoothAddress, currentLevels: discovered.batteryLevels)
                    sessionVM.startPassiveSession(for: device.bluetoothAddress)
                } else {
                    // Unknown device — prompt for label
                    showLabelSheet = deviceListVM.pendingLabelAddress != nil
                    newLabelText = deviceListVM.pendingLabelName
                }
            }

            // Handle charging updates for still-connected devices
            for device in newDevices where oldAddresses.contains(device.bluetoothAddress) {
                sessionVM.handleChargingUpdate(for: device.bluetoothAddress)
            }

            // Handle disconnected devices — end their passive session
            for address in oldAddresses.subtracting(newAddresses) {
                sessionVM.endPassiveSession(for: address)
                sessionVM.cancelConnectedChargeSession(for: address)
            }
        }
        .sheet(isPresented: $showLabelSheet) {
            LabelNewDeviceSheet(
                suggestedName: newLabelText,
                onSave: { label in
                    guard let address = deviceListVM.pendingLabelAddress else { return }
                    let discovered = monitor.connectedDevices.first(where: { $0.bluetoothAddress == address })
                    let device = deviceListVM.createDevice(
                        bluetoothAddress: address,
                        label: label,
                        context: modelContext,
                        generation: discovered?.generation,
                        firmwareVersion: discovered?.firmwareVersion,
                        productID: discovered?.productID
                    )
                    selectedDevices = [device]
                    sessionVM.registerIfNeeded(device: device, context: modelContext)
                    sessionVM.startPassiveSession(for: device.bluetoothAddress)
                    showLabelSheet = false
                },
                onCancel: {
                    showLabelSheet = false
                    deviceListVM.pendingLabelAddress = nil
                }
            )
        }
    }
}

// MARK: - ContentView helpers

extension ContentView {
    /// Older versions stored `bluetoothAddress` exactly as `system_profiler` reported it,
    /// which isn't guaranteed to always use the same case/separator. Freshly-detected
    /// addresses are now normalized to `AA:BB:CC:DD:EE:FF` before lookup, so any device
    /// saved under the old raw format needs a one-time update or it'll never match again —
    /// which is exactly what caused an already-known pair to keep triggering "New AirPods
    /// Detected" on reconnect.
    private func migrateAddressFormatIfNeeded() {
        let descriptor = FetchDescriptor<AirPodDevice>()
        guard let all = try? modelContext.fetch(descriptor) else { return }
        var dirty = false
        for device in all {
            let normalized = normalizeBluetoothAddress(device.bluetoothAddress)
            if normalized != device.bluetoothAddress {
                device.bluetoothAddress = normalized
                dirty = true
            }
        }
        if dirty { try? modelContext.save() }
    }

    private func cleanupOrphanedSessions() {
        let descriptor = FetchDescriptor<BatterySession>()
        guard let all = try? modelContext.fetch(descriptor) else { return }
        var dirty = false
        for session in all where session.endDate == nil {
            if session.type == .passive {
                session.endDate = Date()
                dirty = true
            } else {
                modelContext.delete(session)
                dirty = true
            }
        }
        if dirty { try? modelContext.save() }
    }
}

// MARK: - Label new device sheet

struct LabelNewDeviceSheet: View {
    let suggestedName: String
    let onSave: (String) -> Void
    let onCancel: () -> Void

    @State private var label: String = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "airpodspro")
                .font(.system(size: 48))
                .foregroundStyle(.blue)

            Text("New AirPods Detected")
                .font(.title2.bold())

            Text("Give this pair a name so you can track it across sessions.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)

            TextField("Label (e.g. Old Pair, Work AirPods)", text: $label)
                .textFieldStyle(.roundedBorder)
                .frame(width: 300)
                .focused($isFocused)
                .onSubmit { onSave(label.isEmpty ? suggestedName : label) }

            HStack(spacing: 12) {
                Button("Cancel", action: onCancel)
                    .buttonStyle(.plain)

                Button("Save") {
                    onSave(label.isEmpty ? suggestedName : label)
                }
                .buttonStyle(.borderedProminent)
                .disabled(label.isEmpty && suggestedName.isEmpty)
            }
        }
        .padding(32)
        .frame(width: 400)
        .onAppear {
            label = suggestedName
            isFocused = true
        }
    }
}
