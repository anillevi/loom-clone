import Foundation

struct RecordingItem: Identifiable, Hashable {
    let id = UUID()
    let url: URL
    let createdAt: Date
    let duration: TimeInterval
    let fileSizeBytes: Int64

    var fileName: String { url.lastPathComponent }

    var formattedDuration: String {
        let totalSeconds = max(0, Int(duration.rounded()))
        let mins = totalSeconds / 60
        let secs = totalSeconds % 60
        return String(format: "%02d:%02d", mins, secs)
    }

    var formattedFileSize: String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: fileSizeBytes)
    }
}
