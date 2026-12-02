import AVFoundation
import SwiftUI

struct SetupWindowView: View {
    @ObservedObject var config: RecordingConfig
    @ObservedObject var permissions: PermissionManager
    @ObservedObject var micCapture: MicCapture
    @ObservedObject var recorder: ScreenRecorder

    let recentRecordings: [RecordingItem]
    let statusError: String?
    let onStartRecording: () -> Void
    let onRefreshDevices: () -> Void
    let onOpenRecording: (RecordingItem) -> Void
    let onRevealRecording: (RecordingItem) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            headerView

            if !permissions.screenRecordingGranted ||
                (config.cameraEnabled && permissions.cameraStatus != .granted) ||
                (config.micEnabled && permissions.microphoneStatus != .granted) {
                permissionsBanner
            }

            if let error = statusError {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundColor(.orange)
                    Text(error)
                        .font(.system(size: 11.5))
                        .foregroundColor(.white.opacity(0.9))
                        .lineLimit(3)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.15))
                .cornerRadius(10)
            }

            // Screen Section
            sectionCard(title: "Screen", icon: "display") {
                HStack(spacing: 8) {
                    Picker("Display", selection: $config.selectedDisplayID) {
                        if config.availableDisplays.isEmpty {
                            Text("Grant Screen Access to list displays").tag(Optional<CGDirectDisplayID>.none)
                        } else {
                            ForEach(config.availableDisplays) { disp in
                                Text(disp.name).tag(Optional(disp.id))
                            }
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: .infinity)

                    Button(action: onRefreshDevices) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(.white.opacity(0.8))
                            .frame(width: 26, height: 26)
                            .background(Color.white.opacity(0.08))
                            .cornerRadius(6)
                    }
                    .buttonStyle(.plain)
                    .help("Refresh displays and devices")
                }

                HStack {
                    Text("Frame rate")
                        .font(.system(size: 12))
                        .foregroundColor(.white.opacity(0.75))
                    Spacer()
                    Picker("", selection: $config.frameRate) {
                        ForEach(FrameRateOption.allCases) { fps in
                            Text(fps.label).tag(fps)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 140)
                }
            }

            // Camera Bubble Section
            sectionCard(title: "Camera Bubble", icon: "person.crop.circle") {
                Toggle(isOn: $config.cameraEnabled) {
                    Text("Show circular camera on screen")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(.white)
                }
                .toggleStyle(.switch)

                if config.cameraEnabled {
                    Picker("Camera", selection: $config.selectedCameraID) {
                        if config.availableCameras.isEmpty {
                            Text("No camera detected").tag(Optional<String>.none)
                        } else {
                            ForEach(config.availableCameras, id: \.uniqueID) { cam in
                                Text(cam.localizedName).tag(Optional(cam.uniqueID))
                            }
                        }
                    }
                    .labelsHidden()

                    HStack {
                        Text("Bubble size")
                            .font(.system(size: 12))
                            .foregroundColor(.white.opacity(0.75))
                        Spacer()
                        Picker("", selection: $config.bubbleSize) {
                            ForEach(BubbleSize.allCases) { sz in
                                Text(sz.label).tag(sz)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 175)
                    }

                    Toggle(isOn: $config.mirrorCamera) {
                        Text("Mirror camera horizontally")
                            .font(.system(size: 12))
                            .foregroundColor(.white.opacity(0.8))
                    }
                    .toggleStyle(.checkbox)
                }
            }

            // Audio Section
            sectionCard(title: "Audio", icon: "waveform") {
                Toggle(isOn: $config.micEnabled) {
                    Text("Record Microphone")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(.white)
                }
                .toggleStyle(.switch)

                if config.micEnabled {
                    Picker("Microphone", selection: $config.selectedMicID) {
                        if config.availableMics.isEmpty {
                            Text("No microphone detected").tag(Optional<String>.none)
                        } else {
                            ForEach(config.availableMics, id: \.uniqueID) { mic in
                                Text(mic.localizedName).tag(Optional(mic.uniqueID))
                            }
                        }
                    }
                    .labelsHidden()

                    MicMeterBar(level: micCapture.level)
                }

                Toggle(isOn: $config.systemAudioEnabled) {
                    Text("Record Mac System Audio")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(.white)
                }
                .toggleStyle(.switch)
            }

            // Footer options + Record CTA
            HStack {
                Text("Countdown")
                    .font(.system(size: 12))
                    .foregroundColor(.white.opacity(0.75))
                Spacer()
                Picker("", selection: $config.countdownSeconds) {
                    Text("Instant").tag(0)
                    Text("3 sec").tag(3)
                }
                .pickerStyle(.segmented)
                .frame(width: 140)
            }
            .padding(.horizontal, 4)

            Button(action: onStartRecording) {
                HStack(spacing: 8) {
                    Circle()
                        .fill(Color.white)
                        .frame(width: 10, height: 10)
                    Text(recorder.isRecording ? "Recording…" : "Start Recording")
                        .font(.system(size: 14, weight: .semibold))
                }
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
                .background(
                    LinearGradient(
                        colors: [
                            Color(red: 0.38, green: 0.28, blue: 0.96),
                            Color(red: 0.88, green: 0.28, blue: 0.48)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .cornerRadius(11)
            }
            .buttonStyle(.plain)
            .disabled(recorder.isRecording)

            HStack {
                Image(systemName: "folder.fill")
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.5))
                Text("Saves MP4 directly to ~/Desktop")
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.55))
                Spacer()
                Text("⌘⇧R")
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundColor(.white.opacity(0.45))
            }

            if !recentRecordings.isEmpty {
                Divider().background(Color.white.opacity(0.12))
                VStack(alignment: .leading, spacing: 6) {
                    Text("Recent Recordings")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(.white.opacity(0.65))
                    ForEach(recentRecordings.prefix(3)) { item in
                        HStack(spacing: 8) {
                            Image(systemName: "film")
                                .font(.system(size: 11))
                                .foregroundColor(Color(red: 0.56, green: 0.48, blue: 1.0))
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.fileName)
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundColor(.white.opacity(0.92))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Text("\(item.formattedDuration) · \(item.formattedFileSize)")
                                    .font(.system(size: 10))
                                    .foregroundColor(.white.opacity(0.5))
                            }
                            Spacer()
                            Button("Open") { onOpenRecording(item) }
                                .font(.system(size: 11, weight: .medium))
                                .buttonStyle(.plain)
                                .foregroundColor(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.white.opacity(0.12))
                                .cornerRadius(6)
                            Button(action: { onRevealRecording(item) }) {
                                Image(systemName: "folder")
                                    .font(.system(size: 11))
                                    .foregroundColor(.white.opacity(0.8))
                                    .padding(5)
                                    .background(Color.white.opacity(0.08))
                                    .cornerRadius(6)
                            }
                            .buttonStyle(.plain)
                            .help("Show in Finder")
                        }
                    }
                }
            }
        }
        .padding(18)
        .frame(width: 390)
        .background(Color(red: 0.09, green: 0.09, blue: 0.13))
        .preferredColorScheme(.dark)
    }

    private var headerView: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color(red: 0.36, green: 0.25, blue: 0.95), Color(red: 0.90, green: 0.31, blue: 0.48)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 32, height: 32)
                Circle()
                    .strokeBorder(Color.white, lineWidth: 2)
                    .frame(width: 16, height: 16)
                Circle()
                    .fill(Color.white)
                    .frame(width: 6, height: 6)
            }

            VStack(alignment: .leading, spacing: 1) {
                Text("LoomClone")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(.white)
                Text("Screen + Circle Cam → MP4")
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.55))
            }
            Spacer()
            Text("FREE · LOCAL")
                .font(.system(size: 9.5, weight: .bold))
                .foregroundColor(.white.opacity(0.8))
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Color.white.opacity(0.10))
                .clipShape(Capsule())
        }
    }

    private var permissionsBanner: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Permissions Needed")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.yellow)

            if !permissions.screenRecordingGranted {
                HStack {
                    Text("Screen Recording")
                        .font(.system(size: 11.5))
                        .foregroundColor(.white.opacity(0.9))
                    Spacer()
                    Button("Allow") {
                        permissions.requestScreenRecording()
                        onRefreshDevices()
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    Button("Settings") {
                        permissions.openScreenRecordingSettings()
                    }
                    .font(.system(size: 11))
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }

            if config.cameraEnabled && permissions.cameraStatus != .granted {
                HStack {
                    Text("Camera Access")
                        .font(.system(size: 11.5))
                        .foregroundColor(.white.opacity(0.9))
                    Spacer()
                    Button(permissions.cameraStatus == .notDetermined ? "Allow" : "Settings") {
                        if permissions.cameraStatus == .notDetermined {
                            Task {
                                _ = await permissions.requestCamera()
                                onRefreshDevices()
                            }
                        } else {
                            permissions.openCameraSettings()
                        }
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            }

            if config.micEnabled && permissions.microphoneStatus != .granted {
                HStack {
                    Text("Microphone Access")
                        .font(.system(size: 11.5))
                        .foregroundColor(.white.opacity(0.9))
                    Spacer()
                    Button(permissions.microphoneStatus == .notDetermined ? "Allow" : "Settings") {
                        if permissions.microphoneStatus == .notDetermined {
                            Task {
                                _ = await permissions.requestMicrophone()
                                onRefreshDevices()
                            }
                        } else {
                            permissions.openMicrophoneSettings()
                        }
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            }
        }
        .padding(10)
        .background(Color.yellow.opacity(0.10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Color.yellow.opacity(0.28), lineWidth: 1)
        )
        .cornerRadius(10)
    }

    private func sectionCard<Content: View>(title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(Color(red: 0.58, green: 0.49, blue: 1.0))
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white.opacity(0.85))
            }
            content()
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.055))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
        )
        .cornerRadius(11)
    }
}

private struct MicMeterBar: View {
    let level: Float

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 3)
                    .fill(Color.white.opacity(0.10))
                RoundedRectangle(cornerRadius: 3)
                    .fill(
                        LinearGradient(
                            colors: [.green, .yellow, .red],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: max(4, geo.size.width * CGFloat(level)))
                    .animation(.linear(duration: 0.06), value: level)
            }
        }
        .frame(height: 6)
    }
}
