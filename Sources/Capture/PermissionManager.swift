import AppKit
import ApplicationServices
import AVFoundation
import CoreGraphics
import Speech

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
    @Published var accessibilityGranted: Bool = false
    @Published var speechStatus: PermissionState = .notDetermined

    func refreshAll() {
        screenRecordingGranted = CGPreflightScreenCaptureAccess()
        cameraStatus = mapAuthStatus(AVCaptureDevice.authorizationStatus(for: .video))
        microphoneStatus = mapAuthStatus(AVCaptureDevice.authorizationStatus(for: .audio))
        accessibilityGranted = AXIsProcessTrusted()
        speechStatus = mapSpeechStatus(SFSpeechRecognizer.authorizationStatus())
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

    func requestAccessibilityPrompt() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let options = [key: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        refreshAll()
    }

    func requestSpeechRecognition() async -> Bool {
        let status = SFSpeechRecognizer.authorizationStatus()
        if status == .authorized {
            refreshAll()
            return true
        }
        let result: SFSpeechRecognizerAuthorizationStatus = await withCheckedContinuation { cont in
            SFSpeechRecognizer.requestAuthorization { auth in
                cont.resume(returning: auth)
            }
        }
        refreshAll()
        return result == .authorized
    }

    func openScreenRecordingSettings() {
        openPrefs("x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
    }

    func openCameraSettings() {
        openPrefs("x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")
    }

    func openMicrophoneSettings() {
        openPrefs("x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
    }

    func openAccessibilitySettings() {
        openPrefs("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    }

    private func openPrefs(_ urlString: String) {
        if let url = URL(string: urlString) {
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

    private func mapSpeechStatus(_ status: SFSpeechRecognizerAuthorizationStatus) -> PermissionState {
        switch status {
        case .authorized: return .granted
        case .notDetermined: return .notDetermined
        case .denied, .restricted: return .denied
        @unknown default: return .denied
        }
    }
}
