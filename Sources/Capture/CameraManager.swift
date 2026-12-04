import AppKit
import AVFoundation
import CoreImage
import CoreMedia
import Metal
import Vision

final class CameraManager: NSObject, ObservableObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    @Published private(set) var isRunning = false
    @Published private(set) var errorMessage: String?

    let session = AVCaptureSession()
    private let videoOutput = AVCaptureVideoDataOutput()
    private let sessionQueue = DispatchQueue(label: "com.anillevi.loomclone.camera", qos: .userInteractive)
    private let frameLock = NSLock()

    private var currentDeviceID: String?
    private var isMirrored: Bool = true
    private var backgroundBlurEnabled: Bool = false

    private let ciContext: CIContext = {
        if let device = MTLCreateSystemDefaultDevice() {
            return CIContext(mtlDevice: device, options: [.cacheIntermediates: false])
        }
        return CIContext(options: [.cacheIntermediates: false])
    }()

    private lazy var segmentationRequest: VNGeneratePersonSegmentationRequest = {
        let req = VNGeneratePersonSegmentationRequest()
        req.qualityLevel = .balanced
        req.outputPixelFormat = kCVPixelFormatType_OneComponent8
        return req
    }()

    private var _latestCIImage: CIImage?
    private var _previewHandler: ((CGImage) -> Void)?
    private var _recordingHandler: ((CIImage, CMTime) -> Void)?

    override init() {
        super.init()
        videoOutput.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ]
        videoOutput.alwaysDiscardsLateVideoFrames = true
        videoOutput.setSampleBufferDelegate(self, queue: sessionQueue)
    }

    func setPreviewHandler(_ handler: ((CGImage) -> Void)?) {
        frameLock.lock()
        _previewHandler = handler
        frameLock.unlock()
    }

    func setRecordingHandler(_ handler: ((CIImage, CMTime) -> Void)?) {
        frameLock.lock()
        _recordingHandler = handler
        frameLock.unlock()
    }

    func latestCIImage() -> CIImage? {
        frameLock.lock()
        let img = _latestCIImage
        frameLock.unlock()
        return img
    }

    func start(device: AVCaptureDevice?, mirrored: Bool, backgroundBlur: Bool) {
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            self.isMirrored = mirrored
            self.backgroundBlurEnabled = backgroundBlur

            guard let device = device else {
                DispatchQueue.main.async {
                    self.errorMessage = "No camera found"
                    self.isRunning = false
                }
                return
            }

            let targetID = device.uniqueID
            if self.currentDeviceID != targetID || self.session.inputs.isEmpty {
                self.session.beginConfiguration()
                self.session.sessionPreset = .hd1280x720

                for input in self.session.inputs {
                    self.session.removeInput(input)
                }
                for output in self.session.outputs {
                    self.session.removeOutput(output)
                }

                do {
                    let input = try AVCaptureDeviceInput(device: device)
                    if self.session.canAddInput(input) {
                        self.session.addInput(input)
                    }
                    if self.session.canAddOutput(self.videoOutput) {
                        self.session.addOutput(self.videoOutput)
                    }
                    self.currentDeviceID = targetID
                    DispatchQueue.main.async { self.errorMessage = nil }
                } catch {
                    DispatchQueue.main.async { self.errorMessage = error.localizedDescription }
                    self.session.commitConfiguration()
                    return
                }
                self.session.commitConfiguration()
            }

            if !self.session.isRunning {
                self.session.startRunning()
            }

            DispatchQueue.main.async {
                self.isRunning = self.session.isRunning
            }
        }
    }

    func stop() {
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            if self.session.isRunning {
                self.session.stopRunning()
            }
            self.frameLock.lock()
            self._latestCIImage = nil
            self.frameLock.unlock()
            DispatchQueue.main.async {
                self.isRunning = false
            }
        }
    }

    func setMirrored(_ mirrored: Bool) {
        sessionQueue.async { [weak self] in
            self?.isMirrored = mirrored
        }
    }

    func setBackgroundBlur(_ enabled: Bool) {
        sessionQueue.async { [weak self] in
            self?.backgroundBlurEnabled = enabled
        }
    }

    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)

        var image = CIImage(cvPixelBuffer: pixelBuffer)
        if isMirrored {
            image = image.oriented(.upMirrored)
        }

        if backgroundBlurEnabled {
            image = applyBackgroundBlur(to: image, sourceBuffer: pixelBuffer, mirrored: isMirrored)
        }

        frameLock.lock()
        _latestCIImage = image
        let previewCB = _previewHandler
        let recCB = _recordingHandler
        frameLock.unlock()

        if let recCB = recCB {
            recCB(image, pts)
        }

        if let previewCB = previewCB,
           let cgImage = ciContext.createCGImage(image, from: image.extent) {
            previewCB(cgImage)
        }
    }

    private func applyBackgroundBlur(to foreground: CIImage, sourceBuffer: CVPixelBuffer, mirrored: Bool) -> CIImage {
        let handler = VNImageRequestHandler(cvPixelBuffer: sourceBuffer, orientation: mirrored ? .upMirrored : .up)
        do {
            try handler.perform([segmentationRequest])
            guard let maskBuffer = segmentationRequest.results?.first?.pixelBuffer else {
                return foreground
            }

            var maskImage = CIImage(cvPixelBuffer: maskBuffer)
            let scaleX = foreground.extent.width / maskImage.extent.width
            let scaleY = foreground.extent.height / maskImage.extent.height
            maskImage = maskImage
                .transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))
                .clampedToExtent()
                .applyingGaussianBlur(sigma: 2.0)
                .cropped(to: foreground.extent)

            let blurredBG = foreground
                .clampedToExtent()
                .applyingGaussianBlur(sigma: 16.0)
                .cropped(to: foreground.extent)

            if let blend = CIFilter(name: "CIBlendWithMask") {
                blend.setValue(foreground, forKey: kCIInputImageKey)
                blend.setValue(blurredBG, forKey: kCIInputBackgroundImageKey)
                blend.setValue(maskImage, forKey: kCIInputMaskImageKey)
                if let result = blend.outputImage {
                    return result.cropped(to: foreground.extent)
                }
            }
        } catch {
            // Fall back to unblurred image if Vision fails on a frame
        }
        return foreground
    }
}
