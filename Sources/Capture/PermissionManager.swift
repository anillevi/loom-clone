import AppKit
import AVFoundation
import CoreGraphics

enum PermissionState {
    case granted
    case denied
    case notDetermined
}

@MainActor
final class PermissionManager: ObservableObject {
    @Published var screenRecordingGranted: Bool = false
    @Published var cameraStatus: PermissionState = .notDetermined
    @Published var microphoneStatus: PermissionState = .notDetermined

    func refreshAll() {
        screenRecordingGranted = CGPreflightScreenCaptureAccess()
        cameraStatus = mapAuthStatus(AVCaptureDevice.authorizationStatus(for: .video))
        microphoneStatus = mapAuthStatus(AVCaptureDevice.authorizationStatus(for: .audio))
    }

    func requestScreenRecording() {
        _ = CGRequestScreenCaptureAccess()
        refreshAll()
    }

    func requestCamera() async -> Bool {
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        switch status {
        case .authorized:
            refreshAll()
            return true
        case .notDetermined:
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            refreshAll()
            return granted
        default:
            refreshAll()
            return false
        }
    }

    func requestMicrophone() async -> Bool {
        let status = AVCaptureDevice.authorizationStatus(for: .audio)
        switch status {
        case .authorized:
            refreshAll()
            return true
        case .notDetermined:
            let granted = await AVCaptureDevice.requestAccess(for: .audio)
            refreshAll()
            return granted
        default:
            refreshAll()
            return false
        }
    }

    func openScreenRecordingSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    func openCameraSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") {
            NSWorkspace.shared.open(url)
        }
    }

    func openMicrophoneSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
            NSWorkspace.shared.open(url)
        }
    }

    private func mapAuthStatus(_ status: AVAuthorizationStatus) -> PermissionState {
        switch status {
        case .authorized: return .granted
        case .notDetermined: return .notDetermined
        case .denied, .restricted: return .denied
        @unknown default: return .denied
        }
    }
}
