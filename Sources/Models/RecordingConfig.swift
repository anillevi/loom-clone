import AppKit
import AVFoundation
import ScreenCaptureKit
import SwiftUI

enum CaptureMode: String, CaseIterable, Identifiable {
    case display = "Screen"
    case window = "Window"
    case area = "Area"
    case cameraOnly = "Camera"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .display: return "display"
        case .window: return "macwindow"
        case .area: return "crop"
        case .cameraOnly: return "video.fill"
        }
    }
}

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

enum BubbleShape: String, CaseIterable, Identifiable {
    case circle = "Circle"
    case roundedSquare = "Rounded"
    case vertical = "Portrait"

    var id: String { rawValue }
}

enum AspectPreset: String, CaseIterable, Identifiable {
    case free = "Free"
    case ratio16x9 = "16:9"
    case ratio9x16 = "9:16"
    case ratio1x1 = "1:1"

    var id: String { rawValue }

    var ratio: CGFloat? {
        switch self {
        case .free: return nil
        case .ratio16x9: return 16.0 / 9.0
        case .ratio9x16: return 9.0 / 16.0
        case .ratio1x1: return 1.0
        }
    }
}

enum CanvasTheme: String, CaseIterable, Identifiable {
    case none = "None"
    case midnightIndigo = "Indigo"
    case sunsetCoral = "Sunset"
    case oceanTeal = "Ocean"
    case minimalDark = "Carbon"
    case softLavender = "Lavender"

    var id: String { rawValue }

    var gradientColors: (NSColor, NSColor) {
        switch self {
        case .none:
            return (.black, .black)
        case .midnightIndigo:
            return (NSColor(calibratedRed: 0.14, green: 0.12, blue: 0.42, alpha: 1),
                    NSColor(calibratedRed: 0.42, green: 0.22, blue: 0.78, alpha: 1))
        case .sunsetCoral:
            return (NSColor(calibratedRed: 0.56, green: 0.18, blue: 0.48, alpha: 1),
                    NSColor(calibratedRed: 0.96, green: 0.46, blue: 0.34, alpha: 1))
        case .oceanTeal:
            return (NSColor(calibratedRed: 0.06, green: 0.22, blue: 0.38, alpha: 1),
                    NSColor(calibratedRed: 0.12, green: 0.64, blue: 0.62, alpha: 1))
        case .minimalDark:
            return (NSColor(calibratedRed: 0.10, green: 0.10, blue: 0.13, alpha: 1),
                    NSColor(calibratedRed: 0.20, green: 0.20, blue: 0.26, alpha: 1))
        case .softLavender:
            return (NSColor(calibratedRed: 0.36, green: 0.28, blue: 0.74, alpha: 1),
                    NSColor(calibratedRed: 0.76, green: 0.56, blue: 0.92, alpha: 1))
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
    let frame: CGRect

    static func == (lhs: DisplayOption, rhs: DisplayOption) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

struct WindowOption: Identifiable, Hashable {
    let id: CGWindowID
    let window: SCWindow
    let appName: String
    let title: String
    let frame: CGRect

    var displayName: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return appName }
        return "\(appName) — \(trimmed)"
    }

    static func == (lhs: WindowOption, rhs: WindowOption) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

struct RunningAppOption: Identifiable, Hashable {
    let id: String // bundleIdentifier
    let name: String
    let pid: pid_t

    static func == (lhs: RunningAppOption, rhs: RunningAppOption) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

@MainActor
final class RecordingConfig: ObservableObject {
    private let defaults = UserDefaults.standard

    // Capture source
    @Published var captureMode: CaptureMode = .display { didSet { defaults.set(captureMode.rawValue, forKey: "captureMode") } }
    @Published var availableDisplays: [DisplayOption] = []
    @Published var selectedDisplayID: CGDirectDisplayID?
    @Published var availableWindows: [WindowOption] = []
    @Published var selectedWindowID: CGWindowID?
    @Published var selectedAreaRect: CGRect? // in display-local points (top-left origin for SCStreamConfiguration.sourceRect)
    @Published var areaAspectPreset: AspectPreset = .free

    // Privacy
    @Published var hideDesktopIcons: Bool = false { didSet { defaults.set(hideDesktopIcons, forKey: "hideDesktopIcons") } }
    @Published var availableRunningApps: [RunningAppOption] = []
    @Published var excludedAppBundleIDs: Set<String> = [] {
        didSet { defaults.set(Array(excludedAppBundleIDs), forKey: "excludedAppBundleIDs") }
    }

    // Camera
    @Published var availableCameras: [AVCaptureDevice] = []
    @Published var selectedCameraID: String? { didSet { defaults.set(selectedCameraID, forKey: "selectedCameraID") } }
    @Published var cameraEnabled: Bool = true { didSet { defaults.set(cameraEnabled, forKey: "cameraEnabled") } }
    @Published var mirrorCamera: Bool = true { didSet { defaults.set(mirrorCamera, forKey: "mirrorCamera") } }
    @Published var backgroundBlur: Bool = false { didSet { defaults.set(backgroundBlur, forKey: "backgroundBlur") } }
    @Published var bubbleSize: BubbleSize = .medium { didSet { defaults.set(bubbleSize.rawValue, forKey: "bubbleSize") } }
    @Published var bubbleShape: BubbleShape = .circle { didSet { defaults.set(bubbleShape.rawValue, forKey: "bubbleShape") } }

    // Canvas / Styling
    @Published var canvasTheme: CanvasTheme = .none { didSet { defaults.set(canvasTheme.rawValue, forKey: "canvasTheme") } }
    @Published var canvasPadding: Double = 48 { didSet { defaults.set(canvasPadding, forKey: "canvasPadding") } }

    // Presentation tools
    @Published var clickHighlightEnabled: Bool = true { didSet { defaults.set(clickHighlightEnabled, forKey: "clickHighlightEnabled") } }
    @Published var cursorHaloEnabled: Bool = false { didSet { defaults.set(cursorHaloEnabled, forKey: "cursorHaloEnabled") } }
    @Published var autoZoomOnClicks: Bool = false { didSet { defaults.set(autoZoomOnClicks, forKey: "autoZoomOnClicks") } }
    @Published var keystrokeOverlayEnabled: Bool = false { didSet { defaults.set(keystrokeOverlayEnabled, forKey: "keystrokeOverlayEnabled") } }
    @Published var annotationAutoFade: Bool = true { didSet { defaults.set(annotationAutoFade, forKey: "annotationAutoFade") } }

    // Audio
    @Published var availableMics: [AVCaptureDevice] = []
    @Published var selectedMicID: String? { didSet { defaults.set(selectedMicID, forKey: "selectedMicID") } }
    @Published var micEnabled: Bool = true { didSet { defaults.set(micEnabled, forKey: "micEnabled") } }
    @Published var systemAudioEnabled: Bool = true { didSet { defaults.set(systemAudioEnabled, forKey: "systemAudioEnabled") } }
    @Published var voiceIsolationEnabled: Bool = true { didSet { defaults.set(voiceIsolationEnabled, forKey: "voiceIsolationEnabled") } }
    @Published var micVolume: Double = 1.0 { didSet { defaults.set(micVolume, forKey: "micVolume") } }
    @Published var systemAudioVolume: Double = 0.85 { didSet { defaults.set(systemAudioVolume, forKey: "systemAudioVolume") } }

    // Export & Workflow
    @Published var countdownSeconds: Int = 3 { didSet { defaults.set(countdownSeconds, forKey: "countdownSeconds") } }
    @Published var frameRate: FrameRateOption = .fps30 { didSet { defaults.set(frameRate.rawValue, forKey: "frameRate") } }
    @Published var saveFolderPath: String = RecordingConfig.defaultDesktopPath { didSet { defaults.set(saveFolderPath, forKey: "saveFolderPath") } }
    @Published var filenameTemplate: String = "Loom-{date}-{time}" { didSet { defaults.set(filenameTemplate, forKey: "filenameTemplate") } }
    @Published var autoCopyFileToClipboard: Bool = false { didSet { defaults.set(autoCopyFileToClipboard, forKey: "autoCopyFileToClipboard") } }
    @Published var openEditorAfterStop: Bool = false { didSet { defaults.set(openEditorAfterStop, forKey: "openEditorAfterStop") } }
    @Published var multiClipMode: Bool = false { didSet { defaults.set(multiClipMode, forKey: "multiClipMode") } }

    static var defaultDesktopPath: String {
        (FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Desktop")).path
    }

    var saveFolderURL: URL {
        let url = URL(fileURLWithPath: saveFolderPath, isDirectory: true)
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
            return url
        }
        return URL(fileURLWithPath: Self.defaultDesktopPath, isDirectory: true)
    }

    init() {
        loadSavedPreferences()
    }

    private func loadSavedPreferences() {
        if let raw = defaults.string(forKey: "captureMode"), let m = CaptureMode(rawValue: raw) { captureMode = m }
        if defaults.object(forKey: "hideDesktopIcons") != nil { hideDesktopIcons = defaults.bool(forKey: "hideDesktopIcons") }
        if let arr = defaults.stringArray(forKey: "excludedAppBundleIDs") { excludedAppBundleIDs = Set(arr) }

        selectedCameraID = defaults.string(forKey: "selectedCameraID")
        if defaults.object(forKey: "cameraEnabled") != nil { cameraEnabled = defaults.bool(forKey: "cameraEnabled") }
        if defaults.object(forKey: "mirrorCamera") != nil { mirrorCamera = defaults.bool(forKey: "mirrorCamera") }
        if defaults.object(forKey: "backgroundBlur") != nil { backgroundBlur = defaults.bool(forKey: "backgroundBlur") }
        if let raw = defaults.string(forKey: "bubbleSize"), let sz = BubbleSize(rawValue: raw) { bubbleSize = sz }
        if let raw = defaults.string(forKey: "bubbleShape"), let sh = BubbleShape(rawValue: raw) { bubbleShape = sh }

        if let raw = defaults.string(forKey: "canvasTheme"), let th = CanvasTheme(rawValue: raw) { canvasTheme = th }
        if defaults.object(forKey: "canvasPadding") != nil { canvasPadding = defaults.double(forKey: "canvasPadding") }

        if defaults.object(forKey: "clickHighlightEnabled") != nil { clickHighlightEnabled = defaults.bool(forKey: "clickHighlightEnabled") }
        if defaults.object(forKey: "cursorHaloEnabled") != nil { cursorHaloEnabled = defaults.bool(forKey: "cursorHaloEnabled") }
        if defaults.object(forKey: "autoZoomOnClicks") != nil { autoZoomOnClicks = defaults.bool(forKey: "autoZoomOnClicks") }
        if defaults.object(forKey: "keystrokeOverlayEnabled") != nil { keystrokeOverlayEnabled = defaults.bool(forKey: "keystrokeOverlayEnabled") }
        if defaults.object(forKey: "annotationAutoFade") != nil { annotationAutoFade = defaults.bool(forKey: "annotationAutoFade") }

        selectedMicID = defaults.string(forKey: "selectedMicID")
        if defaults.object(forKey: "micEnabled") != nil { micEnabled = defaults.bool(forKey: "micEnabled") }
        if defaults.object(forKey: "systemAudioEnabled") != nil { systemAudioEnabled = defaults.bool(forKey: "systemAudioEnabled") }
        if defaults.object(forKey: "voiceIsolationEnabled") != nil { voiceIsolationEnabled = defaults.bool(forKey: "voiceIsolationEnabled") }
        if defaults.object(forKey: "micVolume") != nil { micVolume = defaults.double(forKey: "micVolume") }
        if defaults.object(forKey: "systemAudioVolume") != nil { systemAudioVolume = defaults.double(forKey: "systemAudioVolume") }

        if defaults.object(forKey: "countdownSeconds") != nil { countdownSeconds = defaults.integer(forKey: "countdownSeconds") }
        if let fps = FrameRateOption(rawValue: defaults.integer(forKey: "frameRate")) { frameRate = fps }
        if let folder = defaults.string(forKey: "saveFolderPath"), !folder.isEmpty { saveFolderPath = folder }
        if let tpl = defaults.string(forKey: "filenameTemplate"), !tpl.isEmpty { filenameTemplate = tpl }
        if defaults.object(forKey: "autoCopyFileToClipboard") != nil { autoCopyFileToClipboard = defaults.bool(forKey: "autoCopyFileToClipboard") }
        if defaults.object(forKey: "openEditorAfterStop") != nil { openEditorAfterStop = defaults.bool(forKey: "openEditorAfterStop") }
        if defaults.object(forKey: "multiClipMode") != nil { multiClipMode = defaults.bool(forKey: "multiClipMode") }
    }

    var selectedDisplay: DisplayOption? {
        availableDisplays.first(where: { $0.id == selectedDisplayID }) ?? availableDisplays.first
    }

    var selectedWindow: WindowOption? {
        availableWindows.first(where: { $0.id == selectedWindowID }) ?? availableWindows.first
    }

    var selectedCamera: AVCaptureDevice? {
        availableCameras.first(where: { $0.uniqueID == selectedCameraID }) ?? availableCameras.first
    }

    var selectedMic: AVCaptureDevice? {
        availableMics.first(where: { $0.uniqueID == selectedMicID }) ?? availableMics.first
    }

    func makeUniqueOutputURL(ext: String = "mp4", suffix: String = "") -> URL {
        let now = Date()
        let dateFmt = DateFormatter()
        dateFmt.dateFormat = "yyyy-MM-dd"
        let timeFmt = DateFormatter()
        timeFmt.dateFormat = "HHmmss"

        var base = filenameTemplate
            .replacingOccurrences(of: "{date}", with: dateFmt.string(from: now))
            .replacingOccurrences(of: "{time}", with: timeFmt.string(from: now))
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // Strip invalid filename characters
        base = base.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        if base.isEmpty { base = "Loom-\(dateFmt.string(from: now))-\(timeFmt.string(from: now))" }
        if !suffix.isEmpty { base += suffix }

        let folder = saveFolderURL
        var candidate = folder.appendingPathComponent("\(base).\(ext)")
        var counter = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent("\(base)-\(counter).\(ext)")
            counter += 1
        }
        return candidate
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

    func refreshDisplaysAndWindows() async {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            let screens = NSScreen.screens
            let ownBundleID = Bundle.main.bundleIdentifier ?? "com.anillevi.loomclone"

            let options: [DisplayOption] = content.displays.enumerated().map { idx, scDisplay in
                let matchingScreen = screens.first { screen in
                    let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
                    return num?.uint32Value == scDisplay.displayID
                }
                let scale = matchingScreen?.backingScaleFactor ?? 2.0
                let rawW = Int((Double(scDisplay.width) * Double(scale)).rounded())
                let rawH = Int((Double(scDisplay.height) * Double(scale)).rounded())

                let maxEdge = 3840.0
                let factor = min(1.0, maxEdge / Double(max(rawW, rawH)))
                let cappedW = max(2, (Int(Double(rawW) * factor) / 2) * 2)
                let cappedH = max(2, (Int(Double(rawH) * factor) / 2) * 2)

                let screenName: String
                if let localized = matchingScreen?.localizedName {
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
                    scaleFactor: scale,
                    frame: scDisplay.frame
                )
            }

            availableDisplays = options
            if selectedDisplayID == nil || !options.contains(where: { $0.id == selectedDisplayID }) {
                let mainID = CGMainDisplayID()
                selectedDisplayID = options.first(where: { $0.id == mainID })?.id ?? options.first?.id
            }

            let winOptions: [WindowOption] = content.windows.compactMap { win in
                guard win.isOnScreen,
                      win.frame.width >= 120,
                      win.frame.height >= 100,
                      win.windowLayer == 0,
                      let app = win.owningApplication,
                      app.bundleIdentifier != ownBundleID else {
                    return nil
                }
                let appName = app.applicationName.isEmpty ? app.bundleIdentifier : app.applicationName
                return WindowOption(
                    id: win.windowID,
                    window: win,
                    appName: appName,
                    title: win.title ?? "",
                    frame: win.frame
                )
            }
            availableWindows = winOptions
            if selectedWindowID == nil || !winOptions.contains(where: { $0.id == selectedWindowID }) {
                selectedWindowID = winOptions.first?.id
            }

            var seenBundles = Set<String>()
            let appOptions: [RunningAppOption] = content.applications.compactMap { app in
                let bid = app.bundleIdentifier
                guard !bid.isEmpty, bid != ownBundleID, !app.applicationName.isEmpty, !seenBundles.contains(bid) else {
                    return nil
                }
                seenBundles.insert(bid)
                return RunningAppOption(id: bid, name: app.applicationName, pid: app.processID)
            }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            availableRunningApps = appOptions
        } catch {
            // Permission not yet granted
        }
    }
}
