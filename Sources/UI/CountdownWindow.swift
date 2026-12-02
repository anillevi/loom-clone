import AppKit
import SwiftUI

final class CountdownModel: ObservableObject {
    @Published var value: Int = 3
}

final class CountdownWindow: NSPanel {
    private let model = CountdownModel()

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 176, height: 176),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        isFloatingPanel = true
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        ignoresMouseEvents = true
        sharingType = .none

        let hosting = NSHostingView(rootView: CountdownOverlayView(model: model))
        hosting.frame = NSRect(x: 0, y: 0, width: 176, height: 176)
        contentView = hosting
    }

    func show(count: Int, on displayID: CGDirectDisplayID?) {
        model.value = count
        let screen = NSScreen.screens.first { s in
            guard let id = displayID else { return false }
            let num = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
            return num?.uint32Value == id
        } ?? NSScreen.main ?? NSScreen.screens.first

        if let screen = screen {
            let vf = screen.visibleFrame
            let origin = NSPoint(x: vf.midX - 88, y: vf.midY - 88)
            setFrameOrigin(origin)
        }
        orderFrontRegardless()
    }
}

private struct CountdownOverlayView: View {
    @ObservedObject var model: CountdownModel

    var body: some View {
        ZStack {
            Circle()
                .fill(
                    LinearGradient(
                        colors: [Color(red: 0.14, green: 0.13, blue: 0.24).opacity(0.92),
                                 Color(red: 0.28, green: 0.16, blue: 0.48).opacity(0.92)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(
                    Circle()
                        .strokeBorder(Color.white.opacity(0.28), lineWidth: 2.5)
                )

            VStack(spacing: 4) {
                Text("\(model.value)")
                    .font(.system(size: 72, weight: .bold, design: .rounded))
                    .foregroundColor(.white)
                    .contentTransition(.numericText())
                Text("Get ready")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.white.opacity(0.75))
            }
        }
        .frame(width: 164, height: 164)
        .padding(6)
    }
}
