import CoreAudio
import Foundation

/// Thin helpers over the C Core Audio property API.
enum CA {
    static let system = AudioObjectID(kAudioObjectSystemObject)

    static func address(
        _ selector: AudioObjectPropertySelector,
        _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
        _ element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain
    ) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }

    static func get<T>(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress, initial: T) -> T? {
        var address = address
        var value = initial
        var size = UInt32(MemoryLayout<T>.size)
        let status = AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value)
        return status == noErr ? value : nil
    }

    @discardableResult
    static func set<T>(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress, _ value: T) -> OSStatus {
        var address = address
        var value = value
        return AudioObjectSetPropertyData(object, &address, 0, nil, UInt32(MemoryLayout<T>.size), &value)
    }

    static func isSettable(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress) -> Bool {
        var address = address
        guard AudioObjectHasProperty(object, &address) else { return false }
        var settable: DarwinBoolean = false
        return AudioObjectIsPropertySettable(object, &address, &settable) == noErr && settable.boolValue
    }

    static func string(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = address(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value)
        guard status == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }

    static func objectList(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress) -> [AudioObjectID] {
        var address = address
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids
    }

    static func channelCount(_ device: AudioObjectID, scope: AudioObjectPropertyScope) -> Int {
        var address = address(kAudioDevicePropertyStreamConfiguration, scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(
            byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, raw) == noErr else { return 0 }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    static func streamCount(_ device: AudioObjectID, scope: AudioObjectPropertyScope) -> Int {
        objectList(device, address(kAudioDevicePropertyStreams, scope)).count
    }

    static func device(withUID uid: String) -> AudioObjectID? {
        DeviceList.allDeviceIDs().first { string($0, kAudioDevicePropertyDeviceUID) == uid }
    }
}

struct CoreAudioError: LocalizedError {
    let status: OSStatus
    let operation: String

    var errorDescription: String? { "\(operation) failed (\(Self.describe(status)))" }

    static func describe(_ status: OSStatus) -> String {
        let n = UInt32(bitPattern: status)
        let bytes = [24, 16, 8, 0].map { UInt8((n >> UInt32($0)) & 0xFF) }
        if bytes.allSatisfy({ $0 >= 32 && $0 < 127 }) {
            return "'" + String(decoding: bytes, as: UTF8.self) + "'"
        }
        return "\(status)"
    }
}

func check(_ status: OSStatus, _ operation: String) throws {
    if status != noErr { throw CoreAudioError(status: status, operation: operation) }
}

// MARK: - Devices

struct AudioOutputDevice: Identifiable, Hashable {
    let id: AudioObjectID
    let uid: String
    let name: String
    var displayName: String
    let outputChannels: Int
    let inputStreams: Int

    var isStudioDisplay: Bool { name.localizedCaseInsensitiveContains("Studio Display") }
}

enum DeviceList {
    static func allDeviceIDs() -> [AudioObjectID] {
        CA.objectList(CA.system, CA.address(kAudioHardwarePropertyDevices))
    }

    /// Every real (non-aggregate) device that can play audio.
    static func outputDevices() -> [AudioOutputDevice] {
        var devices: [AudioOutputDevice] = []
        for id in allDeviceIDs() {
            let transport = CA.get(id, CA.address(kAudioDevicePropertyTransportType), initial: UInt32(0)) ?? 0
            if transport == UInt32(kAudioDeviceTransportTypeAggregate) { continue }
            let outputs = CA.channelCount(id, scope: kAudioObjectPropertyScopeOutput)
            guard outputs > 0,
                  let uid = CA.string(id, kAudioDevicePropertyDeviceUID),
                  let name = CA.string(id, kAudioObjectPropertyName)
            else { continue }
            devices.append(AudioOutputDevice(
                id: id, uid: uid, name: name, displayName: name, outputChannels: outputs,
                inputStreams: CA.streamCount(id, scope: kAudioObjectPropertyScopeInput)))
        }

        // Two Studio Displays share a name, so number them (stable order by UID).
        devices.sort { ($0.name, $0.uid) < ($1.name, $1.uid) }
        let counts = Dictionary(grouping: devices, by: \.name).mapValues(\.count)
        var seen: [String: Int] = [:]
        for i in devices.indices where counts[devices[i].name, default: 0] > 1 {
            seen[devices[i].name, default: 0] += 1
            devices[i].displayName = "\(devices[i].name) #\(seen[devices[i].name]!)"
        }
        return devices
    }
}
