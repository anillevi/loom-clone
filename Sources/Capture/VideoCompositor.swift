import AppKit
import CoreImage
import CoreVideo
import Metal

/// GPU-accelerated CoreImage compositor for:
/// - Auto-Zoom on mouse clicks (Screen Studio style)
/// - Styled gradient canvas with padding, rounded corners, and shadow
/// - Compositing the live camera bubble (for Window capture & Styled Canvas modes)
/// - Rendering Camera-Only mode frames into CVPixelBuffers
final class VideoCompositor: @unchecked Sendable {
    private let ciContext: CIContext = {
        if let device = MTLCreateSystemDefaultDevice() {
            return CIContext(mtlDevice: device, options: [.cacheIntermediates: false])
        }
        return CIContext(options: [.cacheIntermediates: false])
    }()

    private let outputWidth: Int
    private let outputHeight: Int
    private let canvasTheme: CanvasTheme
    private let canvasPadding: CGFloat
    private let autoZoomEnabled: Bool
    private let compositeCamera: Bool
    private let bubbleShape: BubbleShape
    private let bubbleScaleFraction: CGFloat
    private weak var cameraManager: CameraManager?

    private var cachedBackground: CIImage?
    private let zoomLock = NSLock()
    private var lastClickTime: CFTimeInterval = 0
    private var targetFocus = CGPoint(x: 0.5, y: 0.5)
    private var currentFocus = CGPoint(x: 0.5, y: 0.5)
    private var currentZoom: CGFloat = 1.0

    var needsCompositing: Bool {
        canvasTheme != .none || autoZoomEnabled || compositeCamera
    }

    init(
        outputWidth: Int,
        outputHeight: Int,
        canvasTheme: CanvasTheme,
        canvasPadding: CGFloat,
        autoZoomEnabled: Bool,
        compositeCamera: Bool,
        bubbleShape: BubbleShape,
        bubbleSize: BubbleSize,
        cameraManager: CameraManager?
    ) {
        self.outputWidth = outputWidth
        self.outputHeight = outputHeight
        self.canvasTheme = canvasTheme
        self.canvasPadding = canvasPadding
        self.autoZoomEnabled = autoZoomEnabled
        self.compositeCamera = compositeCamera
        self.bubbleShape = bubbleShape
        switch bubbleSize {
        case .small: self.bubbleScaleFraction = 0.14
        case .medium: self.bubbleScaleFraction = 0.19
        case .large: self.bubbleScaleFraction = 0.25
        }
        self.cameraManager = cameraManager
    }

    /// normalizedPoint has (0,0) at bottom-left, (1,1) at top-right.
    func registerClick(normalizedPoint: CGPoint) {
        guard autoZoomEnabled else { return }
        zoomLock.lock()
        lastClickTime = CFAbsoluteTimeGetCurrent()
        targetFocus = CGPoint(
            x: max(0.05, min(0.95, normalizedPoint.x)),
            y: max(0.05, min(0.95, normalizedPoint.y))
        )
        zoomLock.unlock()
    }

    func composeScreenFrame(sourcePixelBuffer: CVPixelBuffer, into pool: CVPixelBufferPool?) -> CVPixelBuffer? {
        var outBuffer: CVPixelBuffer?
        if let pool = pool {
            CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &outBuffer)
        } else {
            CVPixelBufferCreate(
                kCFAllocatorDefault,
                outputWidth,
                outputHeight,
                kCVPixelFormatType_32BGRA,
                [kCVPixelBufferIOSurfacePropertiesKey as String: [:]] as CFDictionary,
                &outBuffer
            )
        }
        guard let dest = outBuffer else { return nil }

        let canvasRect = CGRect(x: 0, y: 0, width: outputWidth, height: outputHeight)
        var screenImage = CIImage(cvPixelBuffer: sourcePixelBuffer)

        // Normalize origin to (0,0)
        if screenImage.extent.origin != .zero {
            screenImage = screenImage.transformed(by: CGAffineTransform(
                translationX: -screenImage.extent.origin.x,
                y: -screenImage.extent.origin.y
            ))
        }

        // 1. Auto-Zoom on Clicks
        if autoZoomEnabled {
            screenImage = applyAutoZoom(to: screenImage)
        }

        // 2. Canvas Styling or Fit-to-Output
        var composed: CIImage
        if canvasTheme != .none {
            let bg = makeGradientBackground(rect: canvasRect)
            let pad = max(16, min(canvasPadding * 2.0, min(canvasRect.width, canvasRect.height) * 0.15))
            let innerRect = canvasRect.insetBy(dx: pad, dy: pad)
            let fitted = fitImage(screenImage, into: innerRect)
            let rounded = roundCorners(of: fitted, radius: 24)
            let shadowed = addDropShadow(to: rounded)
            composed = shadowed.composited(over: bg).cropped(to: canvasRect)
        } else {
            let fitted = fitImage(screenImage, into: canvasRect)
            let blackBG = CIImage(color: CIColor.black).cropped(to: canvasRect)
            composed = fitted.composited(over: blackBG).cropped(to: canvasRect)
        }

        // 3. Optional Camera Bubble overlay
        if compositeCamera, let camImage = cameraManager?.latestCIImage() {
            composed = overlayCamera(camImage, onto: composed, canvasRect: canvasRect)
        }

        ciContext.render(composed, to: dest, bounds: canvasRect, colorSpace: CGColorSpaceCreateDeviceRGB())
        return dest
    }

    func composeCameraOnlyFrame(cameraImage: CIImage, into pool: CVPixelBufferPool?) -> CVPixelBuffer? {
        var outBuffer: CVPixelBuffer?
        if let pool = pool {
            CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &outBuffer)
        } else {
            CVPixelBufferCreate(
                kCFAllocatorDefault,
                outputWidth,
                outputHeight,
                kCVPixelFormatType_32BGRA,
                [kCVPixelBufferIOSurfacePropertiesKey as String: [:]] as CFDictionary,
                &outBuffer
            )
        }
        guard let dest = outBuffer else { return nil }

        let canvasRect = CGRect(x: 0, y: 0, width: outputWidth, height: outputHeight)
        var img = cameraImage
        if img.extent.origin != .zero {
            img = img.transformed(by: CGAffineTransform(translationX: -img.extent.origin.x, y: -img.extent.origin.y))
        }

        let composed: CIImage
        if canvasTheme != .none {
            let bg = makeGradientBackground(rect: canvasRect)
            let pad = max(24, canvasPadding * 1.5)
            let innerRect = canvasRect.insetBy(dx: pad, dy: pad)
            let fitted = fitImage(img, into: innerRect)
            let rounded = roundCorners(of: fitted, radius: 28)
            composed = addDropShadow(to: rounded).composited(over: bg).cropped(to: canvasRect)
        } else {
            composed = fillImage(img, into: canvasRect)
        }

        ciContext.render(composed, to: dest, bounds: canvasRect, colorSpace: CGColorSpaceCreateDeviceRGB())
        return dest
    }

    // MARK: - Effects

    private func applyAutoZoom(to image: CIImage) -> CIImage {
        let now = CFAbsoluteTimeGetCurrent()
        zoomLock.lock()
        let elapsed = now - lastClickTime
        let targetPt = targetFocus
        zoomLock.unlock()

        let maxZoom: CGFloat = 1.55
        let zoomInDur: CFTimeInterval = 0.35
        let holdDur: CFTimeInterval = 1.8
        let zoomOutDur: CFTimeInterval = 0.5

        let targetZoom: CGFloat
        if lastClickTime == 0 || elapsed > (zoomInDur + holdDur + zoomOutDur) {
            targetZoom = 1.0
        } else if elapsed < zoomInDur {
            let t = CGFloat(elapsed / zoomInDur)
            let ease = t * t * (3 - 2 * t)
            targetZoom = 1.0 + (maxZoom - 1.0) * ease
        } else if elapsed < zoomInDur + holdDur {
            targetZoom = maxZoom
        } else {
            let t = CGFloat((elapsed - zoomInDur - holdDur) / zoomOutDur)
            let ease = t * t * (3 - 2 * t)
            targetZoom = maxZoom - (maxZoom - 1.0) * ease
        }

        currentZoom += (targetZoom - currentZoom) * 0.22
        currentFocus.x += (targetPt.x - currentFocus.x) * 0.18
        currentFocus.y += (targetPt.y - currentFocus.y) * 0.18

        guard currentZoom > 1.005 else { return image }

        let ext = image.extent
        let cropW = ext.width / currentZoom
        let cropH = ext.height / currentZoom
        let centerX = ext.width * currentFocus.x
        let centerY = ext.height * currentFocus.y
        let originX = max(0, min(ext.width - cropW, centerX - cropW / 2))
        let originY = max(0, min(ext.height - cropH, centerY - cropH / 2))

        let cropped = image.cropped(to: CGRect(x: originX, y: originY, width: cropW, height: cropH))
        let scaled = cropped
            .transformed(by: CGAffineTransform(translationX: -originX, y: -originY))
            .transformed(by: CGAffineTransform(scaleX: currentZoom, y: currentZoom))
            .cropped(to: ext)
        return scaled
    }

    private func makeGradientBackground(rect: CGRect) -> CIImage {
        if let cached = cachedBackground, cached.extent == rect {
            return cached
        }
        let (c1, c2) = canvasTheme.gradientColors
        let ci1 = CIColor(color: c1) ?? CIColor.black
        let ci2 = CIColor(color: c2) ?? CIColor.black

        guard let grad = CIFilter(name: "CILinearGradient") else {
            return CIImage(color: ci1).cropped(to: rect)
        }
        grad.setValue(CIVector(x: 0, y: rect.height), forKey: "inputPoint0")
        grad.setValue(CIVector(x: rect.width, y: 0), forKey: "inputPoint1")
        grad.setValue(ci1, forKey: "inputColor0")
        grad.setValue(ci2, forKey: "inputColor1")

        let img = (grad.outputImage ?? CIImage(color: ci1)).cropped(to: rect)
        cachedBackground = img
        return img
    }

    private func fitImage(_ image: CIImage, into target: CGRect) -> CIImage {
        let ext = image.extent
        guard ext.width > 0, ext.height > 0 else { return image }
        let scale = min(target.width / ext.width, target.height / ext.height)
        let newW = ext.width * scale
        let newH = ext.height * scale
        let dx = target.minX + (target.width - newW) / 2
        let dy = target.minY + (target.height - newH) / 2
        return image
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            .transformed(by: CGAffineTransform(translationX: dx, y: dy))
    }

    private func fillImage(_ image: CIImage, into target: CGRect) -> CIImage {
        let ext = image.extent
        guard ext.width > 0, ext.height > 0 else { return image }
        let scale = max(target.width / ext.width, target.height / ext.height)
        let newW = ext.width * scale
        let newH = ext.height * scale
        let dx = target.minX + (target.width - newW) / 2
        let dy = target.minY + (target.height - newH) / 2
        return image
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            .transformed(by: CGAffineTransform(translationX: dx, y: dy))
            .cropped(to: target)
    }

    private func roundCorners(of image: CIImage, radius: CGFloat) -> CIImage {
        guard let maskGen = CIFilter(name: "CIRoundedRectangleGenerator") else { return image }
        maskGen.setValue(CIVector(cgRect: image.extent), forKey: "inputExtent")
        maskGen.setValue(radius, forKey: "inputRadius")
        maskGen.setValue(CIColor.white, forKey: "inputColor")
        guard let mask = maskGen.outputImage,
              let blend = CIFilter(name: "CIBlendWithMask") else { return image }
        blend.setValue(image, forKey: kCIInputImageKey)
        blend.setValue(CIImage.empty(), forKey: kCIInputBackgroundImageKey)
        blend.setValue(mask, forKey: kCIInputMaskImageKey)
        return blend.outputImage ?? image
    }

    private func addDropShadow(to image: CIImage) -> CIImage {
        let alphaMask = image.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0.42)
        ])
        let blurredShadow = alphaMask
            .applyingGaussianBlur(sigma: 18)
            .transformed(by: CGAffineTransform(translationX: 0, y: -10))
        return image.composited(over: blurredShadow)
    }

    private func overlayCamera(_ camImage: CIImage, onto base: CIImage, canvasRect: CGRect) -> CIImage {
        let minDim = min(canvasRect.width, canvasRect.height)
        let bubbleW: CGFloat
        let bubbleH: CGFloat
        let cornerRadius: CGFloat

        switch bubbleShape {
        case .circle:
            bubbleW = minDim * bubbleScaleFraction
            bubbleH = bubbleW
            cornerRadius = bubbleW / 2
        case .roundedSquare:
            bubbleW = minDim * bubbleScaleFraction
            bubbleH = bubbleW
            cornerRadius = bubbleW * 0.22
        case .vertical:
            bubbleW = minDim * (bubbleScaleFraction * 0.82)
            bubbleH = bubbleW * 1.35
            cornerRadius = bubbleW * 0.28
        }

        let margin = max(24, minDim * 0.03)
        let bubbleRect = CGRect(x: margin, y: margin, width: bubbleW, height: bubbleH)

        var cam = camImage
        if cam.extent.origin != .zero {
            cam = cam.transformed(by: CGAffineTransform(translationX: -cam.extent.origin.x, y: -cam.extent.origin.y))
        }
        let filled = fillImage(cam, into: bubbleRect)
        let masked = roundCorners(of: filled, radius: cornerRadius)

        // Crisp white ring border behind bubble
        let borderRect = bubbleRect.insetBy(dx: -4, dy: -4)
        var ring: CIImage = masked
        if let ringGen = CIFilter(name: "CIRoundedRectangleGenerator") {
            ringGen.setValue(CIVector(cgRect: borderRect), forKey: "inputExtent")
            ringGen.setValue(cornerRadius + 4, forKey: "inputRadius")
            ringGen.setValue(CIColor(red: 1, green: 1, blue: 1, alpha: 0.92), forKey: "inputColor")
            if let ringImg = ringGen.outputImage {
                ring = masked.composited(over: addDropShadow(to: ringImg))
            }
        }

        return ring.composited(over: base).cropped(to: canvasRect)
    }
}
