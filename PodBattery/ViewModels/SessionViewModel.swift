import Foundation
import SwiftData
import Combine

@MainActor
final class SessionViewModel: ObservableObject {

    /// Per-device session bookkeeping, keyed by Bluetooth address, so multiple
    /// devices (e.g. concurrent drain tests) can each have their own passive
    /// session, drain-test session, and connected-charge session at once.
    private final class DeviceSessionState {
        var device: AirPodDevice
        var activeSession: BatterySession?
        var snapshotTimer: Timer?
        var isPassiveSessionRunning = false
        var connectedChargeSession: BatterySession?
        var connectedChargeSessionStart: Date?
        var consecutiveNonRising = 0

        init(device: AirPodDevice) {
            self.device = device
        }
    }

    /// Bumped whenever any per-device state changes, so SwiftUI views observing
    /// this object re-render even though the underlying storage is a plain dictionary.
    @Published private var revision = 0

    private let monitor: AirPodMonitor
    private var states: [String: DeviceSessionState] = [:]
    private var context: ModelContext?

    private static let nonRisingThreshold = 3       // ~90s of no rise before closing
    private static let maxChargeDuration: TimeInterval = 6 * 3600  // safety cap

    init(monitor: AirPodMonitor) {
        self.monitor = monitor
    }

    func registerIfNeeded(device: AirPodDevice, context: ModelContext) {
        self.context = context
        if let existing = states[device.bluetoothAddress] {
            existing.device = device
        } else {
            states[device.bluetoothAddress] = DeviceSessionState(device: device)
        }
    }

    func activeSession(for address: String) -> BatterySession? {
        states[address]?.activeSession
    }

    func isPassiveSessionRunning(for address: String) -> Bool {
        states[address]?.isPassiveSessionRunning ?? false
    }

    /// Stops tracking a device entirely — must be called before its `AirPodDevice` is
    /// deleted from the model context. Without this, a still-scheduled snapshot timer
    /// would keep trying to save against a session/device that no longer exists, which
    /// SwiftData/CoreData surfaces as an uncatchable fault-resolution exception (a hard
    /// crash, not a normal Swift error `try?` can catch).
    func unregister(address: String) {
        guard let state = states[address] else { return }
        state.snapshotTimer?.invalidate()
        state.snapshotTimer = nil
        states.removeValue(forKey: address)
        revision += 1
    }

    // MARK: - Charge inference (call on reconnect, before startPassiveSession)

    /// When a device reconnects with higher battery than at disconnect, we infer a charge
    /// cycle occurred while the AirPods were in the case and record it automatically.
    func inferChargeSessionIfNeeded(for address: String, currentLevels: BatteryLevels) {
        guard let state = states[address], let ctx = context else { return }
        let device = state.device

        // Find the most recently ended passive session for this device
        let lastPassive = device.sessions
            .filter { $0.type == .passive && $0.endDate != nil }
            .sorted { $0.endDate! > $1.endDate! }
            .first

        guard let lastPassive, let disconnectDate = lastPassive.endDate else { return }

        // Get last known battery at disconnect from the final snapshot
        let lastSnap = lastPassive.snapshots.sorted { $0.timestamp < $1.timestamp }.last
        let disconnectLeft  = lastSnap?.leftPct  ?? lastPassive.startLeftPct
        let disconnectRight = lastSnap?.rightPct ?? lastPassive.startRightPct
        let disconnectCase  = lastSnap?.casePct  ?? lastPassive.startCasePct

        // Only proceed if pods meaningfully charged (> 5% gain on either stem)
        let leftGain  = (currentLevels.left  ?? 0) - (disconnectLeft  ?? 0)
        let rightGain = (currentLevels.right ?? 0) - (disconnectRight ?? 0)
        guard leftGain > 5 || rightGain > 5 else { return }

        // Sanity-check duration: skip if < 2 min (too short) or > 4 hours (not a real charge cycle)
        let elapsed = Date().timeIntervalSince(disconnectDate)
        guard elapsed > 120 && elapsed < 4 * 3600 else { return }

        let now = Date()
        let session = BatterySession(type: .chargeTest, startDate: disconnectDate)
        session.startLeftPct  = disconnectLeft
        session.startRightPct = disconnectRight
        session.startCasePct  = disconnectCase
        session.endDate = now
        session.device  = device
        device.sessions.append(session)
        ctx.insert(session)

        // Bookend snapshots: battery at disconnect and at reconnect
        let startSnap = BatterySnapshot(timestamp: disconnectDate,
                                        leftPct: disconnectLeft, rightPct: disconnectRight, casePct: disconnectCase)
        startSnap.session = session
        session.snapshots.append(startSnap)
        ctx.insert(startSnap)

        let endSnap = BatterySnapshot(timestamp: now,
                                      leftPct: currentLevels.left, rightPct: currentLevels.right, casePct: currentLevels.casePct)
        endSnap.session = session
        session.snapshots.append(endSnap)
        ctx.insert(endSnap)

        try? ctx.save()
    }

    // MARK: - Passive session

    func startPassiveSession(for address: String) {
        guard let state = states[address], let ctx = context else { return }
        guard !state.isPassiveSessionRunning else { return }

        let levels = currentLevels(for: address)
        let session = BatterySession(type: .passive)
        session.startLeftPct  = levels?.left
        session.startRightPct = levels?.right
        session.startCasePct  = levels?.casePct
        session.device = state.device
        state.device.sessions.append(session)
        ctx.insert(session)
        try? ctx.save()

        state.activeSession = session
        state.isPassiveSessionRunning = true
        recordSnapshot(for: address)  // immediate first reading
        scheduleSnapshotTimer(for: address, interval: 30)
        revision += 1
    }

    func endPassiveSession(for address: String) {
        guard let state = states[address], state.isPassiveSessionRunning else { return }
        finalizeSession(for: address)
        state.isPassiveSessionRunning = false
        state.snapshotTimer?.invalidate()
        state.snapshotTimer = nil
        revision += 1
    }

    func endAllPassiveSessions() {
        for address in states.keys {
            endPassiveSession(for: address)
        }
    }

    // MARK: - Connected charge session (one pod in case while device stays connected)

    func handleChargingUpdate(for address: String) {
        guard let state = states[address], let ctx = context else { return }

        let chargeState = monitor.chargingState(for: address)
        let levels = monitor.batteryLevels(for: address)
        let podCharging = chargeState?.left == true || chargeState?.right == true

        // Safety cap: close a stuck session that has been open too long
        if let start = state.connectedChargeSessionStart,
           state.connectedChargeSession != nil,
           Date().timeIntervalSince(start) > Self.maxChargeDuration {
            appendChargeSnapshot(for: address, levels: levels)
            finalizeConnectedChargeSession(for: address)
            return
        }

        if podCharging {
            state.consecutiveNonRising = 0
            if state.connectedChargeSession == nil {
                let session = BatterySession(type: .chargeTest)
                session.startLeftPct  = levels?.left
                session.startRightPct = levels?.right
                session.startCasePct  = levels?.casePct
                session.device = state.device
                state.device.sessions.append(session)
                ctx.insert(session)
                state.connectedChargeSession = session
                state.connectedChargeSessionStart = Date()
            }
            appendChargeSnapshot(for: address, levels: levels)
            try? ctx.save()
        } else if state.connectedChargeSession != nil {
            state.consecutiveNonRising += 1
            if state.consecutiveNonRising >= Self.nonRisingThreshold {
                appendChargeSnapshot(for: address, levels: levels)
                finalizeConnectedChargeSession(for: address)
            }
        }
    }

    func cancelConnectedChargeSession(for address: String) {
        guard let state = states[address], let session = state.connectedChargeSession, let ctx = context else { return }
        // Device disconnected mid-charge — save what we have
        if !session.snapshots.isEmpty {
            session.endDate = Date()
            try? ctx.save()
        } else {
            ctx.delete(session)
        }
        state.connectedChargeSession = nil
        state.consecutiveNonRising = 0
    }

    private func appendChargeSnapshot(for address: String, levels: BatteryLevels?) {
        guard let state = states[address], let session = state.connectedChargeSession, let ctx = context else { return }
        let snap = BatterySnapshot(
            leftPct:  levels?.left,
            rightPct: levels?.right,
            casePct:  levels?.casePct
        )
        snap.session = session
        session.snapshots.append(snap)
        ctx.insert(snap)
    }

    private func finalizeConnectedChargeSession(for address: String) {
        guard let state = states[address], let session = state.connectedChargeSession, let ctx = context else { return }
        session.endDate = Date()
        try? ctx.save()
        state.connectedChargeSession = nil
        state.connectedChargeSessionStart = nil
        state.consecutiveNonRising = 0
    }

    // MARK: - Drain test session

    func startDrainTestSession(for address: String) -> BatterySession? {
        guard let state = states[address], let ctx = context else { return nil }
        let levels = currentLevels(for: address)
        let session = BatterySession(type: .drainTest)
        session.startLeftPct  = levels?.left
        session.startRightPct = levels?.right
        session.startCasePct  = levels?.casePct
        session.device = state.device
        state.device.sessions.append(session)
        ctx.insert(session)
        try? ctx.save()

        state.activeSession = session
        scheduleSnapshotTimer(for: address, interval: 10)
        revision += 1
        return session
    }

    func endDrainTestSession(for address: String, endDate: Date) {
        finalizeSession(for: address, endDate: endDate)
        states[address]?.snapshotTimer?.invalidate()
        states[address]?.snapshotTimer = nil
    }

    // MARK: - Snapshots

    func recordSnapshot(for address: String) {
        guard let state = states[address], let session = state.activeSession, let ctx = context else { return }
        let levels = currentLevels(for: address)
        let snap = BatterySnapshot(
            leftPct: levels?.left,
            rightPct: levels?.right,
            casePct: levels?.casePct
        )
        snap.session = session
        session.snapshots.append(snap)
        ctx.insert(snap)
        try? ctx.save()
    }

    // MARK: - Stats helpers

    struct PodStats {
        var avgRuntime: TimeInterval?
        var bestRuntime: TimeInterval?
        var worstRuntime: TimeInterval?
        var avgDrainRatePerHour: Double?
        var bestDrainRatePerHour: Double?   // lowest ever = most efficient session
    }

    func stats(for device: AirPodDevice, pod: BatterySession.Pod) -> PodStats {
        let completed = device.sessions.filter { $0.endDate != nil && $0.type == .drainTest }
        let runtimes = completed.compactMap { $0.duration }
        let rates = completed.compactMap { $0.drainRate(for: pod) }

        return PodStats(
            avgRuntime: runtimes.isEmpty ? nil : runtimes.reduce(0, +) / Double(runtimes.count),
            bestRuntime: runtimes.max(),
            worstRuntime: runtimes.min(),
            avgDrainRatePerHour: rates.isEmpty ? nil : rates.reduce(0, +) / Double(rates.count),
            bestDrainRatePerHour: rates.min()
        )
    }

    // MARK: - Private

    private func currentLevels(for address: String) -> BatteryLevels? {
        monitor.batteryLevels(for: address)
    }

    private func scheduleSnapshotTimer(for address: String, interval: TimeInterval) {
        guard let state = states[address] else { return }
        state.snapshotTimer?.invalidate()
        state.snapshotTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.recordSnapshot(for: address) }
        }
    }

    private func finalizeSession(for address: String, endDate: Date = Date()) {
        guard let state = states[address], let session = state.activeSession, let ctx = context else { return }
        session.endDate = endDate
        try? ctx.save()
        state.activeSession = nil
        revision += 1
    }
}
