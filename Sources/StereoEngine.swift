import CoreAudio
import Foundation

/// Values shared with the real-time audio thread. Plain stores of word-sized
/// values; a torn read is impossible and a stale one is harmless.
final class RealtimeParams {
    var gain: Float = 1.0
    var swapped = false
    var leftDisplayChannels = 2
    var sampleRate: Double = 48_000
    /// Test tone: frames played so far / total frames (0 = off).
    var toneFrame = 0
    var toneTotal = 0
}

/// Captures everything the Mac is playing (a Core Audio process tap), and plays it
/// through a private aggregate device built from two output devices:
/// the left channel to every speaker of the first, the right channel to the second.
final class StereoEngine {
    let params = RealtimeParams()

    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?

    private(set) var isRunning = false

    func start(left: AudioOutputDevice, right: AudioOutputDevice) throws {
        stop()
        guard left.uid != right.uid else {
            throw NSError(domain: "Simpfony", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Choose two different speakers for left and right."])
        }
        do {
            try startThrowing(left: left, right: right)
        } catch {
            stop()
            throw error
        }
    }

    private func startThrowing(left: AudioOutputDevice, right: AudioOutputDevice) throws {
        // 1. Tap all system audio except our own process, and mute the original
        //    output while we're tapping (it comes back the moment we stop or quit).
        var ownProcess = AudioObjectID(kAudioObjectUnknown)
        var pid = getpid()
        var address = CA.address(kAudioHardwarePropertyTranslatePIDToProcessObject)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        try check(AudioObjectGetPropertyData(
            CA.system, &address, UInt32(MemoryLayout<pid_t>.size), &pid, &size, &ownProcess),
            "Finding own audio process")

        let tap = CATapDescription(stereoGlobalTapButExcludeProcesses: [NSNumber(value: ownProcess)])
        tap.uuid = UUID()
        tap.name = "Simpfony"
        tap.muteBehavior = .mutedWhenTapped
        try check(AudioHardwareCreateProcessTap(tap, &tapID), "Creating system audio tap")

        // 2. A private aggregate device: left display (clock source) + right display + tap.
        let description: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Simpfony Stereo",
            kAudioAggregateDeviceUIDKey: "simpfony.aggregate.\(UUID().uuidString)",
            kAudioAggregateDeviceMainSubDeviceKey: left.uid,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [
                [kAudioSubDeviceUIDKey: left.uid],
                [kAudioSubDeviceUIDKey: right.uid, kAudioSubDeviceDriftCompensationKey: true],
            ],
            kAudioAggregateDeviceTapListKey: [
                [kAudioSubTapUIDKey: tap.uuid.uuidString, kAudioSubTapDriftCompensationKey: true],
            ],
        ]
        try check(AudioHardwareCreateAggregateDevice(description as CFDictionary, &aggregateID),
                  "Combining the two speakers")

        params.leftDisplayChannels = left.outputChannels
        params.sampleRate = CA.get(aggregateID, CA.address(kAudioDevicePropertyNominalSampleRate),
                                   initial: Float64(48_000)) ?? 48_000

        // 3. The render callback.
        let params = self.params
        try check(AudioDeviceCreateIOProcIDWithBlock(&procID, aggregateID, nil) {
            _, inInput, _, outOutput, _ in
            StereoEngine.render(input: inInput, output: outOutput, params: params)
        }, "Creating audio callback")

        // The displays have microphones. Switch their input streams off for our
        // callback so only the tap is read (no mic use, no orange dot).
        disableSubdeviceInputs(subdeviceInputStreams: left.inputStreams + right.inputStreams)

        try check(AudioDeviceStart(aggregateID, procID), "Starting audio")
        isRunning = true
    }

    func stop() {
        if aggregateID != kAudioObjectUnknown, let procID {
            AudioDeviceStop(aggregateID, procID)
            AudioDeviceDestroyIOProcID(aggregateID, procID)
        }
        procID = nil
        if aggregateID != kAudioObjectUnknown {
            AudioHardwareDestroyAggregateDevice(aggregateID)
            aggregateID = AudioObjectID(kAudioObjectUnknown)
        }
        if tapID != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tapID)
            tapID = AudioObjectID(kAudioObjectUnknown)
        }
        isRunning = false
    }

    /// Plays a short tone on the left speaker, then the right one.
    func playTestTone() {
        params.toneFrame = 0
        params.toneTotal = Int(params.sampleRate * 1.6)
    }

    private func disableSubdeviceInputs(subdeviceInputStreams: Int) {
        guard let procID else { return }
        let streams = CA.objectList(aggregateID, CA.address(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeInput))
        let count = streams.count
        // Subdevice inputs come first, tap streams after. If the layout isn't what we
        // expect, leave everything on rather than risk silencing the tap.
        guard subdeviceInputStreams > 0, count > subdeviceInputStreams else { return }

        // struct AudioHardwareIOProcStreamUsage { void* mIOProc; UInt32 mNumberStreams; UInt32 mStreamIsOn[]; }
        let headerSize = MemoryLayout<UnsafeMutableRawPointer>.size + MemoryLayout<UInt32>.size
        let byteCount = headerSize + count * MemoryLayout<UInt32>.size
        let raw = UnsafeMutableRawPointer.allocate(byteCount: max(byteCount, 16), alignment: 8)
        defer { raw.deallocate() }
        raw.storeBytes(of: unsafeBitCast(procID, to: UnsafeMutableRawPointer.self), as: UnsafeMutableRawPointer.self)
        raw.storeBytes(of: UInt32(count), toByteOffset: MemoryLayout<UnsafeMutableRawPointer>.size, as: UInt32.self)
        for i in 0..<count {
            raw.storeBytes(of: UInt32(i >= subdeviceInputStreams ? 1 : 0),
                           toByteOffset: headerSize + i * MemoryLayout<UInt32>.size, as: UInt32.self)
        }
        var address = CA.address(kAudioDevicePropertyIOProcStreamUsage, kAudioObjectPropertyScopeInput)
        let status = AudioObjectSetPropertyData(aggregateID, &address, 0, nil, UInt32(byteCount), raw)
        if status != noErr {
            NSLog("Simpfony: could not disable display microphones (%@)", CoreAudioError.describe(status))
        }
    }

    // MARK: - Real-time render (no allocation, no locks)

    private static func render(
        input: UnsafePointer<AudioBufferList>,
        output: UnsafeMutablePointer<AudioBufferList>,
        params: RealtimeParams
    ) {
        let inputs = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        let outputs = UnsafeMutableAudioBufferListPointer(output)

        // Find the tap: the last two input channels that carry data.
        // It's either one interleaved stereo buffer or two mono buffers.
        var leftSrc: UnsafeMutablePointer<Float>?
        var rightSrc: UnsafeMutablePointer<Float>?
        var leftStride = 1, rightStride = 1
        var inFrames = 0
        var i = inputs.count - 1
        while i >= 0 {
            let buffer = inputs[i]
            i -= 1
            guard let data = buffer.mData, buffer.mNumberChannels > 0, buffer.mDataByteSize > 0 else { continue }
            let channels = Int(buffer.mNumberChannels)
            let samples = data.assumingMemoryBound(to: Float.self)
            let frames = Int(buffer.mDataByteSize) / (MemoryLayout<Float>.size * channels)
            if rightSrc == nil {
                inFrames = frames
                if channels >= 2 {
                    leftSrc = samples + (channels - 2); rightSrc = samples + (channels - 1)
                    leftStride = channels; rightStride = channels
                    break
                }
                rightSrc = samples; rightStride = 1
            } else {
                leftSrc = samples + (channels - 1); leftStride = channels
                inFrames = min(inFrames, frames)
                break
            }
        }
        if leftSrc == nil { leftSrc = rightSrc; leftStride = rightStride } // mono source

        let gain = params.gain
        let swapped = params.swapped
        let leftChannels = params.leftDisplayChannels
        let toneTotal = params.toneTotal
        let toneStart = params.toneFrame
        let twoPiF = 2.0 * Double.pi * 660.0 / params.sampleRate
        var framesWritten = 0

        var channelBase = 0
        for buffer in outputs {
            let channels = Int(buffer.mNumberChannels)
            defer { channelBase += channels }
            guard let data = buffer.mData, channels > 0 else { continue }
            let out = data.assumingMemoryBound(to: Float.self)
            let frames = Int(buffer.mDataByteSize) / (MemoryLayout<Float>.size * channels)
            framesWritten = max(framesWritten, frames)

            for c in 0..<channels {
                let onLeftDisplay = (channelBase + c) < leftChannels
                let playsLeftSignal = onLeftDisplay != swapped
                let src = playsLeftSignal ? leftSrc : rightSrc
                let stride = playsLeftSignal ? leftStride : rightStride

                for f in 0..<frames {
                    var sample: Float = 0
                    if toneTotal > 0 {
                        // Test tone: first half on the left display, second half on the right.
                        let t = toneStart + f
                        if t < toneTotal {
                            let half = toneTotal / 2
                            let local = t < half ? t : t - half
                            if (t < half) == onLeftDisplay {
                                let fade = min(1.0, Double(min(local, half - local)) / 2000.0)
                                sample = Float(sin(Double(local) * twoPiF) * 0.25 * fade)
                            }
                        }
                    } else if let src, f < inFrames {
                        sample = src[f * stride] * gain
                    }
                    out[f * channels + c] = sample
                }
            }
        }

        if toneTotal > 0 {
            let next = toneStart + framesWritten
            if next >= toneTotal { params.toneTotal = 0; params.toneFrame = 0 } else { params.toneFrame = next }
        }
    }
}
