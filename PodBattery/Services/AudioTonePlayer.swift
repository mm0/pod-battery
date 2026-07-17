import Foundation
import AVFoundation
import AudioToolbox
import os.log

private let logger = Logger(subsystem: "com.mapple.podbattery", category: "AudioTonePlayer")

enum ToneError: Error {
    case noAudioUnit
    case bindFailed(OSStatus)
}

/// Plays a sine wave tone through a specific CoreAudio output device to keep
/// a Bluetooth audio session alive during a drain test.
///
/// Pass a target `AudioDeviceID` to `start(routingTo:)` to pin this engine's
/// output directly to that device via `kAudioOutputUnitProperty_CurrentDevice`,
/// independent of whatever the system default output is. This lets multiple
/// `AudioTonePlayer` instances each play into a different AirPods pair at the
/// same time without one instance's routing affecting another's.
final class AudioTonePlayer {

    private var engine: AVAudioEngine?
    private var sourceNode: AVAudioSourceNode?
    private(set) var isPlaying = false
    private var targetDeviceID: AudioDeviceID?
    private var configChangeObserver: NSObjectProtocol?

    var volume: Float = 0.5
    var frequency: Double = 440

    // MARK: - Public

    func start(routingTo deviceID: AudioDeviceID? = nil) {
        guard !isPlaying else { return }
        targetDeviceID = deviceID

        let eng = AVAudioEngine()
        engine = eng

        let sampleRate: Double = 44100
        let twoPiF = 2.0 * Double.pi * frequency
        var phase: Double = 0

        // AVAudioSourceNode fills the AudioBufferList directly — each buffer corresponds
        // to one channel in non-interleaved format, so both L and R get the sine wave.
        let node = AVAudioSourceNode { [weak self] _, _, frameCount, audioBufferList -> OSStatus in
            guard let self else { return noErr }
            let vol = self.volume
            let ablPointer = UnsafeMutableAudioBufferListPointer(audioBufferList)
            let frameCountInt = Int(frameCount)

            // Generate samples into the first buffer then copy to remaining channels
            var samples = [Float](repeating: 0, count: frameCountInt)
            for i in 0..<frameCountInt {
                samples[i] = Float(sin(twoPiF * phase / sampleRate)) * vol
                phase += 1
                if phase >= sampleRate { phase -= sampleRate }
            }

            for buf in ablPointer {
                guard buf.mNumberChannels > 0,
                      let ptr = buf.mData?.assumingMemoryBound(to: Float.self) else { continue }
                for i in 0..<frameCountInt {
                    ptr[i] = samples[i]
                }
            }
            return noErr
        }

        sourceNode = node
        eng.attach(node)

        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!
        eng.connect(node, to: eng.mainMixerNode, format: format)
        eng.mainMixerNode.outputVolume = 1.0  // volume applied in render block

        // The output node's underlying AudioUnit is only reliably available once the
        // engine has been prepared — accessing it beforehand can return nil.
        eng.prepare()

        if let deviceID {
            do {
                try bindOutput(of: eng, to: deviceID)
                logger.info("Bound engine output to device id=\(deviceID)")
            } catch {
                logger.error("Failed to bind output to device id=\(deviceID): \(String(describing: error)) — falling back to system default output")
            }
            setHardwareVolume(of: deviceID, to: volume)
        }

        do {
            try eng.start()
            logger.info("AVAudioEngine started — hardware output: \(eng.outputNode.outputFormat(forBus: 0))")
        } catch {
            logger.error("AVAudioEngine start failed: \(error)")
            teardown()
            return
        }

        isPlaying = true
        logger.info("Tone playing — volume=\(self.volume) freq=\(self.frequency)Hz")

        observeConfigurationChanges(of: eng)
    }

    func stop() {
        guard isPlaying else { return }
        teardown()
        isPlaying = false
    }

    // MARK: - Hardware configuration changes

    /// The system posts this notification to every running `AVAudioEngine` whenever the
    /// audio hardware configuration changes — including when an unrelated device (e.g.
    /// another AirPods pair) connects or disconnects, not just our own target device. When
    /// that happens, an engine can silently stop routing audio correctly until it's
    /// re-prepared, rebound to its target device, and restarted.
    private func observeConfigurationChanges(of engine: AVAudioEngine) {
        configChangeObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine,
            queue: nil
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleConfigurationChange()
            }
        }
    }

    private func handleConfigurationChange() {
        guard isPlaying, let eng = engine else { return }
        logger.info("Audio hardware configuration changed — re-binding and restarting engine")
        eng.stop()
        eng.prepare()
        if let deviceID = targetDeviceID {
            do {
                try bindOutput(of: eng, to: deviceID)
            } catch {
                logger.error("Re-bind after configuration change failed: \(String(describing: error))")
            }
            setHardwareVolume(of: deviceID, to: volume)
        }
        do {
            try eng.start()
        } catch {
            logger.error("Restart after configuration change failed: \(error)")
        }
    }

    // MARK: - Hardware output volume

    /// Sets the target device's own CoreAudio output volume, independent of whatever
    /// level it was last left at. The `volume` slider in the drain-test setup UI only
    /// scales our synthesized samples in the render callback — it never touches this
    /// per-device hardware level, so without this a pair left at a low physical volume
    /// stays silent even though our engine reports it's playing successfully. Since this
    /// targets a specific `AudioDeviceID`, it only affects that one pair, not any other
    /// concurrently-running test.
    private func setHardwareVolume(of deviceID: AudioDeviceID, to volume: Float) {
        var masterAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyVolumeScalar,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectHasProperty(deviceID, &masterAddr) {
            var isSettable: DarwinBoolean = false
            AudioObjectIsPropertySettable(deviceID, &masterAddr, &isSettable)
            if isSettable.boolValue {
                var vol = volume
                let status = AudioObjectSetPropertyData(deviceID, &masterAddr, 0, nil, UInt32(MemoryLayout<Float32>.size), &vol)
                if status == noErr {
                    logger.info("Set master hardware volume on device id=\(deviceID) to \(volume)")
                    return
                }
            }
        }

        // Some devices (e.g. stereo Bluetooth output) don't expose a master volume
        // element and require setting each channel individually.
        for channel: UInt32 in [1, 2] {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: channel
            )
            guard AudioObjectHasProperty(deviceID, &addr) else { continue }
            var isSettable: DarwinBoolean = false
            AudioObjectIsPropertySettable(deviceID, &addr, &isSettable)
            guard isSettable.boolValue else { continue }
            var vol = volume
            let status = AudioObjectSetPropertyData(deviceID, &addr, 0, nil, UInt32(MemoryLayout<Float32>.size), &vol)
            if status != noErr {
                logger.error("Failed to set channel \(channel) hardware volume on device id=\(deviceID): status=\(status)")
            }
        }
    }

    // MARK: - Device binding

    private func bindOutput(of engine: AVAudioEngine, to deviceID: AudioDeviceID) throws {
        guard let audioUnit = engine.outputNode.audioUnit else { throw ToneError.noAudioUnit }
        var devID = deviceID
        let status = AudioUnitSetProperty(
            audioUnit,
            kAudioOutputUnitProperty_CurrentDevice,
            kAudioUnitScope_Global,
            0,
            &devID,
            UInt32(MemoryLayout<AudioDeviceID>.size)
        )
        guard status == noErr else { throw ToneError.bindFailed(status) }
    }

    // MARK: - Cleanup

    private func teardown() {
        if let observer = configChangeObserver {
            NotificationCenter.default.removeObserver(observer)
            configChangeObserver = nil
        }
        engine?.stop()
        if let eng = engine, let node = sourceNode, eng.attachedNodes.contains(node) {
            eng.detach(node)
        }
        engine = nil
        sourceNode = nil
        targetDeviceID = nil
    }
}
