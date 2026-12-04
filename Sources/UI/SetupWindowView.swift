import AVFoundation
import SwiftUI

enum SetupTab: String, CaseIterable, Identifiable {
    case record = "Record"
    case styleFX = "Style & FX"
    case exportPrivacy = "Export & Privacy"

    var id: String { rawValue }
}

final class SetupTabState: ObservableObject {
    @Published var selectedTab: SetupTab = .record
}

struct SetupWindowView: View {
    @ObservedObject var config: RecordingConfig
    @ObservedObject var permissions: PermissionManager
    @ObservedObject var micCapture: MicCapture
    @ObservedObject var recorder: ScreenRecorder
    @ObservedObject var tabState: SetupTabState

    let recentRecordings: [RecordingItem]
    let stagedClips: [RecordingItem]
    let statusError: String?
    let onStartRecording: () -> Void
    let onSelectArea: () -> Void
    let onRefreshDevices: () -> Void
    let onChooseSaveFolder: () -> Void
    let onOpenRecording: (RecordingItem) -> Void
    let onEditRecording: (RecordingItem) -> Void
    let onRevealRecording: (RecordingItem) -> Void
    let onStitchClips: () -> Void
    let onClearStagedClips: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerView

            Picker("", selection: $tabState.selectedTab) {
                ForEach(SetupTab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)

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
                .padding(9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.15))
                .cornerRadius(9)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    switch tabState.selectedTab {
                    case .record:
                        recordTabContent
                    case .styleFX:
                        styleFXTabContent
                    case .exportPrivacy:
                        exportPrivacyTabContent
                    }
                }
                .padding(.bottom, 4)
            }
            .frame(maxHeight: 440)

            // Multi-clip banner if clips are staged
            if !stagedClips.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "film.stack")
                        .foregroundColor(Color(red: 0.62, green: 0.54, blue: 1.0))
                    Text("\(stagedClips.count) clip(s) queued")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(.white)
                    Spacer()
                    if stagedClips.count >= 2 {
                        Button("Stitch MP4") { onStitchClips() }
                            .font(.system(size: 11, weight: .semibold))
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                    }
                    Button("Clear") { onClearStagedClips() }
                        .font(.system(size: 11))
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
                .padding(9)
                .background(Color(red: 0.38, green: 0.28, blue: 0.96).opacity(0.18))
                .cornerRadius(9)
            }

            // Primary Record CTA
            Button(action: onStartRecording) {
                HStack(spacing: 8) {
                    Circle()
                        .fill(Color.white)
                        .frame(width: 10, height: 10)
                    Text(recorder.isRecording ? "Recording…" : (config.multiClipMode ? "Record Next Clip" : "Start Recording"))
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
                    .font(.system(size: 10.5))
                    .foregroundColor(.white.opacity(0.5))
                Text("Saves to \(config.saveFolderURL.lastPathComponent)")
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.55))
                    .lineLimit(1)
                Spacer()
                Text("Global: ⌘⇧R")
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundColor(.white.opacity(0.45))
            }
        }
        .padding(16)
        .frame(width: 420)
        .background(Color(red: 0.09, green: 0.09, blue: 0.13))
        .preferredColorScheme(.dark)
    }

    // MARK: - Tab 1: Record

    private var recordTabContent: some View {
        VStack(alignment: .leading, spacing: 11) {
            sectionCard(title: "Capture Source", icon: "display") {
                Picker("", selection: $config.captureMode) {
                    ForEach(CaptureMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                if config.captureMode == .display || config.captureMode == .area {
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

                        refreshButton
                    }
                }

                if config.captureMode == .window {
                    HStack(spacing: 8) {
                        Picker("Window", selection: $config.selectedWindowID) {
                            if config.availableWindows.isEmpty {
                                Text("No windows detected").tag(Optional<CGWindowID>.none)
                            } else {
                                ForEach(config.availableWindows) { win in
                                    Text(win.displayName).tag(Optional(win.id))
                                }
                            }
                        }
                        .labelsHidden()
                        .frame(maxWidth: .infinity)

                        refreshButton
                    }
                }

                if config.captureMode == .area {
                    HStack(spacing: 8) {
                        Picker("Aspect", selection: $config.areaAspectPreset) {
                            ForEach(AspectPreset.allCases) { p in
                                Text(p.rawValue).tag(p)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(maxWidth: .infinity)

                        Button("Select Area") { onSelectArea() }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                    }

                    if let rect = config.selectedAreaRect {
                        Text("Selected: \(Int(rect.width))×\(Int(rect.height)) at (\(Int(rect.origin.x)), \(Int(rect.origin.y)))")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(Color(red: 0.62, green: 0.54, blue: 1.0))
                    } else {
                        Text("Tip: Click \"Select Area\" or hit Record to drag a region.")
                            .font(.system(size: 11))
                            .foregroundColor(.white.opacity(0.55))
                    }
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
                    .frame(width: 130)

                    Picker("", selection: $config.countdownSeconds) {
                        Text("0s").tag(0)
                        Text("3s").tag(3)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 82)
                }
            }

            sectionCard(title: "Camera Bubble", icon: "person.crop.circle") {
                Toggle(isOn: $config.cameraEnabled) {
                    Text(config.captureMode == .cameraOnly ? "Camera Active" : "Show camera overlay")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(.white)
                }
                .toggleStyle(.switch)

                if config.cameraEnabled || config.captureMode == .cameraOnly {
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

                    if config.captureMode != .cameraOnly {
                        HStack {
                            Text("Size")
                                .font(.system(size: 11.5))
                                .foregroundColor(.white.opacity(0.7))
                            Picker("", selection: $config.bubbleSize) {
                                ForEach(BubbleSize.allCases) { sz in
                                    Text(sz.rawValue).tag(sz)
                                }
                            }
                            .pickerStyle(.segmented)
                            .frame(width: 112)

                            Spacer()

                            Picker("", selection: $config.bubbleShape) {
                                ForEach(BubbleShape.allCases) { sh in
                                    Text(sh.rawValue).tag(sh)
                                }
                            }
                            .pickerStyle(.segmented)
                            .frame(width: 175)
                        }
                    }

                    HStack(spacing: 14) {
                        Toggle("Mirror", isOn: $config.mirrorCamera)
                            .font(.system(size: 12))
                            .toggleStyle(.checkbox)
                        Toggle("Portrait Blur", isOn: $config.backgroundBlur)
                            .font(.system(size: 12))
                            .toggleStyle(.checkbox)
                    }
                }
            }

            sectionCard(title: "Audio & Mixing", icon: "waveform") {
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

                    HStack(spacing: 8) {
                        Image(systemName: "mic.fill").font(.system(size: 10.5)).foregroundColor(.white.opacity(0.65))
                        Slider(value: $config.micVolume, in: 0...2.0)
                        Text("\(Int(config.micVolume * 100))%")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundColor(.white.opacity(0.7))
                            .frame(width: 36, alignment: .trailing)
                    }

                    Toggle("Voice Isolation (Noise & Rumble Reduction)", isOn: $config.voiceIsolationEnabled)
                        .font(.system(size: 11.5))
                        .toggleStyle(.checkbox)
                }

                if config.captureMode != .cameraOnly {
                    Toggle(isOn: $config.systemAudioEnabled) {
                        Text("Record Mac System Audio")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundColor(.white)
                    }
                    .toggleStyle(.switch)

                    if config.systemAudioEnabled {
                        HStack(spacing: 8) {
                            Image(systemName: "speaker.wave.2.fill").font(.system(size: 10.5)).foregroundColor(.white.opacity(0.65))
                            Slider(value: $config.systemAudioVolume, in: 0...2.0)
                            Text("\(Int(config.systemAudioVolume * 100))%")
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundColor(.white.opacity(0.7))
                                .frame(width: 36, alignment: .trailing)
                        }
                    }
                }
            }

            if !recentRecordings.isEmpty {
                sectionCard(title: "Recent Recordings", icon: "film") {
                    ForEach(recentRecordings.prefix(4)) { item in
                        HStack(spacing: 7) {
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
                            Button("Edit") { onEditRecording(item) }
                                .font(.system(size: 10.5, weight: .semibold))
                                .buttonStyle(.plain)
                                .foregroundColor(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color(red: 0.42, green: 0.34, blue: 0.96))
                                .cornerRadius(6)
                            Button("Open") { onOpenRecording(item) }
                                .font(.system(size: 10.5, weight: .medium))
                                .buttonStyle(.plain)
                                .foregroundColor(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.white.opacity(0.12))
                                .cornerRadius(6)
                            Button(action: { onRevealRecording(item) }) {
                                Image(systemName: "folder")
                                    .font(.system(size: 10.5))
                                    .foregroundColor(.white.opacity(0.8))
                                    .padding(5)
                                    .background(Color.white.opacity(0.08))
                                    .cornerRadius(6)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Tab 2: Style & FX

    private var styleFXTabContent: some View {
        VStack(alignment: .leading, spacing: 11) {
            sectionCard(title: "Screen Studio Canvas Framing", icon: "sparkles.rectangle.stack") {
                Picker("Background", selection: $config.canvasTheme) {
                    ForEach(CanvasTheme.allCases) { theme in
                        Text(theme.rawValue).tag(theme)
                    }
                }
                .labelsHidden()

                if config.canvasTheme != .none {
                    HStack {
                        Text("Padding")
                            .font(.system(size: 11.5))
                            .foregroundColor(.white.opacity(0.75))
                        Slider(value: $config.canvasPadding, in: 16...120)
                        Text("\(Int(config.canvasPadding))px")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(.white.opacity(0.7))
                            .frame(width: 40, alignment: .trailing)
                    }
                    Text("Adds rounded corners, drop shadow, and gradient backdrop around your recording.")
                        .font(.system(size: 10.5))
                        .foregroundColor(.white.opacity(0.55))
                }
            }

            sectionCard(title: "Presentation & Cursor Effects", icon: "cursorarrow.click.2") {
                Toggle("Mouse Click Highlight Ripples", isOn: $config.clickHighlightEnabled)
                    .font(.system(size: 12))
                    .toggleStyle(.switch)

                Toggle("Cursor Spotlight Halo", isOn: $config.cursorHaloEnabled)
                    .font(.system(size: 12))
                    .toggleStyle(.switch)

                Toggle("Auto-Zoom on Clicks (1.55× smooth pan)", isOn: $config.autoZoomOnClicks)
                    .font(.system(size: 12))
                    .toggleStyle(.switch)

                Toggle("Keystroke Overlay (Show Shortcuts)", isOn: $config.keystrokeOverlayEnabled)
                    .font(.system(size: 12))
                    .toggleStyle(.switch)

                if config.keystrokeOverlayEnabled && !permissions.accessibilityGranted {
                    HStack {
                        Text("Accessibility permission needed for global keystrokes")
                            .font(.system(size: 10.5))
                            .foregroundColor(.yellow)
                        Spacer()
                        Button("Enable") {
                            permissions.requestAccessibilityPrompt()
                            permissions.openAccessibilitySettings()
                        }
                        .font(.system(size: 10.5, weight: .semibold))
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                }

                Toggle("Auto-Fade Screen Drawings (after 3s)", isOn: $config.annotationAutoFade)
                    .font(.system(size: 12))
                    .toggleStyle(.checkbox)
            }

            sectionCard(title: "Global Hotkeys (Work From Any App)", icon: "keyboard") {
                hotkeyRow("Start / Stop Recording", "⌘ ⇧ R")
                hotkeyRow("Pause / Resume", "⌘ ⇧ P")
                hotkeyRow("Mute / Unmute Mic", "⌘ ⇧ M")
                hotkeyRow("Toggle Camera Bubble", "⌘ ⇧ C")
                hotkeyRow("Toggle Screen Drawing", "⌘ ⇧ D")
            }
        }
    }

    // MARK: - Tab 3: Export & Privacy

    private var exportPrivacyTabContent: some View {
        VStack(alignment: .leading, spacing: 11) {
            sectionCard(title: "Output & Workflow", icon: "square.and.arrow.down") {
                HStack(spacing: 8) {
                    Text(config.saveFolderPath)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(.white.opacity(0.8))
                        .lineLimit(1)
                        .truncationMode(.head)
                    Spacer()
                    Button("Choose…") { onChooseSaveFolder() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }

                HStack(spacing: 8) {
                    Text("Name")
                        .font(.system(size: 11.5))
                        .foregroundColor(.white.opacity(0.7))
                    TextField("Loom-{date}-{time}", text: $config.filenameTemplate)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11.5))
                }

                Toggle("Auto-copy finished video file to clipboard", isOn: $config.autoCopyFileToClipboard)
                    .font(.system(size: 12))
                    .toggleStyle(.switch)

                Toggle("Open Quick Editor (Trim / GIF / Captions / S3) after stop", isOn: $config.openEditorAfterStop)
                    .font(.system(size: 12))
                    .toggleStyle(.switch)

                Toggle("Multi-Clip Mode (record takes & stitch into 1 MP4)", isOn: $config.multiClipMode)
                    .font(.system(size: 12))
                    .toggleStyle(.switch)
            }

            sectionCard(title: "Privacy", icon: "eye.slash") {
                Toggle("Hide Desktop icons while recording", isOn: $config.hideDesktopIcons)
                    .font(.system(size: 12))
                    .toggleStyle(.switch)

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Exclude Apps From Recording")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(.white.opacity(0.8))
                        Spacer()
                        refreshButton
                    }

                    if config.availableRunningApps.isEmpty {
                        Text("Click refresh to list running apps.")
                            .font(.system(size: 11))
                            .foregroundColor(.white.opacity(0.5))
                    } else {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(config.availableRunningApps) { app in
                                    let isExcluded = config.excludedAppBundleIDs.contains(app.id)
                                    Button(action: {
                                        if isExcluded {
                                            config.excludedAppBundleIDs.remove(app.id)
                                        } else {
                                            config.excludedAppBundleIDs.insert(app.id)
                                        }
                                    }) {
                                        HStack(spacing: 7) {
                                            Image(systemName: isExcluded ? "checkmark.square.fill" : "square")
                                                .foregroundColor(isExcluded ? Color(red: 0.58, green: 0.49, blue: 1.0) : .white.opacity(0.4))
                                            Text(app.name)
                                                .font(.system(size: 11.5))
                                                .foregroundColor(.white.opacity(0.9))
                                            Spacer()
                                        }
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        .frame(maxHeight: 120)
                    }
                }
            }
        }
    }

    // MARK: - Shared UI Helpers

    private var refreshButton: some View {
        Button(action: onRefreshDevices) {
            Image(systemName: "arrow.clockwise")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundColor(.white.opacity(0.8))
                .frame(width: 24, height: 24)
                .background(Color.white.opacity(0.08))
                .cornerRadius(6)
        }
        .buttonStyle(.plain)
        .help("Refresh displays, windows, and devices")
    }

    private func hotkeyRow(_ label: String, _ keys: String) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 11.5))
                .foregroundColor(.white.opacity(0.82))
            Spacer()
            Text(keys)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundColor(.white)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.white.opacity(0.10))
                .cornerRadius(5)
        }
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
                Text("LoomClone Studio")
                    .font(.system(size: 15.5, weight: .bold))
                    .foregroundColor(.white)
                Text("Screen · Window · Area · Circle Cam · Local MP4")
                    .font(.system(size: 10.5))
                    .foregroundColor(.white.opacity(0.55))
            }
            Spacer()
            Text("FREE · LOCAL")
                .font(.system(size: 9, weight: .bold))
                .foregroundColor(.white.opacity(0.8))
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Color.white.opacity(0.10))
                .clipShape(Capsule())
        }
    }

    private var permissionsBanner: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Permissions Needed")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundColor(.yellow)

            if !permissions.screenRecordingGranted {
                HStack {
                    Text("Screen Recording").font(.system(size: 11.5)).foregroundColor(.white.opacity(0.9))
                    Spacer()
                    Button("Allow") {
                        permissions.requestScreenRecording()
                        onRefreshDevices()
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    Button("Settings") { permissions.openScreenRecordingSettings() }
                        .font(.system(size: 11))
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            }

            if config.cameraEnabled && permissions.cameraStatus != .granted {
                HStack {
                    Text("Camera Access").font(.system(size: 11.5)).foregroundColor(.white.opacity(0.9))
                    Spacer()
                    Button(permissions.cameraStatus == .notDetermined ? "Allow" : "Settings") {
                        if permissions.cameraStatus == .notDetermined {
                            Task { _ = await permissions.requestCamera(); onRefreshDevices() }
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
                    Text("Microphone Access").font(.system(size: 11.5)).foregroundColor(.white.opacity(0.9))
                    Spacer()
                    Button(permissions.microphoneStatus == .notDetermined ? "Allow" : "Settings") {
                        if permissions.microphoneStatus == .notDetermined {
                            Task { _ = await permissions.requestMicrophone(); onRefreshDevices() }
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
        .padding(9)
        .background(Color.yellow.opacity(0.10))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.yellow.opacity(0.28), lineWidth: 1))
        .cornerRadius(9)
    }

    private func sectionCard<Content: View>(title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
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
