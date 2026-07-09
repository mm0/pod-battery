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

    var volume: Float = 0.5
    var frequency: Double = 440

    // MARK: - Public

    func start(routingTo deviceID: AudioDeviceID? = nil) {
        guard !isPlaying else { return }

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
    }

    func stop() {
        guard isPlaying else { return }
        teardown()
        isPlaying = false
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
        engine?.stop()
        if let eng = engine, let node = sourceNode, eng.attachedNodes.contains(node) {
            eng.detach(node)
        }
        engine = nil
        sourceNode = nil
    }
}
