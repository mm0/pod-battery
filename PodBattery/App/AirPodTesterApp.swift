import SwiftUI
import SwiftData

@main
struct AirPodTesterApp: App {

    @StateObject private var monitor = AirPodMonitor()
    @StateObject private var deviceListVM: DeviceListViewModel
    @StateObject private var sessionVM: SessionViewModel

    init() {
        let mon = AirPodMonitor()
        _monitor = StateObject(wrappedValue: mon)
        _deviceListVM = StateObject(wrappedValue: DeviceListViewModel(monitor: mon))
        _sessionVM = StateObject(wrappedValue: SessionViewModel(monitor: mon))
    }

    var sharedModelContainer: ModelContainer = {
        let schema = Schema([AirPodDevice.self, BatterySession.self, BatterySnapshot.self, FirmwareHistoryEntry.self])

        // Without an explicit URL, SwiftData falls back to a generic, unnamespaced
        // `default.store` directly under Application Support — shared by any other
        // non-sandboxed app that also doesn't specify a path. Pin it to a dedicated
        // location so it can't collide with (or be confused for) anything else.
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let storeDirectory = appSupport.appendingPathComponent("Pod Battery", isDirectory: true)
        try? FileManager.default.createDirectory(at: storeDirectory, withIntermediateDirectories: true)
        let storeURL = storeDirectory.appendingPathComponent("PodBattery.store")

        let config = ModelConfiguration(schema: schema, url: storeURL)
        do {
            return try ModelContainer(for: schema, configurations: [config])
        } catch {
            fatalError("Could not create ModelContainer: \(error)")
        }
    }()

    var body: some Scene {
        WindowGroup(id: "main") {
            ContentView()
                .environmentObject(monitor)
                .environmentObject(deviceListVM)
                .environmentObject(sessionVM)
        }
        .modelContainer(sharedModelContainer)
        .commands {
            // This is a single-window utility app — no reason to let SwiftUI's
            // default "New Window" (⌘N) command spawn a second one.
            CommandGroup(replacing: .newItem) {}
            AppCommands(monitor: monitor)
        }

        MenuBarExtra {
            MenuBarView()
                .environmentObject(monitor)
        } label: {
            Image(systemName: menuBarIcon)
        }
        .menuBarExtraStyle(.menu)
        .modelContainer(sharedModelContainer)

        Window("Pod Battery Help", id: "help") {
            HelpView()
        }
        .windowResizability(.contentSize)
    }

    private var menuBarIcon: String {
        guard let gen = monitor.connectedDevices.first?.generation else { return "earbuds" }
        if gen.contains("Max") { return "airpodsmax" }
        if gen.contains("Pro") { return "airpodspro" }
        if gen.contains("4")   { return "airpods.gen4" }
        if gen.contains("3")   { return "airpods.gen3" }
        return "airpods"
    }
}

// MARK: - Commands

struct AppCommands: Commands {
    @Environment(\.openWindow) private var openWindow
    let monitor: AirPodMonitor

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            Button("Refresh Battery") {
                Task { @MainActor in monitor.refreshNow() }
            }
            .keyboardShortcut("r", modifiers: .command)
        }
        CommandGroup(replacing: .help) {
            Button("Pod Battery Help") {
                openWindow(id: "help")
            }
            .keyboardShortcut("?", modifiers: .command)
            Button("Report a Bug…") {
                BugReport.open()
            }
        }
    }
}
