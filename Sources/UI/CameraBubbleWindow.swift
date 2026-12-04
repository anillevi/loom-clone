import AppKit
import QuartzCore

final class CameraBubbleWindow: NSPanel {
    private let padding: CGFloat = 18
    private let bubbleHostView = NSView()
    private let shadowLayer = CALayer()
    private let borderLayer = CAShapeLayer()
    private let videoClipLayer = CALayer()
    private let imageLayer = CALayer()

    private var currentDiameter: CGFloat
    private var currentShape: BubbleShape = .circle
    private var moveObserver: NSObjectProtocol?
    private var isSnapping = false

    init(diameter: CGFloat, shape: BubbleShape = .circle) {
        self.currentDiameter = diameter
        self.currentShape = shape

        let size = Self.contentSize(diameter: diameter, shape: shape)
        super.init(
            contentRect: NSRect(x: 80, y: 80, width: size.width + 36, height: size.height + 36),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovableByWindowBackground = true
        hidesOnDeactivate = false
        sharingType = .readOnly

        setupLayers()
        layoutLayers()

        moveObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didMoveNotification,
            object: self,
            queue: .main
        ) { [weak self] _ in
            self?.savePosition()
        }
    }

    deinit {
        if let obs = moveObserver {
            NotificationCenter.default.removeObserver(obs)
        }
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    override func mouseUp(with event: NSEvent) {
        super.mouseUp(with: event)
        snapToNearestCornerIfClose()
    }

    func updateFrame(cgImage: CGImage) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            self.imageLayer.contents = cgImage
            CATransaction.commit()
        }
    }

    func restoreOrPlaceDefault(on displayID: CGDirectDisplayID?) {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: "bubbleOriginX") != nil,
           defaults.object(forKey: "bubbleOriginY") != nil {
            let pt = NSPoint(
                x: defaults.double(forKey: "bubbleOriginX"),
                y: defaults.double(forKey: "bubbleOriginY")
            )
            // Ensure saved point is visible on at least one connected screen
            let onScreen = NSScreen.screens.contains { $0.visibleFrame.insetBy(dx: -80, dy: -80).contains(pt) }
            if onScreen {
                setFrameOrigin(pt)
                return
            }
        }
        placeDefault(on: displayID)
    }

    func placeDefault(on displayID: CGDirectDisplayID?) {
        let targetScreen = NSScreen.screens.first { screen in
            guard let id = displayID else { return false }
            let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
            return num?.uint32Value == id
        } ?? NSScreen.main ?? NSScreen.screens.first

        guard let screen = targetScreen else { return }
        let visible = screen.visibleFrame
        let x = visible.minX + 28 - padding
        let y = visible.minY + 28 - padding
        setFrameOrigin(NSPoint(x: x, y: y))
    }

    func updateAppearance(diameter: CGFloat, shape: BubbleShape, animated: Bool = true) {
        guard abs(diameter - currentDiameter) > 0.5 || shape != currentShape else { return }
        let oldCenter = NSPoint(x: frame.midX, y: frame.midY)
        currentDiameter = diameter
        currentShape = shape

        let sz = Self.contentSize(diameter: diameter, shape: shape)
        let totalW = sz.width + padding * 2
        let totalH = sz.height + padding * 2
        let targetFrame = NSRect(
            x: oldCenter.x - totalW / 2,
            y: oldCenter.y - totalH / 2,
            width: totalW,
            height: totalH
        )

        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.2
                ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                self.animator().setFrame(targetFrame, display: true)
            }
        } else {
            setFrame(targetFrame, display: true)
        }
        layoutLayers()
    }

    private func snapToNearestCornerIfClose() {
        guard !isSnapping, let screen = self.screen ?? NSScreen.main else { return }
        let vf = screen.visibleFrame
        let margin: CGFloat = 24
        let snapThreshold: CGFloat = 44

        let minX = vf.minX + margin - padding
        let maxX = vf.maxX - margin - frame.width + padding
        let minY = vf.minY + margin - padding
        let maxY = vf.maxY - margin - frame.height + padding

        var targetX = frame.origin.x
        var targetY = frame.origin.y
        var snapped = false

        if abs(frame.origin.x - minX) < snapThreshold { targetX = minX; snapped = true }
        else if abs(frame.origin.x - maxX) < snapThreshold { targetX = maxX; snapped = true }

        if abs(frame.origin.y - minY) < snapThreshold { targetY = minY; snapped = true }
        else if abs(frame.origin.y - maxY) < snapThreshold { targetY = maxY; snapped = true }

        guard snapped else {
            savePosition()
            return
        }

        isSnapping = true
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.16
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            self.animator().setFrameOrigin(NSPoint(x: targetX, y: targetY))
        }, completionHandler: { [weak self] in
            self?.isSnapping = false
            self?.savePosition()
        })
    }

    private func savePosition() {
        UserDefaults.standard.set(Double(frame.origin.x), forKey: "bubbleOriginX")
        UserDefaults.standard.set(Double(frame.origin.y), forKey: "bubbleOriginY")
    }

    private static func contentSize(diameter: CGFloat, shape: BubbleShape) -> CGSize {
        switch shape {
        case .circle, .roundedSquare:
            return CGSize(width: diameter, height: diameter)
        case .vertical:
            return CGSize(width: diameter * 0.82, height: diameter * 1.28)
        }
    }

    private func cornerRadius(for size: CGSize) -> CGFloat {
        switch currentShape {
        case .circle: return min(size.width, size.height) / 2
        case .roundedSquare: return min(size.width, size.height) * 0.22
        case .vertical: return min(size.width, size.height) * 0.26
        }
    }

    private func setupLayers() {
        bubbleHostView.wantsLayer = true
        bubbleHostView.layer?.backgroundColor = NSColor.clear.cgColor
        contentView = bubbleHostView

        guard let root = bubbleHostView.layer else { return }

        shadowLayer.backgroundColor = NSColor(calibratedWhite: 0.08, alpha: 1.0).cgColor
        shadowLayer.shadowColor = NSColor.black.cgColor
        shadowLayer.shadowOpacity = 0.45
        shadowLayer.shadowRadius = 12
        shadowLayer.shadowOffset = CGSize(width: 0, height: -4)
        root.addSublayer(shadowLayer)

        videoClipLayer.masksToBounds = true
        videoClipLayer.backgroundColor = NSColor(calibratedWhite: 0.12, alpha: 1.0).cgColor
        root.addSublayer(videoClipLayer)

        imageLayer.contentsGravity = .resizeAspectFill
        videoClipLayer.addSublayer(imageLayer)

        borderLayer.fillColor = NSColor.clear.cgColor
        borderLayer.strokeColor = NSColor.white.withAlphaComponent(0.92).cgColor
        borderLayer.lineWidth = 3.0
        root.addSublayer(borderLayer)
    }

    private func layoutLayers() {
        let sz = Self.contentSize(diameter: currentDiameter, shape: currentShape)
        let totalW = sz.width + padding * 2
        let totalH = sz.height + padding * 2
        let shapeRect = CGRect(x: padding, y: padding, width: sz.width, height: sz.height)
        let radius = cornerRadius(for: sz)
        let shapePath = CGPath(roundedRect: shapeRect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        let localPath = CGPath(roundedRect: CGRect(origin: .zero, size: sz), cornerWidth: radius, cornerHeight: radius, transform: nil)

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        bubbleHostView.frame = NSRect(x: 0, y: 0, width: totalW, height: totalH)

        shadowLayer.frame = shapeRect
        shadowLayer.cornerRadius = radius
        shadowLayer.shadowPath = localPath

        videoClipLayer.frame = shapeRect
        videoClipLayer.cornerRadius = radius

        imageLayer.frame = videoClipLayer.bounds

        borderLayer.frame = CGRect(x: 0, y: 0, width: totalW, height: totalH)
        borderLayer.path = shapePath

        CATransaction.commit()
    }
}
