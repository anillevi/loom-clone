import AppKit
import QuartzCore

/// Fullscreen transparent, click-through overlay that renders:
/// - Animated mouse click highlight ripples (left = indigo, right = coral)
/// - Optional subtle cursor spotlight halo
/// - Forwards normalized click positions for Auto-Zoom
final class PresentationOverlayWindow: NSPanel {
    private let overlayView = PresentationOverlayView()
    private var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?
    private var displayFrame: CGRect = .zero

    var clickHighlightEnabled: Bool = true
    var cursorHaloEnabled: Bool = false {
        didSet { overlayView.haloEnabled = cursorHaloEnabled }
    }
    var onNormalizedClick: ((CGPoint) -> Void)?

    init() {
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
        sharingType = .readOnly // Captured in the screen recording!

        contentView = overlayView
    }

    func start(on displayID: CGDirectDisplayID?) {
        let screen = NSScreen.screens.first { s in
            guard let id = displayID else { return false }
            let num = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
            return num?.uint32Value == id
        } ?? NSScreen.main ?? NSScreen.screens.first

        guard let screen = screen else { return }
        displayFrame = screen.frame
        setFrame(screen.frame, display: true)
        overlayView.frame = NSRect(origin: .zero, size: screen.frame.size)
        overlayView.haloEnabled = cursorHaloEnabled
        orderFrontRegardless()

        stopMonitors()
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .mouseMoved, .leftMouseDragged]
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
            self?.handleMouseEvent(event)
        }
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            self?.handleMouseEvent(event)
            return event
        }
    }

    func stop() {
        stopMonitors()
        overlayView.clearAll()
        orderOut(nil)
    }

    private func stopMonitors() {
        if let m = globalMouseMonitor { NSEvent.removeMonitor(m); globalMouseMonitor = nil }
        if let m = localMouseMonitor { NSEvent.removeMonitor(m); localMouseMonitor = nil }
    }

    private func handleMouseEvent(_ event: NSEvent) {
        let mouseLoc = NSEvent.mouseLocation
        guard displayFrame.contains(mouseLoc) else { return }

        let localPt = NSPoint(x: mouseLoc.x - displayFrame.origin.x, y: mouseLoc.y - displayFrame.origin.y)

        if event.type == .mouseMoved || event.type == .leftMouseDragged {
            if cursorHaloEnabled {
                overlayView.updateCursor(point: localPt)
            }
            return
        }

        if event.type == .leftMouseDown || event.type == .rightMouseDown {
            let isRight = (event.type == .rightMouseDown)
            if clickHighlightEnabled {
                overlayView.spawnRipple(at: localPt, isRightClick: isRight)
            }
            let norm = CGPoint(
                x: localPt.x / max(1, displayFrame.width),
                y: localPt.y / max(1, displayFrame.height)
            )
            onNormalizedClick?(norm)
        }
    }
}

private final class PresentationOverlayView: NSView {
    private let haloLayer = CAShapeLayer()

    var haloEnabled: Bool = false {
        didSet {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            haloLayer.isHidden = !haloEnabled
            CATransaction.commit()
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        let haloSize: CGFloat = 44
        haloLayer.bounds = CGRect(x: 0, y: 0, width: haloSize, height: haloSize)
        haloLayer.path = CGPath(ellipseIn: haloLayer.bounds, transform: nil)
        haloLayer.fillColor = NSColor(calibratedRed: 1.0, green: 0.86, blue: 0.28, alpha: 0.24).cgColor
        haloLayer.strokeColor = NSColor(calibratedRed: 1.0, green: 0.86, blue: 0.28, alpha: 0.65).cgColor
        haloLayer.lineWidth = 2.0
        haloLayer.isHidden = true
        layer?.addSublayer(haloLayer)
    }

    required init?(coder: NSCoder) { fatalError() }

    func updateCursor(point: NSPoint) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        haloLayer.position = point
        CATransaction.commit()
    }

    func spawnRipple(at point: NSPoint, isRightClick: Bool) {
        guard let root = layer else { return }

        let ripple = CAShapeLayer()
        let baseSize: CGFloat = 20
        ripple.bounds = CGRect(x: 0, y: 0, width: baseSize, height: baseSize)
        ripple.position = point
        ripple.path = CGPath(ellipseIn: ripple.bounds, transform: nil)
        let color = isRightClick
            ? NSColor(calibratedRed: 0.96, green: 0.34, blue: 0.44, alpha: 1.0)
            : NSColor(calibratedRed: 0.44, green: 0.38, blue: 1.0, alpha: 1.0)
        ripple.fillColor = color.withAlphaComponent(0.28).cgColor
        ripple.strokeColor = color.withAlphaComponent(0.95).cgColor
        ripple.lineWidth = 2.5
        root.addSublayer(ripple)

        let scaleAnim = CABasicAnimation(keyPath: "transform.scale")
        scaleAnim.fromValue = 0.5
        scaleAnim.toValue = 2.9

        let fadeAnim = CABasicAnimation(keyPath: "opacity")
        fadeAnim.fromValue = 1.0
        fadeAnim.toValue = 0.0

        let group = CAAnimationGroup()
        group.animations = [scaleAnim, fadeAnim]
        group.duration = 0.42
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        group.isRemovedOnCompletion = false
        group.fillMode = .forwards

        CATransaction.begin()
        CATransaction.setCompletionBlock {
            ripple.removeFromSuperlayer()
        }
        ripple.add(group, forKey: "ripple")
        CATransaction.commit()
    }

    func clearAll() {
        haloLayer.isHidden = true
        layer?.sublayers?.filter { $0 !== haloLayer }.forEach { $0.removeFromSuperlayer() }
    }
}
