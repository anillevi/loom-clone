import AppKit
import SwiftUI

enum AnnotationTool: String, CaseIterable {
    case pen = "Pen"
    case arrow = "Arrow"
}

final class AnnotationPaletteState: ObservableObject {
    @Published var tool: AnnotationTool = .pen
    @Published var colorIndex: Int = 0
    @Published var autoFade: Bool = true

    static let paletteColors: [NSColor] = [
        NSColor(calibratedRed: 0.98, green: 0.28, blue: 0.36, alpha: 1.0), // Coral Red
        NSColor(calibratedRed: 1.00, green: 0.84, blue: 0.22, alpha: 1.0), // Bright Yellow
        NSColor(calibratedRed: 0.20, green: 0.84, blue: 0.96, alpha: 1.0), // Cyan
        NSColor.white
    ]

    var activeNSColor: NSColor {
        Self.paletteColors[max(0, min(Self.paletteColors.count - 1, colorIndex))]
    }
}

/// Live on-screen drawing canvas (captured in the recording) + floating tool palette (excluded from recording).
final class AnnotationOverlayWindow: NSPanel {
    let paletteState = AnnotationPaletteState()
    let palettePanel: NSPanel

    private let canvasView = AnnotationCanvasView()
    private(set) var isDrawingActive = false

    init(onCloseDrawing: @escaping () -> Void) {
        let state = paletteState
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 288, height: 42),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.sharingType = .none // Palette is NOT recorded
        self.palettePanel = panel

        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 100, height: 100),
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
        sharingType = .readOnly // Strokes ARE recorded!

        canvasView.paletteState = state
        contentView = canvasView

        let paletteView = AnnotationPaletteView(
            state: state,
            onClear: { [weak self] in self?.canvasView.clearAll() },
            onDone: onCloseDrawing
        )
        let hosting = NSHostingView(rootView: paletteView)
        hosting.frame = NSRect(x: 0, y: 0, width: 288, height: 42)
        panel.contentView = hosting
    }

    override var canBecomeKey: Bool { isDrawingActive }

    func attach(to displayID: CGDirectDisplayID?, autoFade: Bool) {
        paletteState.autoFade = autoFade
        let screen = NSScreen.screens.first { s in
            guard let id = displayID else { return false }
            let num = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
            return num?.uint32Value == id
        } ?? NSScreen.main ?? NSScreen.screens.first

        guard let screen = screen else { return }
        setFrame(screen.frame, display: true)
        canvasView.frame = NSRect(origin: .zero, size: screen.frame.size)
        orderFrontRegardless()

        let vf = screen.visibleFrame
        palettePanel.setFrameOrigin(NSPoint(x: vf.midX - 144, y: vf.maxY - 64))
    }

    func setDrawingActive(_ active: Bool) {
        isDrawingActive = active
        ignoresMouseEvents = !active
        if active {
            orderFrontRegardless()
            palettePanel.orderFrontRegardless()
        } else {
            palettePanel.orderOut(nil)
        }
    }

    func detach() {
        setDrawingActive(false)
        canvasView.clearAll()
        orderOut(nil)
    }
}

private struct StrokeItem {
    let id = UUID()
    let tool: AnnotationTool
    let color: NSColor
    var points: [NSPoint]
    let createdAt: Date
    var opacity: CGFloat = 1.0
}

private final class AnnotationCanvasView: NSView {
    weak var paletteState: AnnotationPaletteState?

    private var strokes: [StrokeItem] = []
    private var activeStroke: StrokeItem?
    private var fadeTimer: Timer?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    required init?(coder: NSCoder) { fatalError() }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let tool = paletteState?.tool ?? .pen
        let color = paletteState?.activeNSColor ?? .systemRed
        activeStroke = StrokeItem(tool: tool, color: color, points: [pt], createdAt: Date())
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        activeStroke?.points.append(pt)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        if let finished = activeStroke {
            strokes.append(finished)
            activeStroke = nil
            needsDisplay = true
            ensureFadeTimerIfNeeded()
        }
    }

    func clearAll() {
        strokes.removeAll()
        activeStroke = nil
        fadeTimer?.invalidate()
        fadeTimer = nil
        needsDisplay = true
    }

    private func ensureFadeTimerIfNeeded() {
        guard paletteState?.autoFade == true, fadeTimer == nil else { return }
        fadeTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            self?.tickFade()
        }
    }

    private func tickFade() {
        guard paletteState?.autoFade == true else {
            fadeTimer?.invalidate()
            fadeTimer = nil
            return
        }
        let now = Date()
        var updated: [StrokeItem] = []
        for var s in strokes {
            let age = now.timeIntervalSince(s.createdAt)
            if age < 2.8 {
                s.opacity = 1.0
                updated.append(s)
            } else if age < 3.6 {
                s.opacity = CGFloat(1.0 - (age - 2.8) / 0.8)
                updated.append(s)
            }
        }
        strokes = updated
        needsDisplay = true

        if strokes.isEmpty {
            fadeTimer?.invalidate()
            fadeTimer = nil
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        for s in strokes {
            drawStroke(s)
        }
        if let active = activeStroke {
            drawStroke(active)
        }
    }

    private func drawStroke(_ stroke: StrokeItem) {
        guard stroke.points.count >= 2 else { return }
        stroke.color.withAlphaComponent(stroke.opacity).setStroke()

        let path = NSBezierPath()
        path.lineWidth = 4.5
        path.lineCapStyle = .round
        path.lineJoinStyle = .round

        if stroke.tool == .pen {
            path.move(to: stroke.points[0])
            for pt in stroke.points.dropFirst() {
                path.line(to: pt)
            }
            path.stroke()
        } else {
            // Arrow from first point to last point
            let start = stroke.points.first!
            let end = stroke.points.last!
            path.move(to: start)
            path.line(to: end)
            path.stroke()

            let angle = atan2(end.y - start.y, end.x - start.x)
            let headLen: CGFloat = 18
            let spread: CGFloat = .pi / 6
            let p1 = NSPoint(x: end.x - headLen * cos(angle - spread), y: end.y - headLen * sin(angle - spread))
            let p2 = NSPoint(x: end.x - headLen * cos(angle + spread), y: end.y - headLen * sin(angle + spread))

            let head = NSBezierPath()
            head.lineWidth = 4.5
            head.lineCapStyle = .round
            head.move(to: p1)
            head.line(to: end)
            head.line(to: p2)
            head.stroke()
        }
    }
}

private struct AnnotationPaletteView: View {
    @ObservedObject var state: AnnotationPaletteState
    let onClear: () -> Void
    let onDone: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button(action: { state.tool = .pen }) {
                Image(systemName: "pencil.tip")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(state.tool == .pen ? .white : .white.opacity(0.55))
                    .frame(width: 26, height: 26)
                    .background(state.tool == .pen ? Color(red: 0.42, green: 0.34, blue: 0.96) : Color.white.opacity(0.08))
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Freehand Pen")

            Button(action: { state.tool = .arrow }) {
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(state.tool == .arrow ? .white : .white.opacity(0.55))
                    .frame(width: 26, height: 26)
                    .background(state.tool == .arrow ? Color(red: 0.42, green: 0.34, blue: 0.96) : Color.white.opacity(0.08))
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Arrow Tool")

            Divider().frame(height: 16).background(Color.white.opacity(0.18))

            ForEach(0..<AnnotationPaletteState.paletteColors.count, id: \.self) { idx in
                Button(action: { state.colorIndex = idx }) {
                    Circle()
                        .fill(Color(AnnotationPaletteState.paletteColors[idx]))
                        .frame(width: 16, height: 16)
                        .overlay(
                            Circle()
                                .strokeBorder(Color.white, lineWidth: state.colorIndex == idx ? 2.5 : 0)
                        )
                }
                .buttonStyle(.plain)
            }

            Divider().frame(height: 16).background(Color.white.opacity(0.18))

            Button(action: onClear) {
                Image(systemName: "eraser.fill")
                    .font(.system(size: 11.5))
                    .foregroundColor(.white.opacity(0.85))
                    .frame(width: 24, height: 24)
                    .background(Color.white.opacity(0.08))
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Clear Drawings")

            Button("Done") { onDone() }
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(.white)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Color.white.opacity(0.16))
                .clipShape(Capsule())
                .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .frame(width: 288, height: 42)
        .background(
            Capsule()
                .fill(Color(red: 0.10, green: 0.10, blue: 0.15).opacity(0.95))
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 1))
        )
    }
}
