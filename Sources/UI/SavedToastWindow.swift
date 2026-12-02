import AppKit
import SwiftUI

final class SavedToastWindow: NSPanel {
    private var dismissWorkItem: DispatchWorkItem?

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 356, height: 126),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        sharingType = .none
    }

    func show(item: RecordingItem, onOpen: @escaping () -> Void, onReveal: @escaping () -> Void) {
        dismissWorkItem?.cancel()

        let view = SavedToastView(
            item: item,
            onOpen: { [weak self] in
                onOpen()
                self?.close()
            },
            onReveal: { [weak self] in
                onReveal()
                self?.close()
            },
            onCopyPath: {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(item.url.path, forType: .string)
            },
            onClose: { [weak self] in
                self?.close()
            }
        )

        let hosting = NSHostingView(rootView: view)
        hosting.frame = NSRect(x: 0, y: 0, width: 356, height: 126)
        contentView = hosting

        if let screen = NSScreen.main ?? NSScreen.screens.first {
            let vf = screen.visibleFrame
            setFrameOrigin(NSPoint(x: vf.maxX - 376, y: vf.maxY - 144))
        }

        orderFrontRegardless()

        let itemWork = DispatchWorkItem { [weak self] in
            self?.close()
        }
        dismissWorkItem = itemWork
        DispatchQueue.main.asyncAfter(deadline: .now() + 14, execute: itemWork)
    }
}

private final class CopyButtonState: ObservableObject {
    @Published var copied = false
}

private struct SavedToastView: View {
    let item: RecordingItem
    let onOpen: () -> Void
    let onReveal: () -> Void
    let onCopyPath: () -> Void
    let onClose: () -> Void

    @ObservedObject private var copyState = CopyButtonState()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill(Color.green.opacity(0.2))
                        .frame(width: 30, height: 30)
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 18))
                        .foregroundColor(.green)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text("Saved MP4 to Desktop")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.white)
                    Text("\(item.fileName) · \(item.formattedDuration) · \(item.formattedFileSize)")
                        .font(.system(size: 11))
                        .foregroundColor(.white.opacity(0.7))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer()

                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(.white.opacity(0.6))
                        .frame(width: 22, height: 22)
                        .background(Color.white.opacity(0.08))
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 8) {
                Button(action: onOpen) {
                    Label("Open Video", systemImage: "play.fill")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(Color(red: 0.39, green: 0.31, blue: 0.96))
                        .cornerRadius(7)
                }
                .buttonStyle(.plain)

                Button(action: onReveal) {
                    Label("Show in Finder", systemImage: "folder")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(.white.opacity(0.92))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.white.opacity(0.12))
                        .cornerRadius(7)
                }
                .buttonStyle(.plain)

                Button(action: {
                    onCopyPath()
                    copyState.copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copyState.copied = false }
                }) {
                    Label(copyState.copied ? "Copied" : "Copy Path", systemImage: copyState.copied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(.white.opacity(0.92))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.white.opacity(0.12))
                        .cornerRadius(7)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .frame(width: 356, height: 126)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(red: 0.11, green: 0.11, blue: 0.15).opacity(0.96))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
                )
        )
    }
}
