import AppKit
import AVFoundation
import QuartzCore

final class CameraBubbleWindow: NSPanel {
    private let padding: CGFloat = 18
    private let bubbleHostView = NSView()
    private let shadowLayer = CALayer()
    private let borderLayer = CAShapeLayer()
    private let videoClipLayer = CALayer()
    private weak var previewLayer: AVCaptureVideoPreviewLayer?
    private var currentDiameter: CGFloat

    init(previewLayer: AVCaptureVideoPreviewLayer, diameter: CGFloat) {
        self.previewLayer = previewLayer
        self.currentDiameter = diameter

        let total = diameter + padding * 2
        super.init(
            contentRect: NSRect(x: 80, y: 80, width: total, height: total),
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

        setupLayers(previewLayer: previewLayer)
        layoutLayers(diameter: diameter)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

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

    func updateDiameter(_ newDiameter: CGFloat, animated: Bool = true) {
        guard abs(newDiameter - currentDiameter) > 0.5 else { return }
        let oldCenter = NSPoint(x: frame.midX, y: frame.midY)
        currentDiameter = newDiameter
        let total = newDiameter + padding * 2

        let targetFrame = NSRect(
            x: oldCenter.x - total / 2,
            y: oldCenter.y - total / 2,
            width: total,
            height: total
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
        layoutLayers(diameter: newDiameter)
    }

    private func setupLayers(previewLayer: AVCaptureVideoPreviewLayer) {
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

        previewLayer.videoGravity = .resizeAspectFill
        videoClipLayer.addSublayer(previewLayer)

        borderLayer.fillColor = NSColor.clear.cgColor
        borderLayer.strokeColor = NSColor.white.withAlphaComponent(0.92).cgColor
        borderLayer.lineWidth = 3.0
        root.addSublayer(borderLayer)
    }

    private func layoutLayers(diameter: CGFloat) {
        let total = diameter + padding * 2
        let circleRect = CGRect(x: padding, y: padding, width: diameter, height: diameter)
        let circlePath = CGPath(ellipseIn: circleRect, transform: nil)

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        bubbleHostView.frame = NSRect(x: 0, y: 0, width: total, height: total)

        shadowLayer.frame = circleRect
        shadowLayer.cornerRadius = diameter / 2
        shadowLayer.shadowPath = CGPath(ellipseIn: CGRect(origin: .zero, size: circleRect.size), transform: nil)

        videoClipLayer.frame = circleRect
        videoClipLayer.cornerRadius = diameter / 2

        previewLayer?.frame = videoClipLayer.bounds

        borderLayer.frame = CGRect(x: 0, y: 0, width: total, height: total)
        borderLayer.path = circlePath

        CATransaction.commit()
    }
}
