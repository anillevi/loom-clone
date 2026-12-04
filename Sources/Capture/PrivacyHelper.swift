import Foundation

/// Hides and restores macOS Desktop icons during recording (CleanShot X style).
final class PrivacyHelper {
    private var didHideDesktopIcons = false

    func hideDesktopIconsIfNeeded(enabled: Bool) {
        guard enabled, !didHideDesktopIcons else { return }
        // Check current Finder CreateDesktop setting (defaults to true when unset)
        let current = readFinderCreateDesktop()
        guard current != false else { return }

        runProcess("/usr/bin/defaults", ["write", "com.apple.finder", "CreateDesktop", "-bool", "false"])
        runProcess("/usr/bin/killall", ["Finder"])
        didHideDesktopIcons = true
    }

    func restoreDesktopIconsIfNeeded() {
        guard didHideDesktopIcons else { return }
        runProcess("/usr/bin/defaults", ["write", "com.apple.finder", "CreateDesktop", "-bool", "true"])
        runProcess("/usr/bin/killall", ["Finder"])
        didHideDesktopIcons = false
    }

    private func readFinderCreateDesktop() -> Bool? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
        proc.arguments = ["read", "com.apple.finder", "CreateDesktop"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = Pipe()
        do {
            try proc.run()
            proc.waitUntilExit()
            guard proc.terminationStatus == 0 else { return nil }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let str = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if str == "0" || str == "false" { return false }
            if str == "1" || str == "true" { return true }
            return nil
        } catch {
            return nil
        }
    }

    private func runProcess(_ path: String, _ args: [String]) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: path)
        proc.arguments = args
        proc.standardOutput = Pipe()
        proc.standardError = Pipe()
        try? proc.run()
        proc.waitUntilExit()
    }
}
