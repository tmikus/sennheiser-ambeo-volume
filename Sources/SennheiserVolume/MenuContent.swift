import SwiftUI
import AppKit

/// The menu-bar dropdown UI.
struct MenuContent: View {
    let controller: VolumeController
    let keyTap: MediaKeyTap
    let audioMonitor: AudioOutputMonitor
    let hdmiAudioReset: HDMIAudioReset

    @State private var cap: Int = Settings.shared.maxVolumeCap
    @State private var host: String = Settings.shared.host
    @State private var launchAtLogin: Bool = LaunchAtLogin.isEnabled
    @State private var hasPermission: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header

            if !hasPermission {
                permissionWarning
                Divider()
            }

            outputSection
            Divider()
            volumeSection
            Divider()
            capSection
            Divider()
            hostSection
            Divider()
            settingsSection
            Divider()

            Button("Quit Ambeo Volume") { NSApplication.shared.terminate(nil) }
                .keyboardShortcut("q")
        }
        .padding(14)
        .frame(width: 280)
        .onAppear { refresh() }
    }

    // MARK: - Sections

    private var header: some View {
        HStack {
            Image(systemName: controller.isMuted ? "speaker.slash.fill" : "hifispeaker.fill")
            Text("Ambeo Soundbar")
                .font(.headline)
            Spacer()
            Circle()
                .fill(controller.isReachable ? Color.green : Color.red)
                .frame(width: 8, height: 8)
                .help(controller.isReachable ? "Connected" : "Unreachable")
        }
    }

    private var permissionWarning: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Accessibility permission needed", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .font(.subheadline.weight(.semibold))
            Text("Required to capture the volume keys.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Button("Open Accessibility Settings…") {
                keyTap.requestAccessibilityPermission()
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                    NSWorkspace.shared.open(url)
                }
            }
        }
    }

    private var outputSection: some View {
        HStack(spacing: 6) {
            Image(systemName: audioMonitor.isSoundbarActive ? "checkmark.circle.fill" : "circle.dashed")
                .foregroundStyle(audioMonitor.isSoundbarActive ? .green : .secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text("Output: \(audioMonitor.outputName)")
                    .font(.subheadline)
                    .lineLimit(1)
                Text(audioMonitor.isSoundbarActive ? "Controlling volume keys" : "Keys pass through to macOS")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                hdmiAudioReset.resetNow()
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.borderless)
            .help("Restart HDMI audio (if the soundbar is silent)")
        }
    }

    private var volumeSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Volume")
                Spacer()
                Text(controller.isMuted ? "Muted" : "\(controller.volume)")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            Slider(
                value: Binding(
                    get: { Double(controller.volume) },
                    set: { controller.setVolumeFromUI(Int($0.rounded())) }
                ),
                in: 0...Double(cap),
                step: 1
            )
            Text("Capped at \(cap)")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
    }

    private var capSection: some View {
        Stepper(value: $cap, in: 1...100) {
            HStack {
                Text("Max volume cap")
                Spacer()
                Text("\(cap)").monospacedDigit().foregroundStyle(.secondary)
            }
        }
        .onChange(of: cap) { _, newValue in
            Settings.shared.maxVolumeCap = newValue
        }
    }

    private var hostSection: some View {
        HStack {
            Text("Soundbar host")
            Spacer()
            TextField("ambeo", text: $host)
                .textFieldStyle(.roundedBorder)
                .frame(width: 120)
                .onSubmit {
                    Settings.shared.host = host
                    controller.reloadHost()
                }
        }
    }

    private var settingsSection: some View {
        Toggle("Launch at login", isOn: $launchAtLogin)
            .onChange(of: launchAtLogin) { _, newValue in
                LaunchAtLogin.setEnabled(newValue)
            }
    }

    private func refresh() {
        hasPermission = keyTap.hasAccessibilityPermission
        launchAtLogin = LaunchAtLogin.isEnabled
        Task { await controller.refreshFromDevice() }
    }
}
