import AppKit
import CoreAudio
import Foundation
import ServiceManagement

final class AppModel: ObservableObject {
    @Published private(set) var devices: [AudioOutputDevice] = []
    @Published private(set) var isRunning = false
    @Published var errorMessage: String?

    @Published var leftUID: String { didSet { defaults.set(leftUID, forKey: "leftUID"); restartIfRunning() } }
    @Published var rightUID: String { didSet { defaults.set(rightUID, forKey: "rightUID"); restartIfRunning() } }
    @Published var volume: Double { didSet { defaults.set(volume, forKey: "volume"); engine.params.gain = Float(volume) } }
    @Published var swapped: Bool { didSet { defaults.set(swapped, forKey: "swapped"); engine.params.swapped = swapped } }
    @Published var syncVolume: Bool { didSet { defaults.set(syncVolume, forKey: "syncVolume"); updateVolumeSync() } }
    @Published var startOnLaunch: Bool { didSet { defaults.set(startOnLaunch, forKey: "startOnLaunch") } }
    @Published var launchAtLogin: Bool = SMAppService.mainApp.status == .enabled {
        didSet { setLaunchAtLogin(launchAtLogin) }
    }

    private let defaults = UserDefaults.standard
    private let engine = StereoEngine()
    private let volumeSync = VolumeSync()
    private var deviceListener: AudioObjectPropertyListenerBlock?

    init() {
        let saved = UserDefaults.standard
        saved.register(defaults: ["volume": 1.0, "syncVolume": true, "startOnLaunch": true])
        leftUID = saved.string(forKey: "leftUID") ?? ""
        rightUID = saved.string(forKey: "rightUID") ?? ""
        volume = saved.double(forKey: "volume")
        swapped = saved.bool(forKey: "swapped")
        syncVolume = saved.bool(forKey: "syncVolume")
        startOnLaunch = saved.bool(forKey: "startOnLaunch")
        engine.params.gain = Float(volume)
        engine.params.swapped = swapped

        refreshDevices()
        listenForDeviceChanges()
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.stop() }

        if startOnLaunch, left != nil, right != nil {
            DispatchQueue.main.async { self.start() }
        }
    }

    var left: AudioOutputDevice? { devices.first { $0.uid == leftUID } }
    var right: AudioOutputDevice? { devices.first { $0.uid == rightUID } }

    func toggle() { isRunning ? stop() : start() }

    func start() {
        guard let left, let right else {
            errorMessage = "Choose a left and a right speaker."
            return
        }
        do {
            try engine.start(left: left, right: right)
            isRunning = true
            errorMessage = nil
        } catch {
            isRunning = false
            errorMessage = error.localizedDescription
        }
        updateVolumeSync()
    }

    func stop() {
        engine.stop()
        isRunning = false
        updateVolumeSync()
    }

    func swapSides() { swapped.toggle() }

    func testTone() {
        if !isRunning { start() }
        if isRunning { engine.playTestTone() }
    }

    // MARK: - Private

    private func restartIfRunning() {
        if isRunning { start() }
    }

    private func updateVolumeSync() {
        if isRunning, syncVolume, let left, let right {
            volumeSync.start(left.id, right.id)
        } else {
            volumeSync.stop()
        }
    }

    private func refreshDevices() {
        devices = DeviceList.outputDevices()

        // First run (or a saved device has gone): pick the two Studio Displays.
        let displays = devices.filter(\.isStudioDisplay)
        if left == nil, let first = displays.first(where: { $0.uid != rightUID }) ?? devices.first(where: { $0.uid != rightUID }) {
            leftUID = first.uid
        }
        if right == nil, let second = displays.first(where: { $0.uid != leftUID }) ?? devices.first(where: { $0.uid != leftUID }) {
            rightUID = second.uid
        }

        // A display was unplugged while playing.
        if isRunning, left == nil || right == nil {
            stop()
            errorMessage = "A speaker was disconnected."
        }
    }

    private func listenForDeviceChanges() {
        var address = CA.address(kAudioHardwarePropertyDevices)
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.refreshDevices() }
        deviceListener = block
        AudioObjectAddPropertyListenerBlock(CA.system, &address, DispatchQueue.main, block)
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            errorMessage = "Launch at login: \(error.localizedDescription)"
        }
    }
}
