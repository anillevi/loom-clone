import AppKit
import AVFoundation
import AVKit
import SwiftUI

@MainActor
final class EditorViewModel: ObservableObject {
    @Published var item: RecordingItem
    @Published var totalDuration: Double = 1.0
    @Published var trimStart: Double = 0.0
    @Published var trimEnd: Double = 1.0
    @Published var exportPreset: ExportPresetOption = .original

    @Published var isBusy = false
    @Published var statusMessage: String?
    @Published var errorMessage: String?

    @Published var transcriptText: String = ""
    @Published var transcriptSegments: [TranscriptSegment] = []

    @Published var showCloudSettings = false
    @Published var cloudEndpoint: String
    @Published var cloudBucket: String
    @Published var cloudRegion: String
    @Published var cloudPublicBaseURL: String
    @Published var cloudAccessKey: String
    @Published var cloudSecretKey: String
    @Published var uploadedLink: String?

    let player: AVPlayer

    init(item: RecordingItem) {
        self.item = item
        self.player = AVPlayer(url: item.url)

        let cloud = CloudUploadConfig.load()
        self.cloudEndpoint = cloud.endpoint
        self.cloudBucket = cloud.bucket
        self.cloudRegion = cloud.region
        self.cloudPublicBaseURL = cloud.publicBaseURL
        self.cloudAccessKey = cloud.accessKeyID
        self.cloudSecretKey = cloud.secretAccessKey

        Task {
            await loadDuration()
        }
    }

    func loadDuration() async {
        let asset = AVURLAsset(url: item.url)
        if let dur = try? await asset.load(.duration) {
            let secs = max(0.2, CMTimeGetSeconds(dur))
            totalDuration = secs
            trimStart = 0
            trimEnd = secs
        } else {
            totalDuration = max(0.2, item.duration)
            trimStart = 0
            trimEnd = totalDuration
        }
    }

    func seekPlayer(to seconds: Double) {
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func saveCloudConfig() {
        let cfg = CloudUploadConfig(
            endpoint: cloudEndpoint,
            bucket: cloudBucket,
            region: cloudRegion,
            publicBaseURL: cloudPublicBaseURL,
            accessKeyID: cloudAccessKey,
            secretAccessKey: cloudSecretKey
        )
        cfg.save()
        statusMessage = "Cloud settings saved to Keychain."
        errorMessage = nil
        showCloudSettings = false
    }

    func currentCloudConfig() -> CloudUploadConfig {
        CloudUploadConfig(
            endpoint: cloudEndpoint,
            bucket: cloudBucket,
            region: cloudRegion,
            publicBaseURL: cloudPublicBaseURL,
            accessKeyID: cloudAccessKey,
            secretAccessKey: cloudSecretKey
        )
    }
}

final class PostRecordingEditorWindow: NSWindow {
    private let viewModel: EditorViewModel

    init(
        item: RecordingItem,
        config: RecordingConfig,
        onNewRecordingProduced: @escaping (RecordingItem) -> Void
    ) {
        let vm = EditorViewModel(item: item)
        self.viewModel = vm

        let rootView = PostRecordingEditorView(
            vm: vm,
            config: config,
            onNewRecordingProduced: onNewRecordingProduced
        )
        let hosting = NSHostingController(rootView: rootView)

        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 760, height: 610),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )

        contentViewController = hosting
        title = "LoomClone Studio — \(item.fileName)"
        appearance = NSAppearance(named: .darkAqua)
        backgroundColor = NSColor(calibratedRed: 0.09, green: 0.09, blue: 0.13, alpha: 1.0)
        sharingType = .none
        isReleasedWhenClosed = false
        center()
    }

    override func close() {
        viewModel.player.pause()
        super.close()
    }
}

private struct AVPlayerRepresentable: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.player = player
        view.controlsStyle = .inline
        view.showsFullScreenToggleButton = true
        return view
    }

    func updateNSView(_ nsView: AVPlayerView, context: Context) {
        if nsView.player !== player {
            nsView.player = player
        }
    }
}

private struct PostRecordingEditorView: View {
    @ObservedObject var vm: EditorViewModel
    @ObservedObject var config: RecordingConfig
    let onNewRecordingProduced: (RecordingItem) -> Void

    private func formatSec(_ s: Double) -> String {
        let t = max(0, Int(s.rounded()))
        return String(format: "%02d:%02d", t / 60, t % 60)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Video Player
                AVPlayerRepresentable(player: vm.player)
                    .frame(height: 310)
                    .cornerRadius(12)
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
                    )

                if let msg = vm.statusMessage {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill").foregroundColor(.green)
                        Text(msg).font(.system(size: 12)).foregroundColor(.white)
                        Spacer()
                        if let link = vm.uploadedLink {
                            Button("Copy Link") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(link, forType: .string)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                    }
                    .padding(10)
                    .background(Color.green.opacity(0.14))
                    .cornerRadius(9)
                }

                if let err = vm.errorMessage {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundColor(.orange)
                        Text(err).font(.system(size: 12)).foregroundColor(.white)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.15))
                    .cornerRadius(9)
                }

                // Trim & Export Card
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label("Trim & Export", systemImage: "scissors")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.white)
                        Spacer()
                        Text("\(formatSec(vm.trimStart)) → \(formatSec(vm.trimEnd))")
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .foregroundColor(Color(red: 0.62, green: 0.54, blue: 1.0))
                    }

                    HStack(spacing: 12) {
                        Text("Start").font(.system(size: 11.5)).foregroundColor(.white.opacity(0.7)).frame(width: 36, alignment: .leading)
                        Slider(value: $vm.trimStart, in: 0...max(0.1, vm.trimEnd - 0.1), onEditingChanged: { _ in
                            vm.seekPlayer(to: vm.trimStart)
                        })
                    }

                    HStack(spacing: 12) {
                        Text("End").font(.system(size: 11.5)).foregroundColor(.white.opacity(0.7)).frame(width: 36, alignment: .leading)
                        Slider(value: $vm.trimEnd, in: min(vm.trimStart + 0.1, vm.totalDuration)...max(0.2, vm.totalDuration), onEditingChanged: { _ in
                            vm.seekPlayer(to: vm.trimEnd)
                        })
                    }

                    HStack(spacing: 8) {
                        Picker("Quality", selection: $vm.exportPreset) {
                            ForEach(ExportPresetOption.allCases) { p in
                                Text(p.rawValue).tag(p)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 175)

                        Button(action: exportMP4) {
                            Label("Save Trimmed MP4", systemImage: "square.and.arrow.down")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(vm.isBusy)

                        Button(action: exportGIF) {
                            Label("Export GIF", systemImage: "photo.on.rectangle.angled")
                                .font(.system(size: 12, weight: .medium))
                        }
                        .buttonStyle(.bordered)
                        .disabled(vm.isBusy)

                        Spacer()

                        Button(action: {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.writeObjects([vm.item.url as NSURL])
                            vm.statusMessage = "Copied video file to clipboard (⌘V to paste into Slack/Messages)."
                        }) {
                            Label("Copy File", systemImage: "doc.on.doc")
                                .font(.system(size: 12))
                        }
                        .buttonStyle(.bordered)

                        Button(action: {
                            NSWorkspace.shared.activateFileViewerSelecting([vm.item.url])
                        }) {
                            Image(systemName: "folder")
                        }
                        .buttonStyle(.bordered)
                        .help("Show in Finder")
                    }
                }
                .padding(12)
                .background(Color.white.opacity(0.055))
                .cornerRadius(11)

                // On-Device Transcription & Captions Card
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label("Local AI Transcription & Captions", systemImage: "captions.bubble")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.white)
                        Spacer()
                        Button(action: runTranscription) {
                            Label(vm.transcriptText.isEmpty ? "Transcribe Locally" : "Re-transcribe", systemImage: "waveform")
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(vm.isBusy)
                    }

                    if !vm.transcriptText.isEmpty {
                        Text(vm.transcriptText)
                            .font(.system(size: 12))
                            .foregroundColor(.white.opacity(0.9))
                            .textSelection(.enabled)
                            .padding(9)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.black.opacity(0.28))
                            .cornerRadius(8)

                        HStack(spacing: 8) {
                            Button("Copy Transcript") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(vm.transcriptText, forType: .string)
                                vm.statusMessage = "Transcript copied to clipboard."
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)

                            Button("Save .SRT Subtitles") {
                                saveSRT()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)

                            Button("Export MP4 with Burned Captions") {
                                burnCaptions()
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .disabled(vm.isBusy)
                        }
                    }
                }
                .padding(12)
                .background(Color.white.opacity(0.055))
                .cornerRadius(11)

                // Bring-Your-Own-Cloud Upload (S3 / Cloudflare R2)
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label("Bring-Your-Own-Cloud Link Sharing (S3 / R2)", systemImage: "icloud.and.arrow.up")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.white)
                        Spacer()
                        Button(vm.showCloudSettings ? "Hide Settings" : "Configure S3 / R2") {
                            vm.showCloudSettings.toggle()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button(action: uploadToCloud) {
                            Label("Upload & Copy Link", systemImage: "link")
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(vm.isBusy)
                    }

                    if vm.showCloudSettings {
                        VStack(spacing: 8) {
                            TextField("Endpoint (e.g. https://<id>.r2.cloudflarestorage.com)", text: $vm.cloudEndpoint)
                                .textFieldStyle(.roundedBorder)
                            HStack(spacing: 8) {
                                TextField("Bucket", text: $vm.cloudBucket).textFieldStyle(.roundedBorder)
                                TextField("Region (auto / us-east-1)", text: $vm.cloudRegion).textFieldStyle(.roundedBorder)
                            }
                            TextField("Public Base URL (optional, e.g. https://cdn.yoursite.com)", text: $vm.cloudPublicBaseURL)
                                .textFieldStyle(.roundedBorder)
                            HStack(spacing: 8) {
                                TextField("Access Key ID", text: $vm.cloudAccessKey).textFieldStyle(.roundedBorder)
                                SecureField("Secret Access Key", text: $vm.cloudSecretKey).textFieldStyle(.roundedBorder)
                            }
                            HStack {
                                Text("Keys are stored securely in macOS Keychain.")
                                    .font(.system(size: 10.5))
                                    .foregroundColor(.white.opacity(0.55))
                                Spacer()
                                Button("Save Cloud Settings") { vm.saveCloudConfig() }
                                    .buttonStyle(.borderedProminent)
                                    .controlSize(.small)
                            }
                        }
                        .padding(.top, 4)
                    }
                }
                .padding(12)
                .background(Color.white.opacity(0.055))
                .cornerRadius(11)
            }
            .padding(18)
        }
        .background(Color(red: 0.09, green: 0.09, blue: 0.13))
        .preferredColorScheme(.dark)
    }

    private func exportMP4() {
        vm.isBusy = true
        vm.errorMessage = nil
        vm.statusMessage = "Exporting MP4…"
        let dest = config.makeUniqueOutputURL(ext: "mp4", suffix: "-trimmed")
        Task {
            do {
                let url = try await VideoExporter.exportTrimmedMP4(
                    sourceURL: vm.item.url,
                    startSeconds: vm.trimStart,
                    endSeconds: vm.trimEnd,
                    preset: vm.exportPreset,
                    destinationURL: dest
                )
                let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
                let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
                let newItem = RecordingItem(url: url, createdAt: Date(), duration: max(0.1, vm.trimEnd - vm.trimStart), fileSizeBytes: size)
                onNewRecordingProduced(newItem)
                vm.statusMessage = "Saved \(url.lastPathComponent) (\(newItem.formattedFileSize))"
            } catch {
                vm.errorMessage = error.localizedDescription
                vm.statusMessage = nil
            }
            vm.isBusy = false
        }
    }

    private func exportGIF() {
        vm.isBusy = true
        vm.errorMessage = nil
        vm.statusMessage = "Generating animated GIF…"
        let dest = config.makeUniqueOutputURL(ext: "gif")
        Task {
            do {
                let url = try await VideoExporter.exportGIF(
                    sourceURL: vm.item.url,
                    startSeconds: vm.trimStart,
                    endSeconds: vm.trimEnd,
                    destinationURL: dest
                )
                vm.statusMessage = "Exported GIF: \(url.lastPathComponent)"
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } catch {
                vm.errorMessage = error.localizedDescription
                vm.statusMessage = nil
            }
            vm.isBusy = false
        }
    }

    private func runTranscription() {
        vm.isBusy = true
        vm.errorMessage = nil
        vm.statusMessage = "Transcribing on-device…"
        Task {
            do {
                let res = try await TranscriptionManager.transcribe(videoURL: vm.item.url)
                vm.transcriptText = res.fullText
                vm.transcriptSegments = res.segments
                vm.statusMessage = "Transcribed \(res.segments.count) caption segments locally."
            } catch {
                vm.errorMessage = error.localizedDescription
                vm.statusMessage = nil
            }
            vm.isBusy = false
        }
    }

    private func saveSRT() {
        let srtContent = TranscriptResult(fullText: vm.transcriptText, segments: vm.transcriptSegments).toSRT()
        let srtURL = vm.item.url.deletingPathExtension().appendingPathExtension("srt")
        do {
            try srtContent.write(to: srtURL, atomically: true, encoding: .utf8)
            vm.statusMessage = "Saved subtitles: \(srtURL.lastPathComponent)"
            NSWorkspace.shared.activateFileViewerSelecting([srtURL])
        } catch {
            vm.errorMessage = error.localizedDescription
        }
    }

    private func burnCaptions() {
        vm.isBusy = true
        vm.errorMessage = nil
        vm.statusMessage = "Burning captions into MP4…"
        let dest = config.makeUniqueOutputURL(ext: "mp4", suffix: "-captioned")
        Task {
            do {
                let url = try await VideoExporter.exportWithBurnedCaptions(
                    sourceURL: vm.item.url,
                    segments: vm.transcriptSegments,
                    destinationURL: dest
                )
                let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
                let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
                let newItem = RecordingItem(url: url, createdAt: Date(), duration: vm.totalDuration, fileSizeBytes: size)
                onNewRecordingProduced(newItem)
                vm.statusMessage = "Saved captioned video: \(url.lastPathComponent)"
            } catch {
                vm.errorMessage = error.localizedDescription
                vm.statusMessage = nil
            }
            vm.isBusy = false
        }
    }

    private func uploadToCloud() {
        let cfg = vm.currentCloudConfig()
        guard cfg.isConfigured else {
            vm.showCloudSettings = true
            vm.errorMessage = "Enter your S3 or Cloudflare R2 credentials first."
            return
        }
        vm.isBusy = true
        vm.errorMessage = nil
        vm.statusMessage = "Uploading to cloud bucket…"
        Task {
            do {
                let link = try await CloudUploader.upload(fileURL: vm.item.url, config: cfg)
                vm.uploadedLink = link.absoluteString
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(link.absoluteString, forType: .string)
                vm.statusMessage = "Uploaded! Share link copied to clipboard."
            } catch {
                vm.errorMessage = error.localizedDescription
                vm.statusMessage = nil
            }
            vm.isBusy = false
        }
    }
}
