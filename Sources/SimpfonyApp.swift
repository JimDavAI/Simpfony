import AppKit
import SwiftUI

@main
struct SimpfonyApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        MenuBarExtra {
            ContentView(model: model)
        } label: {
            Image(systemName: model.isRunning ? "hifispeaker.2.fill" : "hifispeaker.2")
        }
        .menuBarExtraStyle(.window)
    }
}

struct ContentView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Simpfony").font(.headline)
                Spacer()
                Toggle("", isOn: Binding(get: { model.isRunning }, set: { _ in model.toggle() }))
                    .toggleStyle(.switch)
                    .labelsHidden()
            }
            Text(model.isRunning ? "Playing in stereo across both speakers" : "Off: audio plays normally")
                .font(.caption)
                .foregroundStyle(.secondary)

            Divider()

            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow {
                    Text("Left")
                    devicePicker(selection: $model.leftUID)
                }
                GridRow {
                    Text("Right")
                    devicePicker(selection: $model.rightUID)
                }
            }

            HStack {
                Button("Swap left/right", action: model.swapSides)
                Button("Test left → right", action: model.testTone)
            }
            if model.swapped {
                Text("Swapped: the Left speaker is playing the right channel.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            HStack {
                Image(systemName: "speaker.fill").foregroundStyle(.secondary)
                Slider(value: $model.volume, in: 0...1)
                Image(systemName: "speaker.wave.3.fill").foregroundStyle(.secondary)
            }

            Divider()

            Toggle("Keep both displays at the same volume", isOn: $model.syncVolume)
            Toggle("Turn on stereo when the app opens", isOn: $model.startOnLaunch)
            Toggle("Open at login", isOn: $model.launchAtLogin)

            if let error = model.errorMessage {
                Text(error).font(.caption).foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Divider()

            HStack {
                Spacer()
                Button("Quit Simpfony") { NSApplication.shared.terminate(nil) }
            }
        }
        .padding()
        .frame(width: 340)
    }

    private func devicePicker(selection: Binding<String>) -> some View {
        Picker("", selection: selection) {
            ForEach(model.devices) { device in
                Text(device.displayName).tag(device.uid)
            }
        }
        .labelsHidden()
    }
}
