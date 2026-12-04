import CoreAudio
import Foundation

/// The volume keys only change the Mac's current output device, i.e. one display.
/// This mirrors any hardware-volume change on either display onto the other.
final class VolumeSync {
    private var timer: Timer?
    private var a = AudioObjectID(kAudioObjectUnknown)
    private var b = AudioObjectID(kAudioObjectUnknown)
    private var lastA: Float32 = -1
    private var lastB: Float32 = -1

    func start(_ first: AudioObjectID, _ second: AudioObjectID) {
        stop()
        a = first
        b = second
        lastA = Self.volume(a) ?? -1
        lastB = Self.volume(b) ?? -1
        // Start both at the same level.
        if lastA >= 0 { Self.setVolume(b, lastA); lastB = lastA }
        timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in self?.tick() }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func tick() {
        guard let va = Self.volume(a), let vb = Self.volume(b) else { return }
        if abs(va - lastA) > 0.001 {
            Self.setVolume(b, va)
            lastA = va; lastB = va
        } else if abs(vb - lastB) > 0.001 {
            Self.setVolume(a, vb)
            lastA = vb; lastB = vb
        }
    }

    private static func volumeElements(_ device: AudioObjectID) -> [AudioObjectPropertyElement] {
        let main = CA.address(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeOutput)
        if CA.isSettable(device, main) { return [kAudioObjectPropertyElementMain] }
        return [1, 2].filter {
            CA.isSettable(device, CA.address(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeOutput, $0))
        }
    }

    static func volume(_ device: AudioObjectID) -> Float32? {
        guard let element = volumeElements(device).first else { return nil }
        return CA.get(device, CA.address(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeOutput, element),
                      initial: Float32(0))
    }

    static func setVolume(_ device: AudioObjectID, _ value: Float32) {
        for element in volumeElements(device) {
            CA.set(device, CA.address(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeOutput, element), value)
        }
    }
}
