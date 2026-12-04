import AppKit
import SwiftUI

final class KeystrokeDisplayModel: ObservableObject {
    @Published var text: String = ""
    @Published var isVisible: Bool = false
}

/// Floating Keycastr-style shortcut overlay (captured in recordings).
final class KeystrokeOverlayWindow: NSPanel {
    private let model = KeystrokeDisplayModel()
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var hideWorkItem: DispatchWorkItem?

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 52),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        isFloatingPanel = true
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        sharingType = .readOnly // Captured in the screen recording

        let hosting = NSHostingView(rootView: KeystrokePillView(model: model))
        hosting.frame = NSRect(x: 0, y: 0, width: 320, height: 52)
        contentView = hosting
    }

    func start(on displayID: CGDirectDisplayID?) {
        let screen = NSScreen.screens.first { s in
            guard let id = displayID else { return false }
            let num = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
            return num?.uint32Value == id
        } ?? NSScreen.main ?? NSScreen.screens.first

        if let screen = screen {
            let vf = screen.visibleFrame
            setFrameOrigin(NSPoint(x: vf.midX - 160, y: vf.minY + 92))
        }
        orderFrontRegardless()

        stopMonitors()
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.handleKeyEvent(event)
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.handleKeyEvent(event)
            return event
        }
    }

    func stop() {
        stopMonitors()
        hideWorkItem?.cancel()
        model.isVisible = false
        orderOut(nil)
    }

    private func stopMonitors() {
        if let m = globalMonitor { NSEvent.removeMonitor(m); globalMonitor = nil }
        if let m = localMonitor { NSEvent.removeMonitor(m); localMonitor = nil }
    }

    private func handleKeyEvent(_ event: NSEvent) {
        let mods = event.modifierFlags.intersection([.command, .control, .option, .shift])
        let special = Self.specialKeyName(for: event.keyCode)

        // Show shortcut combos (any ⌘/⌃/⌥ modifier) or notable special keys (Esc, Return, Tab, Delete, Arrows)
        guard !mods.intersection([.command, .control, .option]).isEmpty || special != nil else { return }

        var parts: [String] = []
        if mods.contains(.control) { parts.append("⌃") }
        if mods.contains(.option) { parts.append("⌥") }
        if mods.contains(.shift) { parts.append("⇧") }
        if mods.contains(.command) { parts.append("⌘") }

        if let sp = special {
            parts.append(sp)
        } else if let chars = event.charactersIgnoringModifiers?.uppercased(), !chars.isEmpty {
            parts.append(chars)
        }

        guard !parts.isEmpty else { return }
        let formatted = parts.joined(separator: " ")

        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.model.text = formatted
            self.model.isVisible = true
            self.hideWorkItem?.cancel()
            let work = DispatchWorkItem { [weak self] in
                self?.model.isVisible = false
            }
            self.hideWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
        }
    }

    private static func specialKeyName(for keyCode: UInt16) -> String? {
        switch keyCode {
        case 36: return "↩"
        case 48: return "⇥"
        case 49: return "Space"
        case 51: return "⌫"
        case 53: return "Esc"
        case 123: return "←"
        case 124: return "→"
        case 125: return "↓"
        case 126: return "↑"
        default: return nil
        }
    }
}

private struct KeystrokePillView: View {
    @ObservedObject var model: KeystrokeDisplayModel

    var body: some View {
        ZStack {
            if model.isVisible && !model.text.isEmpty {
                Text(model.text)
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                    .foregroundColor(.white)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 9)
                    .background(
                        Capsule()
                            .fill(Color(red: 0.08, green: 0.08, blue: 0.12).opacity(0.92))
                            .overlay(Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 1.5))
                    )
                    .shadow(color: .black.opacity(0.35), radius: 8, y: 3)
                    .transition(.opacity)
            }
        }
        .frame(width: 320, height: 52)
        .animation(.easeOut(duration: 0.16), value: model.isVisible)
    }
}
