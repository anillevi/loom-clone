import AVFoundation
import CoreMedia

final class MicCapture: NSObject, ObservableObject, AVCaptureAudioDataOutputSampleBufferDelegate {
    @Published private(set) var level: Float = 0.0
    @Published private(set) var isRunning: Bool = false

    private let session = AVCaptureSession()
    private let audioOutput = AVCaptureAudioDataOutput()
    private let micQueue = DispatchQueue(label: "com.anillevi.loomclone.mic", qos: .userInitiated)
    private var currentDeviceID: String?
    private var lastLevelUpdate: CFTimeInterval = 0

    private let handlerLock = NSLock()
    private var sampleHandler: ((CMSampleBuffer) -> Void)?

    override init() {
        super.init()
        audioOutput.audioSettings = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 48000,
            AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false
        ]
        audioOutput.setSampleBufferDelegate(self, queue: micQueue)
    }

    func setSampleHandler(_ handler: ((CMSampleBuffer) -> Void)?) {
        handlerLock.lock()
        sampleHandler = handler
        handlerLock.unlock()
    }

    func start(device: AVCaptureDevice?) {
        guard let device = device else {
            stop()
            return
        }
        let targetID = device.uniqueID
        micQueue.async { [weak self] in
            guard let self = self else { return }
            if self.currentDeviceID != targetID || self.session.inputs.isEmpty {
                self.session.beginConfiguration()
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
                    if self.session.canAddOutput(self.audioOutput) {
                        self.session.addOutput(self.audioOutput)
                    }
                    self.currentDeviceID = targetID
                } catch {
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
        micQueue.async { [weak self] in
            guard let self = self else { return }
            if self.session.isRunning {
                self.session.stopRunning()
            }
            DispatchQueue.main.async {
                self.isRunning = false
                self.level = 0.0
            }
        }
    }

    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        updateMeter(from: sampleBuffer)

        handlerLock.lock()
        let handler = sampleHandler
        handlerLock.unlock()
        handler?(sampleBuffer)
    }

    private func updateMeter(from sampleBuffer: CMSampleBuffer) {
        let now = CFAbsoluteTimeGetCurrent()
        guard now - lastLevelUpdate >= 0.05 else { return }
        lastLevelUpdate = now

        guard let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else { return }
        var length = 0
        var dataPointer: UnsafeMutablePointer<Int8>?
        let status = CMBlockBufferGetDataPointer(
            blockBuffer,
            atOffset: 0,
            lengthAtOffsetOut: nil,
            totalLengthOut: &length,
            dataPointerOut: &dataPointer
        )
        guard status == kCMBlockBufferNoErr, let ptr = dataPointer, length >= 4 else { return }

        let count = length / MemoryLayout<Float>.size
        let floatPtr = UnsafeRawPointer(ptr).assumingMemoryBound(to: Float.self)
        var sumSquares: Float = 0
        let stride = max(1, count / 128)
        var sampled = 0
        var idx = 0
        while idx < count {
            let s = floatPtr[idx]
            sumSquares += s * s
            sampled += 1
            idx += stride
        }
        let rms = sampled > 0 ? sqrt(sumSquares / Float(sampled)) : 0
        // Map RMS (~0.001 to 0.35) onto perceptual 0...1 scale
        let db = 20.0 * log10(max(rms, 1e-5))
        let normalized = max(0.0, min(1.0, (db + 52.0) / 46.0))

        DispatchQueue.main.async { [weak self] in
            self?.level = normalized
        }
    }
}
