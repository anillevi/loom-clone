import AppKit

/// Fullscreen interactive overlay for dragging a custom recording region
/// with optional aspect ratio locking (Free, 16:9, 9:16, 1:1).
final class RegionSelectorWindow: NSPanel {
    private var selectionView: RegionSelectionView?

    init(screen: NSScreen, aspectPreset: AspectPreset, onSelect: @escaping (CGRect?) -> Void) {
        super.init(
            contentRect: screen.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )

        level = .screenSaver
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        sharingType = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let view = RegionSelectionView(frame: NSRect(origin: .zero, size: screen.frame.size), aspectPreset: aspectPreset) { [weak self] rectInView in
            self?.orderOut(nil)
            guard let r = rectInView, r.width >= 60, r.height >= 60 else {
                onSelect(nil)
                return
            }
            // Convert AppKit bottom-left coordinates to ScreenCaptureKit top-left display-local coordinates
            let displayHeight = screen.frame.height
            let scRect = CGRect(
                x: r.origin.x.rounded(),
                y: (displayHeight - r.maxY).rounded(),
                width: r.width.rounded(),
                height: r.height.rounded()
            )
            onSelect(scRect)
        }
        selectionView = view
        contentView = view
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Escape
            orderOut(nil)
            selectionView?.cancel()
        }
    }
}

private final class RegionSelectionView: NSView {
    private let aspectPreset: AspectPreset
    private let onComplete: (CGRect?) -> Void
    private var dragStart: NSPoint?
    private var currentRect: CGRect?

    init(frame: NSRect, aspectPreset: AspectPreset, onComplete: @escaping (CGRect?) -> Void) {
        self.aspectPreset = aspectPreset
        self.onComplete = onComplete
        super.init(frame: frame)
    }

    required init?(coder: NSCoder) { fatalError() }

    func cancel() {
        onComplete(nil)
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }

    override func mouseDown(with event: NSEvent) {
        dragStart = convert(event.locationInWindow, from: nil)
        currentRect = nil
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = dragStart else { return }
        let pt = convert(event.locationInWindow, from: nil)
        let dx = pt.x - start.x
        var dy = pt.y - start.y

        if let ratio = aspectPreset.ratio {
            let absW = abs(dx)
            let absH = absW / ratio
            dy = dy >= 0 ? absH : -absH
        }

        let x = min(start.x, start.x + dx)
        let y = min(start.y, start.y + dy)
        let rect = CGRect(x: x, y: y, width: abs(dx), height: abs(dy)).intersection(bounds)
        currentRect = rect
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        let finalRect = currentRect
        dragStart = nil
        onComplete(finalRect)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.45).setFill()
        bounds.fill()

        // Instructions banner
        let bannerText = "Drag to select recording area (\(aspectPreset.rawValue)) · Press Esc to cancel"
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 14, weight: .semibold),
            .foregroundColor: NSColor.white
        ]
        let strSize = (bannerText as NSString).size(withAttributes: attrs)
        let pillRect = CGRect(
            x: bounds.midX - (strSize.width + 32) / 2,
            y: bounds.maxY - 82,
            width: strSize.width + 32,
            height: 36
        )
        NSColor(calibratedRed: 0.10, green: 0.10, blue: 0.15, alpha: 0.92).setFill()
        NSBezierPath(roundedRect: pillRect, xRadius: 18, yRadius: 18).fill()
        (bannerText as NSString).draw(
            at: NSPoint(x: pillRect.minX + 16, y: pillRect.minY + (pillRect.height - strSize.height) / 2),
            withAttributes: attrs
        )

        guard let sel = currentRect, sel.width > 2, sel.height > 2 else { return }

        // Clear selected region
        NSColor.clear.setFill()
        sel.fill(using: .copy)

        // Bright selection border
        NSColor(calibratedRed: 0.45, green: 0.36, blue: 1.0, alpha: 1.0).setStroke()
        let border = NSBezierPath(rect: sel)
        border.lineWidth = 2.5
        border.stroke()

        // Dimension badge
        let dimStr = "\(Int(sel.width)) × \(Int(sel.height))"
        let dimAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: NSColor.white
        ]
        let dimSize = (dimStr as NSString).size(withAttributes: dimAttrs)
        let badge = CGRect(
            x: sel.midX - (dimSize.width + 18) / 2,
            y: max(12, sel.minY - 30),
            width: dimSize.width + 18,
            height: 24
        )
        NSColor(calibratedRed: 0.12, green: 0.12, blue: 0.18, alpha: 0.92).setFill()
        NSBezierPath(roundedRect: badge, xRadius: 6, yRadius: 6).fill()
        (dimStr as NSString).draw(
            at: NSPoint(x: badge.minX + 9, y: badge.minY + 4),
            withAttributes: dimAttrs
        )
    }
}
