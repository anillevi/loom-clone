import AppKit
import AVFoundation
import CoreMedia
import ImageIO
import QuartzCore
import UniformTypeIdentifiers

enum ExportPresetOption: String, CaseIterable, Identifiable {
    case original = "Original Quality"
    case hd1080 = "Compressed 1080p"
    case hd720 = "Compact 720p"

    var id: String { rawValue }

    var avPreset: String {
        switch self {
        case .original: return AVAssetExportPresetHighestQuality
        case .hd1080: return AVAssetExportPreset1920x1080
        case .hd720: return AVAssetExportPreset1280x720
        }
    }
}

enum ExportError: LocalizedError {
    case cannotCreateSession
    case exportFailed(String)
    case gifFailed(String)
    case noClips

    var errorDescription: String? {
        switch self {
        case .cannotCreateSession: return "Could not initialize AVAssetExportSession."
        case .exportFailed(let msg): return "Export failed: \(msg)"
        case .gifFailed(let msg): return "GIF export failed: \(msg)"
        case .noClips: return "Add at least two clips to stitch."
        }
    }
}

struct VideoExporter {
    /// Trims (start...end) and optionally re-encodes to a target quality preset.
    static func exportTrimmedMP4(
        sourceURL: URL,
        startSeconds: Double,
        endSeconds: Double,
        preset: ExportPresetOption,
        destinationURL: URL
    ) async throws -> URL {
        let asset = AVURLAsset(url: sourceURL)
        let duration = try await asset.load(.duration)
        let totalSecs = CMTimeGetSeconds(duration)
        let clampedStart = max(0, min(startSeconds, max(0, totalSecs - 0.1)))
        let clampedEnd = max(clampedStart + 0.1, min(endSeconds, totalSecs))

        try? FileManager.default.removeItem(at: destinationURL)

        let avPreset = (preset == .original) ? AVAssetExportPresetPassthrough : preset.avPreset
        guard let session = AVAssetExportSession(asset: asset, presetName: avPreset) else {
            throw ExportError.cannotCreateSession
        }

        session.outputURL = destinationURL
        session.outputFileType = .mp4
        session.shouldOptimizeForNetworkUse = true
        session.timeRange = CMTimeRange(
            start: CMTime(seconds: clampedStart, preferredTimescale: 600),
            end: CMTime(seconds: clampedEnd, preferredTimescale: 600)
        )

        await session.export()

        if session.status == .completed {
            return destinationURL
        }
        throw ExportError.exportFailed(session.error?.localizedDescription ?? "Unknown error")
    }

    /// Exports an animated GIF from a video range using ImageIO (no ffmpeg required).
    static func exportGIF(
        sourceURL: URL,
        startSeconds: Double,
        endSeconds: Double,
        fps: Double = 12,
        maxWidth: CGFloat = 800,
        destinationURL: URL
    ) async throws -> URL {
        let asset = AVURLAsset(url: sourceURL)
        let duration = try await asset.load(.duration)
        let totalSecs = CMTimeGetSeconds(duration)
        let start = max(0, min(startSeconds, max(0, totalSecs - 0.1)))
        let end = max(start + 0.1, min(endSeconds, totalSecs))
        let span = min(end - start, 45.0) // Guard memory for very long GIFs
        let frameCount = max(2, Int((span * fps).rounded()))
        let frameDelay = 1.0 / fps

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxWidth, height: maxWidth)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.04, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.04, preferredTimescale: 600)

        try? FileManager.default.removeItem(at: destinationURL)

        guard let dest = CGImageDestinationCreateWithURL(
            destinationURL as CFURL,
            UTType.gif.identifier as CFString,
            frameCount,
            nil
        ) else {
            throw ExportError.gifFailed("Could not create GIF destination.")
        }

        let fileProps: [String: Any] = [
            kCGImagePropertyGIFDictionary as String: [
                kCGImagePropertyGIFLoopCount as String: 0
            ]
        ]
        CGImageDestinationSetProperties(dest, fileProps as CFDictionary)

        let frameProps: [String: Any] = [
            kCGImagePropertyGIFDictionary as String: [
                kCGImagePropertyGIFDelayTime as String: frameDelay,
                kCGImagePropertyGIFUnclampedDelayTime as String: frameDelay
            ]
        ]

        var written = 0
        for i in 0..<frameCount {
            let t = start + Double(i) * frameDelay
            let cmTime = CMTime(seconds: t, preferredTimescale: 600)
            if let cgImg = try? generator.copyCGImage(at: cmTime, actualTime: nil) {
                CGImageDestinationAddImage(dest, cgImg, frameProps as CFDictionary)
                written += 1
            }
        }

        guard written > 0, CGImageDestinationFinalize(dest) else {
            throw ExportError.gifFailed("No frames could be written to GIF.")
        }
        return destinationURL
    }

    /// Stitches multiple MP4 clips sequentially into a single MP4.
    static func stitchClips(_ clipURLs: [URL], to destinationURL: URL) async throws -> URL {
        guard clipURLs.count >= 2 else { throw ExportError.noClips }

        let composition = AVMutableComposition()
        guard let compVideo = composition.addMutableTrack(
            withMediaType: .video,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) else {
            throw ExportError.exportFailed("Failed to create composition video track.")
        }
        let compAudio = composition.addMutableTrack(
            withMediaType: .audio,
            preferredTrackID: kCMPersistentTrackID_Invalid
        )

        var cursor = CMTime.zero
        for url in clipURLs {
            let asset = AVURLAsset(url: url)
            let dur = try await asset.load(.duration)
            let range = CMTimeRange(start: .zero, duration: dur)

            if let vTrack = try await asset.loadTracks(withMediaType: .video).first {
                try compVideo.insertTimeRange(range, of: vTrack, at: cursor)
            }
            if let aTrack = try await asset.loadTracks(withMediaType: .audio).first, let compAudio = compAudio {
                try? compAudio.insertTimeRange(range, of: aTrack, at: cursor)
            }
            cursor = CMTimeAdd(cursor, dur)
        }

        try? FileManager.default.removeItem(at: destinationURL)
        guard let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality) else {
            throw ExportError.cannotCreateSession
        }
        session.outputURL = destinationURL
        session.outputFileType = .mp4
        session.shouldOptimizeForNetworkUse = true

        await session.export()
        if session.status == .completed {
            return destinationURL
        }
        throw ExportError.exportFailed(session.error?.localizedDescription ?? "Stitch failed")
    }

    /// Burns timed captions into an MP4 using AVVideoCompositionCoreAnimationTool.
    static func exportWithBurnedCaptions(
        sourceURL: URL,
        segments: [TranscriptSegment],
        destinationURL: URL
    ) async throws -> URL {
        let asset = AVURLAsset(url: sourceURL)
        guard let videoTrack = try await asset.loadTracks(withMediaType: .video).first else {
            throw ExportError.exportFailed("No video track found.")
        }
        let naturalSize = try await videoTrack.load(.naturalSize)
        let duration = try await asset.load(.duration)

        let composition = AVMutableComposition()
        guard let compVideo = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw ExportError.exportFailed("Could not build composition.")
        }
        let fullRange = CMTimeRange(start: .zero, duration: duration)
        try compVideo.insertTimeRange(fullRange, of: videoTrack, at: .zero)

        if let audioTrack = try await asset.loadTracks(withMediaType: .audio).first,
           let compAudio = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
            try? compAudio.insertTimeRange(fullRange, of: audioTrack, at: .zero)
        }

        let parentLayer = CALayer()
        let videoLayer = CALayer()
        let bounds = CGRect(origin: .zero, size: naturalSize)
        parentLayer.frame = bounds
        videoLayer.frame = bounds
        parentLayer.addSublayer(videoLayer)

        let fontSize = max(24, min(52, naturalSize.height * 0.038))
        let captionBoxHeight = fontSize * 2.6

        for seg in segments {
            let textLayer = CATextLayer()
            textLayer.string = seg.text
            textLayer.font = NSFont.systemFont(ofSize: fontSize, weight: .bold)
            textLayer.fontSize = fontSize
            textLayer.alignmentMode = .center
            textLayer.isWrapped = true
            textLayer.foregroundColor = NSColor.white.cgColor
            textLayer.backgroundColor = NSColor.black.withAlphaComponent(0.68).cgColor
            textLayer.cornerRadius = 12
            textLayer.contentsScale = 2.0
            textLayer.frame = CGRect(
                x: naturalSize.width * 0.1,
                y: naturalSize.height * 0.06,
                width: naturalSize.width * 0.8,
                height: captionBoxHeight
            )
            textLayer.opacity = 0.0

            let show = CABasicAnimation(keyPath: "opacity")
            show.fromValue = 1.0
            show.toValue = 1.0
            show.beginTime = AVCoreAnimationBeginTimeAtZero + max(0.01, seg.startTime)
            show.duration = max(0.15, seg.duration)
            show.fillMode = .both
            show.isRemovedOnCompletion = true
            textLayer.add(show, forKey: "caption-\(seg.id)")

            parentLayer.addSublayer(textLayer)
        }

        let videoComp = AVMutableVideoComposition()
        videoComp.renderSize = naturalSize
        videoComp.frameDuration = CMTime(value: 1, timescale: 30)
        videoComp.animationTool = AVVideoCompositionCoreAnimationTool(
            postProcessingAsVideoLayer: videoLayer,
            in: parentLayer
        )

        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = fullRange
        let layerInstruction = AVMutableVideoCompositionLayerInstruction(assetTrack: compVideo)
        instruction.layerInstructions = [layerInstruction]
        videoComp.instructions = [instruction]

        try? FileManager.default.removeItem(at: destinationURL)
        guard let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality) else {
            throw ExportError.cannotCreateSession
        }
        session.videoComposition = videoComp
        session.outputURL = destinationURL
        session.outputFileType = .mp4
        session.shouldOptimizeForNetworkUse = true

        await session.export()
        if session.status == .completed {
            return destinationURL
        }
        throw ExportError.exportFailed(session.error?.localizedDescription ?? "Caption burn-in failed")
    }
}
