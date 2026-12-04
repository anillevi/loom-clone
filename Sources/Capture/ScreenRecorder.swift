import AppKit
import AVFoundation
import CoreImage
import CoreMedia
import CoreVideo
import ScreenCaptureKit
import VideoToolbox

enum RecorderError: LocalizedError {
    case noDisplaySelected
    case noWindowSelected
    case noCameraAvailable
    case writerFailed(String)
    case missingOutputFile

    var errorDescription: String? {
        switch self {
        case .noDisplaySelected:
            return "No display selected for recording."
        case .noWindowSelected:
            return "No window selected for recording."
        case .noCameraAvailable:
            return "No camera available for Camera-Only recording."
        case .writerFailed(let msg):
            return "MP4 encoder error: \(msg)"
        case .missingOutputFile:
            return "Recording finished without producing an MP4 file."
        }
    }
}

/// Thread-safe AVAssetWriter pipeline isolated to a dedicated serial queue.
private final class WriterPipeline: @unchecked Sendable {
    private let writerQueue = DispatchQueue(label: "com.anillevi.loomclone.writer", qos: .userInitiated)

    private var assetWriter: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var pixelBufferAdaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var audioInput: AVAssetWriterInput?
    private var compositor: VideoCompositor?

    private var tempOutputURL: URL?
    private var hasAudioTrack = false
    private var isPaused = false
    private var hasStartedSession = false
    private var videoStartPTS: CMTime = .invalid
    private var audioClockOffset: CMTime?
    private var pauseStartHostTime: CMTime = .invalid
    private var totalPausedDuration: CMTime = .zero
    private var lastVideoPTS: CMTime = .invalid
    private var lastAudioPTS: CMTime = .invalid
    private var isStopping = false

    func configure(
        pixelWidth: Int,
        pixelHeight: Int,
        frameRate: Int,
        audioEnabled: Bool,
        compositor: VideoCompositor?
    ) throws {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("loom-recording-\(UUID().uuidString).mp4")
        try? FileManager.default.removeItem(at: tempURL)

        let writer = try AVAssetWriter(outputURL: tempURL, fileType: .mp4)

        let pixelCount = Double(pixelWidth * pixelHeight)
        let targetBitRate = max(6_000_000, min(20_000_000, Int(pixelCount * (frameRate == 60 ? 5.5 : 4.0))))

        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: pixelWidth,
            AVVideoHeightKey: pixelHeight,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: targetBitRate,
                AVVideoMaxKeyFrameIntervalKey: frameRate * 2,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoAllowFrameReorderingKey: false
            ]
        ]

        let vInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        vInput.expectsMediaDataInRealTime = true

        let sourcePixelAttrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: pixelWidth,
            kCVPixelBufferHeightKey as String: pixelHeight,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:]
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: vInput,
            sourcePixelBufferAttributes: sourcePixelAttrs
        )

        guard writer.canAdd(vInput) else {
            throw RecorderError.writerFailed("Cannot add H.264 video input.")
        }
        writer.add(vInput)

        var aInput: AVAssetWriterInput?
        if audioEnabled {
            let audioSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 48000,
                AVNumberOfChannelsKey: 2,
                AVEncoderBitRateKey: 192_000
            ]
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
            input.expectsMediaDataInRealTime = true
            if writer.canAdd(input) {
                writer.add(input)
                aInput = input
            }
        }

        writerQueue.sync {
            self.assetWriter = writer
            self.videoInput = vInput
            self.pixelBufferAdaptor = adaptor
            self.audioInput = aInput
            self.compositor = compositor
            self.tempOutputURL = tempURL
            self.hasAudioTrack = (aInput != nil)
            self.isPaused = false
            self.hasStartedSession = false
            self.videoStartPTS = .invalid
            self.audioClockOffset = nil
            self.pauseStartHostTime = .invalid
            self.totalPausedDuration = .zero
            self.lastVideoPTS = .invalid
            self.lastAudioPTS = .invalid
            self.isStopping = false
        }
    }

    func setPaused(_ paused: Bool, atHostTime hostTime: CMTime, onResume: (() -> Void)? = nil) {
        writerQueue.async { [weak self] in
            guard let self = self else { return }
            if paused {
                self.isPaused = true
                self.pauseStartHostTime = hostTime
            } else {
                if self.pauseStartHostTime.isValid {
                    let delta = CMTimeSubtract(hostTime, self.pauseStartHostTime)
                    if delta > .zero {
                        self.totalPausedDuration = CMTimeAdd(self.totalPausedDuration, delta)
                    }
                    self.pauseStartHostTime = .invalid
                }
                onResume?()
                self.isPaused = false
            }
        }
    }

    func enqueueVideoBuffer(_ sampleBuffer: CMSampleBuffer) {
        guard CMSampleBufferDataIsReady(sampleBuffer),
              let attachmentsArray = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let attachments = attachmentsArray.first,
              let statusRaw = attachments[SCStreamFrameInfo.status] as? Int,
              let status = SCFrameStatus(rawValue: statusRaw),
              status == .complete,
              let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
            return
        }

        let rawPTS = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        guard rawPTS.isValid else { return }

        writerQueue.async { [weak self] in
            guard let self = self,
                  !self.isStopping,
                  !self.isPaused,
                  let writer = self.assetWriter,
                  let vInput = self.videoInput,
                  let adaptor = self.pixelBufferAdaptor else {
                return
            }

            if !self.hasStartedSession {
                guard writer.startWriting() else { return }
                writer.startSession(atSourceTime: .zero)
                self.hasStartedSession = true
                self.videoStartPTS = rawPTS
            }

            guard writer.status == .writing, vInput.isReadyForMoreMediaData else { return }

            let relativePTS = CMTimeSubtract(CMTimeSubtract(rawPTS, self.videoStartPTS), self.totalPausedDuration)
            guard relativePTS >= .zero else { return }

            if self.lastVideoPTS.isValid && relativePTS <= self.lastVideoPTS {
                return
            }

            let bufferToWrite: CVPixelBuffer
            if let comp = self.compositor, comp.needsCompositing {
                guard let composed = comp.composeScreenFrame(
                    sourcePixelBuffer: pixelBuffer,
                    into: adaptor.pixelBufferPool
                ) else { return }
                bufferToWrite = composed
            } else {
                bufferToWrite = pixelBuffer
            }

            if adaptor.append(bufferToWrite, withPresentationTime: relativePTS) {
                self.lastVideoPTS = relativePTS
            }
        }
    }

    func enqueueCameraOnlyFrame(_ image: CIImage, pts rawPTS: CMTime) {
        guard rawPTS.isValid else { return }

        writerQueue.async { [weak self] in
            guard let self = self,
                  !self.isStopping,
                  !self.isPaused,
                  let writer = self.assetWriter,
                  let vInput = self.videoInput,
                  let adaptor = self.pixelBufferAdaptor,
                  let comp = self.compositor else {
                return
            }

            if !self.hasStartedSession {
                guard writer.startWriting() else { return }
                writer.startSession(atSourceTime: .zero)
                self.hasStartedSession = true
                self.videoStartPTS = rawPTS
            }

            guard writer.status == .writing, vInput.isReadyForMoreMediaData else { return }

            let relativePTS = CMTimeSubtract(CMTimeSubtract(rawPTS, self.videoStartPTS), self.totalPausedDuration)
            guard relativePTS >= .zero else { return }

            if self.lastVideoPTS.isValid && relativePTS <= self.lastVideoPTS {
                return
            }

            guard let composed = comp.composeCameraOnlyFrame(
                cameraImage: image,
                into: adaptor.pixelBufferPool
            ) else { return }

            if adaptor.append(composed, withPresentationTime: relativePTS) {
                self.lastVideoPTS = relativePTS
            }
        }
    }

    func enqueueAudioBuffer(_ sampleBuffer: CMSampleBuffer) {
        let rawPTS = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        guard rawPTS.isValid else { return }

        writerQueue.async { [weak self] in
            guard let self = self,
                  !self.isStopping,
                  !self.isPaused,
                  self.hasAudioTrack,
                  self.hasStartedSession,
                  let writer = self.assetWriter,
                  let aInput = self.audioInput,
                  writer.status == .writing,
                  aInput.isReadyForMoreMediaData else {
                return
            }

            if self.audioClockOffset == nil {
                let diff = abs(CMTimeGetSeconds(CMTimeSubtract(rawPTS, self.videoStartPTS)))
                self.audioClockOffset = diff > 2.0 ? CMTimeSubtract(rawPTS, self.videoStartPTS) : .zero
            }

            let offset = self.audioClockOffset ?? .zero
            let adjustedPTS = CMTimeSubtract(
                CMTimeSubtract(rawPTS, CMTimeAdd(self.videoStartPTS, offset)),
                self.totalPausedDuration
            )
            guard adjustedPTS >= .zero else { return }

            if self.lastAudioPTS.isValid && adjustedPTS <= self.lastAudioPTS {
                return
            }

            if let retimed = Self.retimeSampleBuffer(sampleBuffer, pts: adjustedPTS) {
                if aInput.append(retimed) {
                    self.lastAudioPTS = adjustedPTS
                }
            }
        }
    }

    func finish() async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            writerQueue.async { [weak self] in
                guard let self = self else {
                    continuation.resume(throwing: RecorderError.missingOutputFile)
                    return
                }
                self.isStopping = true

                guard let writer = self.assetWriter, let tempURL = self.tempOutputURL else {
                    continuation.resume(throwing: RecorderError.missingOutputFile)
                    return
                }

                if !self.hasStartedSession || writer.status != .writing {
                    writer.cancelWriting()
                    try? FileManager.default.removeItem(at: tempURL)
                    self.clearState()
                    continuation.resume(throwing: RecorderError.writerFailed("No video frames were captured."))
                    return
                }

                self.videoInput?.markAsFinished()
                self.audioInput?.markAsFinished()

                writer.finishWriting {
                    let status = writer.status
                    let errMsg = writer.error?.localizedDescription ?? "Unknown writer error"
                    self.writerQueue.async {
                        self.clearState()
                    }
                    if status == .completed {
                        continuation.resume(returning: tempURL)
                    } else {
                        try? FileManager.default.removeItem(at: tempURL)
                        continuation.resume(throwing: RecorderError.writerFailed(errMsg))
                    }
                }
            }
        }
    }

    func cancel() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            writerQueue.async { [weak self] in
                guard let self = self else {
                    continuation.resume()
                    return
                }
                self.isStopping = true
                self.assetWriter?.cancelWriting()
                if let url = self.tempOutputURL {
                    try? FileManager.default.removeItem(at: url)
                }
                self.clearState()
                continuation.resume()
            }
        }
    }

    private func clearState() {
        assetWriter = nil
        videoInput = nil
        pixelBufferAdaptor = nil
        audioInput = nil
        compositor = nil
        tempOutputURL = nil
        hasStartedSession = false
        videoStartPTS = .invalid
        audioClockOffset = nil
        pauseStartHostTime = .invalid
        totalPausedDuration = .zero
        lastVideoPTS = .invalid
        lastAudioPTS = .invalid
    }

    private static func retimeSampleBuffer(_ sampleBuffer: CMSampleBuffer, pts: CMTime) -> CMSampleBuffer? {
        var count: CMItemCount = 0
        guard CMSampleBufferGetSampleTimingInfoArray(
            sampleBuffer,
            entryCount: 0,
            arrayToFill: nil,
            entriesNeededOut: &count
        ) == noErr, count > 0 else {
            var timing = CMSampleTimingInfo(
                duration: CMSampleBufferGetDuration(sampleBuffer),
                presentationTimeStamp: pts,
                decodeTimeStamp: .invalid
            )
            var copy: CMSampleBuffer?
            CMSampleBufferCreateCopyWithNewTiming(
                allocator: kCFAllocatorDefault,
                sampleBuffer: sampleBuffer,
                sampleTimingEntryCount: 1,
                sampleTimingArray: &timing,
                sampleBufferOut: &copy
            )
            return copy
        }

        var timings = [CMSampleTimingInfo](
            repeating: CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: .invalid, decodeTimeStamp: .invalid),
            count: count
        )
        guard CMSampleBufferGetSampleTimingInfoArray(
            sampleBuffer,
            entryCount: count,
            arrayToFill: &timings,
            entriesNeededOut: &count
        ) == noErr else {
            return nil
        }

        for i in 0..<timings.count {
            timings[i].presentationTimeStamp = pts
            timings[i].decodeTimeStamp = .invalid
        }

        var copy: CMSampleBuffer?
        CMSampleBufferCreateCopyWithNewTiming(
            allocator: kCFAllocatorDefault,
            sampleBuffer: sampleBuffer,
            sampleTimingEntryCount: count,
            sampleTimingArray: &timings,
            sampleBufferOut: &copy
        )
        return copy
    }
}

@MainActor
final class ScreenRecorder: NSObject, ObservableObject {
    @Published private(set) var isRecording = false
    @Published private(set) var isPaused = false
    @Published private(set) var elapsedSeconds: TimeInterval = 0

    var onUnexpectedStop: ((Error) -> Void)?

    private var stream: SCStream?
    private var streamOutput: StreamOutputProxy?
    private var audioMixer: AudioMixer?
    private var micCapture: MicCapture?
    private var cameraManager: CameraManager?
    private var activeCompositor: VideoCompositor?
    private let pipeline = WriterPipeline()

    private let videoQueue = DispatchQueue(label: "com.anillevi.loomclone.video", qos: .userInteractive)
    private let streamAudioQueue = DispatchQueue(label: "com.anillevi.loomclone.sysaudio", qos: .userInitiated)

    private var uiTimer: Timer?
    private var activeSegmentStart: Date?
    private var accumulatedDuration: TimeInterval = 0

    func registerClickForAutoZoom(normalizedPoint: CGPoint) {
        activeCompositor?.registerClick(normalizedPoint: normalizedPoint)
    }

    func startRecording(
        config: RecordingConfig,
        excludedWindows: [NSWindow],
        cameraBubbleWindow: NSWindow?,
        cameraManager: CameraManager,
        micCapture: MicCapture,
        micEnabled: Bool
    ) async throws {
        guard !isRecording else { return }

        self.cameraManager = cameraManager
        let frameRate = config.frameRate.rawValue
        let systemAudioEnabled = config.systemAudioEnabled && config.captureMode != .cameraOnly
        let audioEnabled = micEnabled || systemAudioEnabled

        let activePipeline = pipeline
        if audioEnabled {
            let mixer = AudioMixer(
                micEnabled: micEnabled,
                systemEnabled: systemAudioEnabled,
                micVolume: Float(config.micVolume),
                systemVolume: Float(config.systemAudioVolume),
                voiceIsolation: config.voiceIsolationEnabled
            ) { mixedBuffer in
                activePipeline.enqueueAudioBuffer(mixedBuffer)
            }
            self.audioMixer = mixer
            self.micCapture = micCapture
            if micEnabled {
                micCapture.setSampleHandler { [weak mixer] sb in
                    mixer?.pushMicSample(sb)
                }
            }
        } else {
            self.audioMixer = nil
            self.micCapture = nil
        }

        if config.captureMode == .cameraOnly {
            guard config.selectedCamera != nil else {
                throw RecorderError.noCameraAvailable
            }
            let outW = 1280
            let outH = 720
            let comp = VideoCompositor(
                outputWidth: outW,
                outputHeight: outH,
                canvasTheme: config.canvasTheme,
                canvasPadding: CGFloat(config.canvasPadding),
                autoZoomEnabled: false,
                compositeCamera: false,
                bubbleShape: config.bubbleShape,
                bubbleSize: config.bubbleSize,
                cameraManager: cameraManager
            )
            self.activeCompositor = comp
            try pipeline.configure(
                pixelWidth: outW,
                pixelHeight: outH,
                frameRate: frameRate,
                audioEnabled: audioEnabled,
                compositor: comp
            )

            cameraManager.setRecordingHandler { image, pts in
                activePipeline.enqueueCameraOnlyFrame(image, pts: pts)
            }

            isRecording = true
            isPaused = false
            elapsedSeconds = 0
            accumulatedDuration = 0
            activeSegmentStart = Date()
            startUITimer()
            return
        }

        // ScreenCaptureKit modes: .display, .window, .area
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let filter: SCContentFilter
        let streamConfig = SCStreamConfiguration()
        let outW: Int
        let outH: Int
        let shouldCompositeCamera: Bool

        switch config.captureMode {
        case .window:
            guard let winOption = config.selectedWindow,
                  let scWin = content.windows.first(where: { $0.windowID == winOption.id }) else {
                throw RecorderError.noWindowSelected
            }
            filter = SCContentFilter(desktopIndependentWindow: scWin)
            let scale = NSScreen.main?.backingScaleFactor ?? 2.0
            let rawW = Int((scWin.frame.width * scale).rounded())
            let rawH = Int((scWin.frame.height * scale).rounded())
            outW = max(320, min(3840, (rawW / 2) * 2))
            outH = max(240, min(2160, (rawH / 2) * 2))
            streamConfig.width = outW
            streamConfig.height = outH
            shouldCompositeCamera = config.cameraEnabled

        case .area:
            guard let displayOption = config.selectedDisplay,
                  let scDisplay = content.displays.first(where: { $0.displayID == displayOption.id }) else {
                throw RecorderError.noDisplaySelected
            }
            let cropRect = config.selectedAreaRect ?? CGRect(x: 0, y: 0, width: scDisplay.width, height: scDisplay.height)
            let needComp = (config.canvasTheme != .none) || config.autoZoomOnClicks
            var allExcluded = excludedWindows
            if needComp, let bubble = cameraBubbleWindow {
                allExcluded.append(bubble)
            }
            filter = Self.makeDisplayFilter(
                scDisplay: scDisplay,
                content: content,
                excludedWindows: allExcluded,
                excludedBundleIDs: config.excludedAppBundleIDs
            )
            let rawW = Int((cropRect.width * displayOption.scaleFactor).rounded())
            let rawH = Int((cropRect.height * displayOption.scaleFactor).rounded())
            outW = max(160, min(3840, (rawW / 2) * 2))
            outH = max(120, min(2160, (rawH / 2) * 2))
            streamConfig.sourceRect = cropRect
            streamConfig.width = outW
            streamConfig.height = outH
            shouldCompositeCamera = needComp && config.cameraEnabled

        case .display, .cameraOnly:
            guard let displayOption = config.selectedDisplay,
                  let scDisplay = content.displays.first(where: { $0.displayID == displayOption.id }) else {
                throw RecorderError.noDisplaySelected
            }
            let needComp = (config.canvasTheme != .none) || config.autoZoomOnClicks
            var allExcluded = excludedWindows
            if needComp, let bubble = cameraBubbleWindow {
                allExcluded.append(bubble)
            }
            filter = Self.makeDisplayFilter(
                scDisplay: scDisplay,
                content: content,
                excludedWindows: allExcluded,
                excludedBundleIDs: config.excludedAppBundleIDs
            )
            outW = displayOption.pixelWidth
            outH = displayOption.pixelHeight
            streamConfig.width = outW
            streamConfig.height = outH
            shouldCompositeCamera = needComp && config.cameraEnabled
        }

        streamConfig.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(frameRate))
        streamConfig.pixelFormat = kCVPixelFormatType_32BGRA
        streamConfig.showsCursor = true
        streamConfig.queueDepth = 6
        streamConfig.capturesAudio = systemAudioEnabled
        if systemAudioEnabled {
            streamConfig.sampleRate = 48000
            streamConfig.channelCount = 2
            streamConfig.excludesCurrentProcessAudio = true
        }

        let comp = VideoCompositor(
            outputWidth: outW,
            outputHeight: outH,
            canvasTheme: config.canvasTheme,
            canvasPadding: CGFloat(config.canvasPadding),
            autoZoomEnabled: config.autoZoomOnClicks,
            compositeCamera: shouldCompositeCamera,
            bubbleShape: config.bubbleShape,
            bubbleSize: config.bubbleSize,
            cameraManager: cameraManager
        )
        self.activeCompositor = comp

        try pipeline.configure(
            pixelWidth: outW,
            pixelHeight: outH,
            frameRate: frameRate,
            audioEnabled: audioEnabled,
            compositor: comp
        )

        let mixerRef = self.audioMixer
        let proxy = StreamOutputProxy(
            onVideo: { sb in
                activePipeline.enqueueVideoBuffer(sb)
            },
            onAudio: { sb in
                mixerRef?.pushSystemSample(sb)
            },
            onError: { [weak self] err in
                Task { @MainActor in
                    self?.handleUnexpectedStreamError(err)
                }
            }
        )
        self.streamOutput = proxy

        let scStream = SCStream(filter: filter, configuration: streamConfig, delegate: proxy)
        try scStream.addStreamOutput(proxy, type: .screen, sampleHandlerQueue: videoQueue)
        if systemAudioEnabled {
            try scStream.addStreamOutput(proxy, type: .audio, sampleHandlerQueue: streamAudioQueue)
        }

        try await scStream.startCapture()
        self.stream = scStream

        isRecording = true
        isPaused = false
        elapsedSeconds = 0
        accumulatedDuration = 0
        activeSegmentStart = Date()
        startUITimer()
    }

    private static func makeDisplayFilter(
        scDisplay: SCDisplay,
        content: SCShareableContent,
        excludedWindows: [NSWindow],
        excludedBundleIDs: Set<String>
    ) -> SCContentFilter {
        let excludedWindowIDs = Set(excludedWindows.map { CGWindowID($0.windowNumber) })
        let scExcludedWindows = content.windows.filter { win in
            if excludedWindowIDs.contains(win.windowID) { return true }
            if let bid = win.owningApplication?.bundleIdentifier, excludedBundleIDs.contains(bid) {
                return true
            }
            return false
        }
        return SCContentFilter(display: scDisplay, excludingWindows: scExcludedWindows)
    }

    func setMicMuted(_ muted: Bool) {
        audioMixer?.setMicMuted(muted)
    }

    func updateAudioGains(micVolume: Double, systemVolume: Double, voiceIsolation: Bool) {
        audioMixer?.updateGains(
            micVolume: Float(micVolume),
            systemVolume: Float(systemVolume),
            voiceIsolation: voiceIsolation
        )
    }

    func togglePause() {
        guard isRecording else { return }
        let nowHost = CMClockGetTime(CMClockGetHostTimeClock())
        if isPaused {
            let mixerRef = audioMixer
            pipeline.setPaused(false, atHostTime: nowHost) {
                mixerRef?.reset()
            }
            isPaused = false
            activeSegmentStart = Date()
            startUITimer()
        } else {
            pipeline.setPaused(true, atHostTime: nowHost)
            if let start = activeSegmentStart {
                accumulatedDuration += Date().timeIntervalSince(start)
            }
            activeSegmentStart = nil
            elapsedSeconds = accumulatedDuration
            isPaused = true
            stopUITimer()
        }
    }

    func stopAndSave(to destinationURL: URL) async throws -> RecordingItem {
        guard isRecording else { throw RecorderError.missingOutputFile }

        let finalDuration: TimeInterval
        if let start = activeSegmentStart, !isPaused {
            finalDuration = accumulatedDuration + Date().timeIntervalSince(start)
        } else {
            finalDuration = accumulatedDuration
        }

        stopUITimer()
        isRecording = false
        isPaused = false

        cameraManager?.setRecordingHandler(nil)
        micCapture?.setSampleHandler(nil)
        if let activeStream = stream {
            try? await activeStream.stopCapture()
        }
        stream = nil
        streamOutput = nil
        audioMixer = nil
        activeCompositor = nil

        let finishedTempURL = try await pipeline.finish()

        do {
            try FileManager.default.moveItem(at: finishedTempURL, to: destinationURL)
        } catch {
            try FileManager.default.copyItem(at: finishedTempURL, to: destinationURL)
            try? FileManager.default.removeItem(at: finishedTempURL)
        }

        let attrs = try? FileManager.default.attributesOfItem(atPath: destinationURL.path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0

        return RecordingItem(
            url: destinationURL,
            createdAt: Date(),
            duration: max(finalDuration, 0.1),
            fileSizeBytes: size
        )
    }

    func discardRecording() async {
        guard isRecording else { return }
        stopUITimer()
        isRecording = false
        isPaused = false
        elapsedSeconds = 0

        cameraManager?.setRecordingHandler(nil)
        micCapture?.setSampleHandler(nil)
        if let activeStream = stream {
            try? await activeStream.stopCapture()
        }
        stream = nil
        streamOutput = nil
        audioMixer = nil
        activeCompositor = nil

        await pipeline.cancel()
    }

    private func handleUnexpectedStreamError(_ error: Error) {
        guard isRecording else { return }
        Task {
            await discardRecording()
            onUnexpectedStop?(error)
        }
    }

    private func startUITimer() {
        stopUITimer()
        uiTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self = self, self.isRecording, !self.isPaused, let start = self.activeSegmentStart else { return }
                self.elapsedSeconds = self.accumulatedDuration + Date().timeIntervalSince(start)
            }
        }
    }

    private func stopUITimer() {
        uiTimer?.invalidate()
        uiTimer = nil
    }
}

private final class StreamOutputProxy: NSObject, SCStreamOutput, SCStreamDelegate {
    private let onVideo: (CMSampleBuffer) -> Void
    private let onAudio: (CMSampleBuffer) -> Void
    private let onError: (Error) -> Void

    init(
        onVideo: @escaping (CMSampleBuffer) -> Void,
        onAudio: @escaping (CMSampleBuffer) -> Void,
        onError: @escaping (Error) -> Void
    ) {
        self.onVideo = onVideo
        self.onAudio = onAudio
        self.onError = onError
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        if type == .screen {
            onVideo(sampleBuffer)
        } else if type == .audio {
            onAudio(sampleBuffer)
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        onError(error)
    }
}
