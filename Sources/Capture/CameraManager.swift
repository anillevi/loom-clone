import AVFoundation
import AppKit

final class CameraManager: ObservableObject {
    @Published private(set) var isRunning = false
    @Published private(set) var errorMessage: String?

    let session = AVCaptureSession()
    let previewLayer: AVCaptureVideoPreviewLayer

    private let sessionQueue = DispatchQueue(label: "com.anillevi.loomclone.camera")
    private var currentDeviceID: String?
    private var isMirrored: Bool = true
    private var startObserver: NSObjectProtocol?

    init() {
        previewLayer = AVCaptureVideoPreviewLayer(session: session)
        previewLayer.videoGravity = .resizeAspectFill
        previewLayer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]

        startObserver = NotificationCenter.default.addObserver(
            forName: .AVCaptureSessionDidStartRunning,
            object: session,
            queue: .main
        ) { [weak self] _ in
            self?.applyMirroring()
        }
    }

    deinit {
        if let observer = startObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    func start(device: AVCaptureDevice?, mirrored: Bool) {
        isMirrored = mirrored
        guard let device = device else {
            DispatchQueue.main.async {
                self.errorMessage = "No camera found"
                self.isRunning = false
            }
            return
        }

        let targetID = device.uniqueID
        sessionQueue.async { [weak self] in
            guard let self = self else { return }

            if self.currentDeviceID != targetID || self.session.inputs.isEmpty {
                self.session.beginConfiguration()
                self.session.sessionPreset = .hd1280x720

                for input in self.session.inputs {
                    self.session.removeInput(input)
                }

                do {
                    let input = try AVCaptureDeviceInput(device: device)
                    if self.session.canAddInput(input) {
                        self.session.addInput(input)
                        self.currentDeviceID = targetID
                        DispatchQueue.main.async { self.errorMessage = nil }
                    } else {
                        DispatchQueue.main.async { self.errorMessage = "Cannot add camera input" }
                    }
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
                self.applyMirroring()
            }
        }
    }

    func stop() {
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            if self.session.isRunning {
                self.session.stopRunning()
            }
            DispatchQueue.main.async {
                self.isRunning = false
            }
        }
    }

    func setMirrored(_ mirrored: Bool) {
        isMirrored = mirrored
        DispatchQueue.main.async {
            self.applyMirroring()
        }
    }

    private func applyMirroring() {
        guard let conn = previewLayer.connection else { return }
        if conn.isVideoMirroringSupported {
            conn.automaticallyAdjustsVideoMirroring = false
            conn.isVideoMirrored = isMirrored
        }
    }
}
