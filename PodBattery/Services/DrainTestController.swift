import Foundation
import Combine
import CoreAudio

@MainActor
final class DrainTestController: ObservableObject {

    @Published private(set) var isRunning = false
    @Published private(set) var elapsedSeconds: TimeInterval = 0
    @Published private(set) var snapshots: [DrainSnapshot] = []
    @Published var routingWarning: String?

    struct DrainSnapshot: Identifiable {
        let id = UUID()
        let timestamp: Date
        let left: Int?
        let right: Int?
        let casePct: Int?
    }

    private let tonePlayer = AudioTonePlayer()
    weak var monitor: AirPodMonitor?
    /// Set to the BT address of the device under test before calling start().
    var deviceAddress: String?
    var toneVolume: Float = 0.5
    private var pollTimer: Timer?
    private var elapsedTimer: Timer?
    private var startDate: Date?
    private var onComplete: ((Date) -> Void)?
    private var consecutiveDisconnects = 0
    private static let disconnectThreshold = 2  // require 2 consecutive misses (~20s) to rule out a transient monitor glitch

    init() {}

    func start(onComplete: @escaping (Date) -> Void) {
        guard !isRunning else { return }
        isRunning = true
        snapshots = []
        elapsedSeconds = 0
        startDate = Date()
        consecutiveDisconnects = 0
        self.onComplete = onComplete

        tonePlayer.volume = toneVolume
        routingWarning = nil

        var targetDeviceID: AudioDeviceID?
        if let addr = deviceAddress {
            let name = monitor?.connectedDevices.first(where: { $0.bluetoothAddress == addr })?.name
            targetDeviceID = AudioDeviceResolver.deviceID(forBluetoothAddress: addr, fallbackName: name)
            if targetDeviceID == nil {
                routingWarning = "Couldn't identify this pair's audio output — playing through the system default output instead."
            }
        }
        tonePlayer.start(routingTo: targetDeviceID)

        recordSnapshot()

        pollTimer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.poll() }
        }

        elapsedTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let start = self.startDate else { return }
                self.elapsedSeconds = Date().timeIntervalSince(start)
            }
        }
    }

    func stop() {
        guard isRunning else { return }
        finish(endDate: Date())
    }

    // MARK: - Private

    private func poll() {
        recordSnapshot()

        guard let latest = snapshots.last else { return }
        let podsDead = (latest.left == 0) || (latest.right == 0)
        let disconnected: Bool
        if let addr = deviceAddress {
            disconnected = monitor?.isConnected(addr) == false
        } else {
            disconnected = monitor?.connectedDevices.isEmpty == true
        }

        consecutiveDisconnects = disconnected ? consecutiveDisconnects + 1 : 0

        if podsDead || consecutiveDisconnects >= Self.disconnectThreshold {
            finish(endDate: Date())
        }
    }

    private func recordSnapshot() {
        let levels: BatteryLevels?
        if let addr = deviceAddress {
            levels = monitor?.batteryLevels(for: addr)
        } else {
            levels = monitor?.connectedDevices.first?.batteryLevels
        }
        let snap = DrainSnapshot(
            timestamp: Date(),
            left: levels?.left,
            right: levels?.right,
            casePct: levels?.casePct
        )
        snapshots.append(snap)
    }

    private func finish(endDate: Date) {
        isRunning = false
        pollTimer?.invalidate()
        pollTimer = nil
        elapsedTimer?.invalidate()
        elapsedTimer = nil
        tonePlayer.stop()
        onComplete?(endDate)
    }
}
