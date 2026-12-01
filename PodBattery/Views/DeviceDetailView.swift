import SwiftUI

struct DeviceDetailView: View {

    @EnvironmentObject var monitor: AirPodMonitor
    @EnvironmentObject var sessionVM: SessionViewModel
    let device: AirPodDevice

    @State private var selectedTab = 0
    @StateObject private var drainController = DrainTestController()
    @State private var exportError: String?
    @State private var showFirmwareHistory = false

    var isConnected: Bool {
        monitor.isConnected(device.bluetoothAddress)
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(alignment: .top) {
                Image(systemName: modelIcon)
                    .font(.title)
                    .foregroundStyle(isConnected ? .blue : .secondary)

                VStack(alignment: .leading, spacing: 2) {
                    Text(device.userLabel)
                        .font(.title2.bold())
                    if let gen = device.generation {
                        Text(gen)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else if let pid = device.productID {
                        Text("Unknown model (\(pid))")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    if let fw = device.firmwareVersion {
                        HStack(spacing: 6) {
                            Text("Firmware \(fw)")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                            if device.firmwareHistory.count > 1 {
                                // History lives in a popover so a long list can never grow the header.
                                Button("History") { showFirmwareHistory = true }
                                    .buttonStyle(.link)
                                    .font(.caption)
                                    .popover(isPresented: $showFirmwareHistory, arrowEdge: .bottom) {
                                        FirmwareHistoryList(entries: device.firmwareHistory)
                                    }
                            }
                        }
                    }
                    Text(isConnected ? "Connected" : "Not connected")
                        .font(.caption)
                        .foregroundStyle(isConnected ? .green : .secondary)
                }
                Spacer()
            }
            .padding()
            .background(.regularMaterial)

            Divider()

            Picker("Tab", selection: $selectedTab) {
                Text("Live").tag(0)
                Text("History").tag(1)
                Text("Stats").tag(2)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.vertical, 8)

            Divider()

            Group {
                switch selectedTab {
                case 0:
                    LiveView(device: device, drainController: drainController)
                case 1:
                    HistoryView(device: device)
                case 2:
                    StatsView(device: device)
                default:
                    EmptyView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationTitle(device.userLabel)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                let hasData = device.sessions.contains { $0.endDate != nil }
                Menu {
                    Section("Personal Backup") {
                        Button("Export as JSON…", action: exportJSON)
                        Button("Export as CSV…",  action: exportCSV)
                    }
                    Section("Community") {
                        Button("Share Stats (Anonymized)…", action: exportCommunity)
                    }
                } label: {
                    Label("Export", systemImage: "square.and.arrow.up")
                }
                .disabled(!hasData)
            }
        }
        .onAppear {
            drainController.monitor = monitor
            drainController.deviceAddress = device.bluetoothAddress
        }
        .alert("Export Failed", isPresented: Binding(
            get: { exportError != nil },
            set: { if !$0 { exportError = nil } }
        )) {
            Button("OK") { exportError = nil }
        } message: {
            Text(exportError ?? "")
        }
    }

    private func exportJSON() {
        do {
            let data = try ExportService.jsonData(for: device)
            ExportService.save(data: data, suggestedName: suggestedFilename(ext: "json"), type: .json)
        } catch {
            exportError = error.localizedDescription
        }
    }

    private func exportCSV() {
        let data = ExportService.csvData(for: device)
        ExportService.save(data: data, suggestedName: suggestedFilename(ext: "csv"), type: .commaSeparatedText)
    }

    private func exportCommunity() {
        do {
            let data = try ExportService.communityExportData(for: device)
            let gen = (device.generation ?? "airpods")
                .lowercased()
                .components(separatedBy: .alphanumerics.inverted)
                .filter { !$0.isEmpty }
                .joined(separator: "-")
            let date = DateFormatter.localizedString(from: Date(), dateStyle: .short, timeStyle: .none)
                .replacingOccurrences(of: "/", with: "-")
            ExportService.save(data: data, suggestedName: "airpods-community-\(gen)-\(date).json", type: .json)
        } catch {
            exportError = error.localizedDescription
        }
    }

    private func suggestedFilename(ext: String) -> String {
        let slug = device.userLabel
            .lowercased()
            .components(separatedBy: .alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: "-")
        let date = DateFormatter.localizedString(from: Date(), dateStyle: .short, timeStyle: .none)
            .replacingOccurrences(of: "/", with: "-")
        return "airpods-\(slug)-\(date).\(ext)"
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

/// Scrollable, bounded list of recorded firmware versions, newest first.
struct FirmwareHistoryList: View {
    let entries: [FirmwareHistoryEntry]

    private var sorted: [FirmwareHistoryEntry] {
        entries.sorted { $0.recordedAt > $1.recordedAt }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Firmware History").font(.headline)
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(sorted) { entry in
                        HStack {
                            Text(entry.version).monospaced()
                            Spacer()
                            Text(entry.recordedAt.formatted(date: .abbreviated, time: .omitted))
                                .foregroundStyle(.secondary)
                        }
                        .font(.caption)
                    }
                }
            }
            .frame(maxHeight: 240)
        }
        .padding()
        .frame(width: 260)
    }
}
