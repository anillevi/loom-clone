import AppKit
import SwiftUI

final class ControlDockState: ObservableObject {
    @Published var elapsedSeconds: TimeInterval = 0
    @Published var isPaused: Bool = false
    @Published var isSaving: Bool = false
    @Published var cameraEnabled: Bool = true
    @Published var bubbleSize: BubbleSize = .medium
    @Published var micAvailableInSession: Bool = true
    @Published var isMicMuted: Bool = false
}

final class ControlDockWindow: NSPanel {
    let dockState = ControlDockState()

    init(
        onStop: @escaping () -> Void,
        onTogglePause: @escaping () -> Void,
        onToggleCamera: @escaping () -> Void,
        onCycleBubbleSize: @escaping () -> Void,
        onToggleMicMute: @escaping () -> Void,
        onDiscard: @escaping () -> Void
    ) {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 392, height: 52),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        isFloatingPanel = true
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovableByWindowBackground = true
        hidesOnDeactivate = false
        sharingType = .none

        let view = ControlDockView(
            state: dockState,
            onStop: onStop,
            onTogglePause: onTogglePause,
            onToggleCamera: onToggleCamera,
            onCycleBubbleSize: onCycleBubbleSize,
            onToggleMicMute: onToggleMicMute,
            onDiscard: onDiscard
        )
        let hosting = NSHostingView(rootView: view)
        hosting.frame = NSRect(x: 0, y: 0, width: 392, height: 52)
        contentView = hosting
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func placeBottomCenter(on displayID: CGDirectDisplayID?) {
        let screen = NSScreen.screens.first { s in
            guard let id = displayID else { return false }
            let num = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
            return num?.uint32Value == id
        } ?? NSScreen.main ?? NSScreen.screens.first

        guard let screen = screen else { return }
        let vf = screen.visibleFrame
        let x = vf.midX - frame.width / 2
        let y = vf.minY + 24
        setFrameOrigin(NSPoint(x: x, y: y))
    }
}

private struct ControlDockView: View {
    @ObservedObject var state: ControlDockState

    let onStop: () -> Void
    let onTogglePause: () -> Void
    let onToggleCamera: () -> Void
    let onCycleBubbleSize: () -> Void
    let onToggleMicMute: () -> Void
    let onDiscard: () -> Void

    private var formattedTime: String {
        let total = max(0, Int(state.elapsedSeconds))
        let mins = total / 60
        let secs = total % 60
        return String(format: "%02d:%02d", mins, secs)
    }

    var body: some View {
        HStack(spacing: 10) {
            // Stop button + Timer
            Button(action: onStop) {
                HStack(spacing: 7) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(Color.white)
                            .frame(width: 10, height: 10)
                    }
                    .frame(width: 22, height: 22)
                    .background(Color(red: 0.94, green: 0.25, blue: 0.30))
                    .clipShape(Circle())

                    Text(state.isSaving ? "Saving…" : formattedTime)
                        .font(.system(size: 13, weight: .semibold, design: .monospaced))
                        .foregroundColor(.white)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.white.opacity(0.10))
                .clipShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(state.isSaving)
            .help("Stop & Save MP4 to Desktop")

            Divider()
                .frame(height: 20)
                .background(Color.white.opacity(0.18))

            // Pause / Resume
            DockIconButton(
                systemName: state.isPaused ? "play.fill" : "pause.fill",
                tint: state.isPaused ? .yellow : .white,
                tooltip: state.isPaused ? "Resume Recording" : "Pause Recording",
                action: onTogglePause
            )
            .disabled(state.isSaving)

            // Camera Bubble Toggle
            DockIconButton(
                systemName: state.cameraEnabled ? "video.fill" : "video.slash.fill",
                tint: state.cameraEnabled ? .white : .white.opacity(0.45),
                tooltip: state.cameraEnabled ? "Hide Camera Bubble" : "Show Camera Bubble",
                action: onToggleCamera
            )

            // Bubble Size Cycle
            if state.cameraEnabled {
                Button(action: onCycleBubbleSize) {
                    Text(state.bubbleSize.rawValue)
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .foregroundColor(.white)
                        .frame(width: 28, height: 28)
                        .background(Color.white.opacity(0.12))
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Cycle Camera Bubble Size (S / M / L)")
            }

            // Mic Mute Toggle (when mic is part of recording)
            if state.micAvailableInSession {
                DockIconButton(
                    systemName: state.isMicMuted ? "mic.slash.fill" : "mic.fill",
                    tint: state.isMicMuted ? Color(red: 1.0, green: 0.42, blue: 0.42) : .white,
                    tooltip: state.isMicMuted ? "Unmute Microphone" : "Mute Microphone",
                    action: onToggleMicMute
                )
            }

            // Discard Recording
            DockIconButton(
                systemName: "trash",
                tint: .white.opacity(0.7),
                tooltip: "Discard Recording",
                action: onDiscard
            )
            .disabled(state.isSaving)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(height: 52)
        .background(
            Capsule()
                .fill(Color(red: 0.10, green: 0.10, blue: 0.14).opacity(0.95))
                .overlay(
                    Capsule()
                        .strokeBorder(Color.white.opacity(0.15), lineWidth: 1)
                )
        )
    }
}

private struct DockIconButton: View {
    let systemName: String
    let tint: Color
    let tooltip: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(tint)
                .frame(width: 30, height: 30)
                .background(Color.white.opacity(0.08))
                .clipShape(Circle())
        }
        .buttonStyle(.plain)
        .help(tooltip)
    }
}
