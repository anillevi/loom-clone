import Foundation
import Speech

struct TranscriptSegment: Identifiable, Hashable {
    let id = UUID()
    let startTime: TimeInterval
    let duration: TimeInterval
    let text: String
}

struct TranscriptResult {
    let fullText: String
    let segments: [TranscriptSegment]

    func toSRT() -> String {
        var lines: [String] = []
        for (idx, seg) in segments.enumerated() {
            lines.append("\(idx + 1)")
            let startStr = Self.formatSRTTime(seg.startTime)
            let endStr = Self.formatSRTTime(seg.startTime + max(0.2, seg.duration))
            lines.append("\(startStr) --> \(endStr)")
            lines.append(seg.text)
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    private static func formatSRTTime(_ seconds: TimeInterval) -> String {
        let clamped = max(0, seconds)
        let hrs = Int(clamped) / 3600
        let mins = (Int(clamped) % 3600) / 60
        let secs = Int(clamped) % 60
        let ms = Int((clamped.truncatingRemainder(dividingBy: 1.0)) * 1000.0)
        return String(format: "%02d:%02d:%02d,%03d", hrs, mins, secs, ms)
    }
}

enum TranscriptionError: LocalizedError {
    case permissionDenied
    case recognizerUnavailable
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "Speech Recognition permission is required for local transcription."
        case .recognizerUnavailable:
            return "Speech recognizer is unavailable for the current locale."
        case .failed(let msg):
            return "Transcription failed: \(msg)"
        }
    }
}

/// On-device Speech-to-Text transcription and SRT caption generator using Apple Speech.
struct TranscriptionManager {
    static func transcribe(videoURL: URL) async throws -> TranscriptResult {
        let authStatus: SFSpeechRecognizerAuthorizationStatus = await withCheckedContinuation { cont in
            let current = SFSpeechRecognizer.authorizationStatus()
            if current == .authorized {
                cont.resume(returning: .authorized)
            } else {
                SFSpeechRecognizer.requestAuthorization { status in
                    cont.resume(returning: status)
                }
            }
        }
        guard authStatus == .authorized else {
            throw TranscriptionError.permissionDenied
        }

        guard let recognizer = SFSpeechRecognizer(locale: Locale.current) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US")),
              recognizer.isAvailable else {
            throw TranscriptionError.recognizerUnavailable
        }

        let request = SFSpeechURLRecognitionRequest(url: videoURL)
        request.shouldReportPartialResults = false
        if recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        }
        if #available(macOS 13.0, *) {
            request.addsPunctuation = true
        }

        return try await withCheckedThrowingContinuation { continuation in
            var resumed = false
            recognizer.recognitionTask(with: request) { result, error in
                guard !resumed else { return }
                if let error = error {
                    resumed = true
                    continuation.resume(throwing: TranscriptionError.failed(error.localizedDescription))
                    return
                }
                guard let result = result, result.isFinal else { return }
                resumed = true

                let fullText = result.bestTranscription.formattedString
                let grouped = groupWordSegments(result.bestTranscription.segments)
                continuation.resume(returning: TranscriptResult(fullText: fullText, segments: grouped))
            }
        }
    }

    /// Groups word-level speech segments into readable 6–9 word subtitle chunks.
    private static func groupWordSegments(_ words: [SFTranscriptionSegment]) -> [TranscriptSegment] {
        guard !words.isEmpty else { return [] }
        var chunks: [TranscriptSegment] = []
        var buffer: [SFTranscriptionSegment] = []

        func flush() {
            guard let first = buffer.first, let last = buffer.last else { return }
            let start = first.timestamp
            let end = last.timestamp + max(0.25, last.duration)
            let text = buffer.map { $0.substring }.joined(separator: " ")
            chunks.append(TranscriptSegment(startTime: start, duration: max(0.3, end - start), text: text))
            buffer.removeAll()
        }

        for word in words {
            if let prev = buffer.last {
                let gap = word.timestamp - (prev.timestamp + prev.duration)
                if buffer.count >= 8 || gap > 0.85 {
                    flush()
                }
            }
            buffer.append(word)
        }
        flush()
        return chunks
    }
}
