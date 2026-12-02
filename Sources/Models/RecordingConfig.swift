import AppKit
import AVFoundation
import ScreenCaptureKit

enum BubbleSize: String, CaseIterable, Identifiable {
    case small = "S"
    case medium = "M"
    case large = "L"

    var id: String { rawValue }

    var diameter: CGFloat {
        switch self {
        case .small: return 148
        case .medium: return 210
        case .large: return 280
        }
    }

    var label: String {
        switch self {
        case .small: return "Small"
        case .medium: return "Medium"
        case .large: return "Large"
        }
    }
}

enum FrameRateOption: Int, CaseIterable, Identifiable {
    case fps30 = 30
    case fps60 = 60

    var id: Int { rawValue }
    var label: String { "\(rawValue) fps" }
}

struct DisplayOption: Identifiable, Hashable {
    let id: CGDirectDisplayID
    let display: SCDisplay
    let name: String
    let pixelWidth: Int
    let pixelHeight: Int
    let scaleFactor: CGFloat

    static func == (lhs: DisplayOption, rhs: DisplayOption) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

@MainActor
final class RecordingConfig: ObservableObject {
    @Published var availableDisplays: [DisplayOption] = []
    @Published var selectedDisplayID: CGDirectDisplayID?

    @Published var availableCameras: [AVCaptureDevice] = []
    @Published var selectedCameraID: String?
    @Published var cameraEnabled: Bool = true
    @Published var mirrorCamera: Bool = true
    @Published var bubbleSize: BubbleSize = .medium

    @Published var availableMics: [AVCaptureDevice] = []
    @Published var selectedMicID: String?
    @Published var micEnabled: Bool = true
    @Published var systemAudioEnabled: Bool = true

    @Published var countdownSeconds: Int = 3
    @Published var frameRate: FrameRateOption = .fps30

    var selectedDisplay: DisplayOption? {
        availableDisplays.first(where: { $0.id == selectedDisplayID }) ?? availableDisplays.first
    }

    var selectedCamera: AVCaptureDevice? {
        availableCameras.first(where: { $0.uniqueID == selectedCameraID }) ?? availableCameras.first
    }

    var selectedMic: AVCaptureDevice? {
        availableMics.first(where: { $0.uniqueID == selectedMicID }) ?? availableMics.first
    }

    func refreshMediaDevices() {
        let videoTypes: [AVCaptureDevice.DeviceType]
        let audioTypes: [AVCaptureDevice.DeviceType]
        if #available(macOS 14.0, *) {
            videoTypes = [.builtInWideAngleCamera, .external, .continuityCamera]
            audioTypes = [.microphone, .external]
        } else {
            videoTypes = [.builtInWideAngleCamera, .externalUnknown]
            audioTypes = [.builtInMicrophone, .externalUnknown]
        }

        let cameras = AVCaptureDevice.DiscoverySession(
            deviceTypes: videoTypes,
            mediaType: .video,
            position: .unspecified
        ).devices
        availableCameras = cameras
        if selectedCameraID == nil || !cameras.contains(where: { $0.uniqueID == selectedCameraID }) {
            selectedCameraID = AVCaptureDevice.default(for: .video)?.uniqueID ?? cameras.first?.uniqueID
        }

        let mics = AVCaptureDevice.DiscoverySession(
            deviceTypes: audioTypes,
            mediaType: .audio,
            position: .unspecified
        ).devices
        availableMics = mics
        if selectedMicID == nil || !mics.contains(where: { $0.uniqueID == selectedMicID }) {
            selectedMicID = AVCaptureDevice.default(for: .audio)?.uniqueID ?? mics.first?.uniqueID
        }
    }

    func refreshDisplays() async {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            let screens = NSScreen.screens

            let options: [DisplayOption] = content.displays.enumerated().map { idx, scDisplay in
                let matchingScreen = screens.first { screen in
                    let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
                    return num?.uint32Value == scDisplay.displayID
                }
                let scale = matchingScreen?.backingScaleFactor ?? 2.0
                let rawW = Int((Double(scDisplay.width) * Double(scale)).rounded())
                let rawH = Int((Double(scDisplay.height) * Double(scale)).rounded())

                // Cap longest edge at 3840px for smooth hardware H.264 encoding, keeping aspect ratio & even dims
                let maxEdge = 3840.0
                let factor = min(1.0, maxEdge / Double(max(rawW, rawH)))
                let cappedW = max(2, (Int(Double(rawW) * factor) / 2) * 2)
                let cappedH = max(2, (Int(Double(rawH) * factor) / 2) * 2)

                let screenName: String
                if #available(macOS 10.15, *), let localized = matchingScreen?.localizedName {
                    screenName = "\(localized) (\(scDisplay.width)×\(scDisplay.height))"
                } else {
                    screenName = "Display \(idx + 1) (\(scDisplay.width)×\(scDisplay.height))"
                }

                return DisplayOption(
                    id: scDisplay.displayID,
                    display: scDisplay,
                    name: screenName,
                    pixelWidth: cappedW,
                    pixelHeight: cappedH,
                    scaleFactor: scale
                )
            }

            availableDisplays = options
            if selectedDisplayID == nil || !options.contains(where: { $0.id == selectedDisplayID }) {
                let mainID = CGMainDisplayID()
                selectedDisplayID = options.first(where: { $0.id == mainID })?.id ?? options.first?.id
            }
        } catch {
            // Permission may not be granted yet; leave availableDisplays as-is
        }
    }
}
