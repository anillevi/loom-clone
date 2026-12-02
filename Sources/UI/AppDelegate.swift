import AppKit
import Combine
import SwiftUI

@MainActor
final class AppState: ObservableObject {
    @Published var recentRecordings: [RecordingItem] = []
    @Published var statusError: String?
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let config = RecordingConfig()
    private let permissions = PermissionManager()
    private let cameraManager = CameraManager()
    private let micCapture = MicCapture()
    private let recorder = ScreenRecorder()
    private let appState = AppState()

    private var setupWindow: NSWindow?
    private var cameraBubbleWindow: CameraBubbleWindow?
    private var controlDockWindow: ControlDockWindow?
    private var countdownWindow: CountdownWindow?
    private var savedToastWindow: SavedToastWindow?

    private var statusItem: NSStatusItem?
    private var toggleRecordMenuItem: NSMenuItem?
    private var pauseMenuItem: NSMenuItem?

    private var cancellables = Set<AnyCancellable>()
    private var countdownTask: Task<Void, Never>?
    private var isStartingRecording = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        setupMainMenu()
        setupStatusBar()
        setupWindows()
        bindState()

        recorder.onUnexpectedStop = { [weak self] error in
            guard let self = self else { return }
            self.controlDockWindow?.orderOut(nil)
            self.appState.statusError = "Recording stopped unexpectedly: \(error.localizedDescription)"
            self.showSetupWindow()
            self.updateStatusBarAppearance()
        }

        Task {
            await refreshPermissionsAndDevices()
            syncCameraBubble()
            syncMicMonitor()
        }

        showSetupWindow()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !recorder.isRecording && !isStartingRecording {
            showSetupWindow()
        }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        cameraManager.stop()
        micCapture.stop()
    }

    // MARK: - Setup & Bindings

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Show LoomClone Setup", action: #selector(handleShowSetup), keyEquivalent: ",")
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: "Quit LoomClone", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let recordMenuItem = NSMenuItem()
        let recordMenu = NSMenu(title: "Recording")
        let startStop = NSMenuItem(title: "Start / Stop Recording", action: #selector(handleMenuToggleRecord), keyEquivalent: "R")
        startStop.keyEquivalentModifierMask = [.command, .shift]
        recordMenu.addItem(startStop)
        recordMenuItem.submenu = recordMenu
        mainMenu.addItem(recordMenuItem)

        NSApp.mainMenu = mainMenu
    }

    private func setupStatusBar() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem = item

        let menu = NSMenu()
        let toggleItem = NSMenuItem(title: "Start Recording", action: #selector(handleMenuToggleRecord), keyEquivalent: "")
        menu.addItem(toggleItem)
        toggleRecordMenuItem = toggleItem

        let pauseItem = NSMenuItem(title: "Pause Recording", action: #selector(handleMenuPause), keyEquivalent: "")
        pauseItem.isHidden = true
        menu.addItem(pauseItem)
        pauseMenuItem = pauseItem

        menu.addItem(NSMenuItem.separator())
        menu.addItem(withTitle: "Toggle Camera Bubble", action: #selector(handleToggleCameraBubble), keyEquivalent: "")
        menu.addItem(withTitle: "Show Setup Window", action: #selector(handleShowSetup), keyEquivalent: "")
        menu.addItem(withTitle: "Open Desktop Folder", action: #selector(handleOpenDesktop), keyEquivalent: "")
        menu.addItem(NSMenuItem.separator())
        menu.addItem(withTitle: "Quit LoomClone", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        item.menu = menu
        updateStatusBarAppearance()
    }

    private func setupWindows() {
        let rootView = SetupRootContainer(
            config: config,
            permissions: permissions,
            micCapture: micCapture,
            recorder: recorder,
            appState: appState,
            onStartRecording: { [weak self] in
                self?.startRecordingFlow()
            },
            onRefreshDevices: { [weak self] in
                Task { await self?.refreshPermissionsAndDevices() }
            },
            onOpenRecording: { item in
                NSWorkspace.shared.open(item.url)
            },
            onRevealRecording: { item in
                NSWorkspace.shared.activateFileViewerSelecting([item.url])
            }
        )

        let hostingController = NSHostingController(rootView: rootView)
        if #available(macOS 13.0, *) {
            hostingController.sizingOptions = [.preferredContentSize]
        }

        let window = NSWindow(contentViewController: hostingController)
        window.title = "LoomClone"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.styleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
        window.isMovableByWindowBackground = true
        window.backgroundColor = NSColor(calibratedRed: 0.09, green: 0.09, blue: 0.13, alpha: 1.0)
        window.appearance = NSAppearance(named: .darkAqua)
        window.isReleasedWhenClosed = false
        window.sharingType = .none
        window.delegate = self
        window.center()
        setupWindow = window

        let bubble = CameraBubbleWindow(
            previewLayer: cameraManager.previewLayer,
            diameter: config.bubbleSize.diameter
        )
        bubble.placeDefault(on: config.selectedDisplayID)
        cameraBubbleWindow = bubble

        let dock = ControlDockWindow(
            onStop: { [weak self] in self?.stopRecordingFlow() },
            onTogglePause: { [weak self] in self?.togglePauseFlow() },
            onToggleCamera: { [weak self] in self?.toggleCameraBubble() },
            onCycleBubbleSize: { [weak self] in self?.cycleBubbleSize() },
            onToggleMicMute: { [weak self] in self?.toggleMicMute() },
            onDiscard: { [weak self] in self?.discardRecordingFlow() }
        )
        controlDockWindow = dock

        countdownWindow = CountdownWindow()
        savedToastWindow = SavedToastWindow()
    }

    private func bindState() {
        config.$cameraEnabled
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.syncCameraBubble()
            }
            .store(in: &cancellables)

        config.$selectedCameraID
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.syncCameraBubble()
            }
            .store(in: &cancellables)

        config.$mirrorCamera
            .receive(on: DispatchQueue.main)
            .sink { [weak self] mirrored in
                self?.cameraManager.setMirrored(mirrored)
            }
            .store(in: &cancellables)

        config.$bubbleSize
            .receive(on: DispatchQueue.main)
            .sink { [weak self] size in
                self?.cameraBubbleWindow?.updateDiameter(size.diameter)
                self?.controlDockWindow?.dockState.bubbleSize = size
            }
            .store(in: &cancellables)

        config.$micEnabled
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.syncMicMonitor()
            }
            .store(in: &cancellables)

        config.$selectedMicID
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.syncMicMonitor()
            }
            .store(in: &cancellables)

        recorder.$elapsedSeconds
            .receive(on: DispatchQueue.main)
            .sink { [weak self] elapsed in
                self?.controlDockWindow?.dockState.elapsedSeconds = elapsed
                self?.updateStatusBarAppearance()
            }
            .store(in: &cancellables)

        recorder.$isPaused
            .receive(on: DispatchQueue.main)
            .sink { [weak self] paused in
                self?.controlDockWindow?.dockState.isPaused = paused
                self?.pauseMenuItem?.title = paused ? "Resume Recording" : "Pause Recording"
                self?.updateStatusBarAppearance()
            }
            .store(in: &cancellables)
    }

    // MARK: - Permissions & Devices

    private func refreshPermissionsAndDevices() async {
        permissions.refreshAll()

        if config.cameraEnabled && permissions.cameraStatus == .notDetermined {
            _ = await permissions.requestCamera()
        }
        if config.micEnabled && permissions.microphoneStatus == .notDetermined {
            _ = await permissions.requestMicrophone()
        }

        config.refreshMediaDevices()
        await config.refreshDisplays()
        syncCameraBubble()
        syncMicMonitor()
    }

    private func syncCameraBubble() {
        controlDockWindow?.dockState.cameraEnabled = config.cameraEnabled
        guard config.cameraEnabled, permissions.cameraStatus == .granted else {
            cameraBubbleWindow?.orderOut(nil)
            cameraManager.stop()
            return
        }
        cameraManager.start(device: config.selectedCamera, mirrored: config.mirrorCamera)
        cameraBubbleWindow?.updateDiameter(config.bubbleSize.diameter, animated: false)
        cameraBubbleWindow?.orderFrontRegardless()
    }

    private func syncMicMonitor() {
        guard config.micEnabled, permissions.microphoneStatus == .granted else {
            if !recorder.isRecording {
                micCapture.stop()
            }
            return
        }
        micCapture.start(device: config.selectedMic)
    }

    // MARK: - Recording Flows

    private func startRecordingFlow() {
        guard !recorder.isRecording, !isStartingRecording else { return }
        appState.statusError = nil

        Task {
            permissions.refreshAll()

            if !permissions.screenRecordingGranted {
                permissions.requestScreenRecording()
                permissions.refreshAll()
                if !permissions.screenRecordingGranted {
                    appState.statusError = "Screen Recording permission is required. Enable LoomClone in System Settings → Privacy & Security → Screen & System Audio Recording, then click Refresh."
                    return
                }
            }

            if config.cameraEnabled && permissions.cameraStatus == .notDetermined {
                _ = await permissions.requestCamera()
            }
            if config.micEnabled && permissions.microphoneStatus == .notDetermined {
                _ = await permissions.requestMicrophone()
            }

            await config.refreshDisplays()
            config.refreshMediaDevices()

            guard let displayOption = config.selectedDisplay else {
                appState.statusError = "No display available to capture. Please grant Screen Recording permission and click Refresh."
                return
            }

            isStartingRecording = true
            setupWindow?.orderOut(nil)
            syncCameraBubble()
            syncMicMonitor()

            if config.countdownSeconds > 0 {
                for sec in stride(from: config.countdownSeconds, through: 1, by: -1) {
                    if Task.isCancelled || !isStartingRecording {
                        countdownWindow?.orderOut(nil)
                        return
                    }
                    countdownWindow?.show(count: sec, on: displayOption.id)
                    try? await Task.sleep(nanoseconds: 900_000_000)
                }
                countdownWindow?.orderOut(nil)
            }

            guard isStartingRecording else { return }

            let excluded: [NSWindow] = [
                setupWindow,
                controlDockWindow,
                countdownWindow,
                savedToastWindow
            ].compactMap { $0 }

            let micActive = config.micEnabled && permissions.microphoneStatus == .granted && config.selectedMic != nil

            do {
                try await recorder.startRecording(
                    displayOption: displayOption,
                    excludedWindows: excluded,
                    frameRate: config.frameRate.rawValue,
                    micCapture: micCapture,
                    micEnabled: micActive,
                    systemAudioEnabled: config.systemAudioEnabled
                )

                controlDockWindow?.dockState.elapsedSeconds = 0
                controlDockWindow?.dockState.isPaused = false
                controlDockWindow?.dockState.isSaving = false
                controlDockWindow?.dockState.cameraEnabled = config.cameraEnabled
                controlDockWindow?.dockState.bubbleSize = config.bubbleSize
                controlDockWindow?.dockState.micAvailableInSession = micActive
                controlDockWindow?.dockState.isMicMuted = false
                controlDockWindow?.placeBottomCenter(on: displayOption.id)
                controlDockWindow?.orderFrontRegardless()

                isStartingRecording = false
                updateStatusBarAppearance()
            } catch {
                isStartingRecording = false
                appState.statusError = "Failed to start recording: \(error.localizedDescription)"
                showSetupWindow()
                updateStatusBarAppearance()
            }
        }
    }

    private func stopRecordingFlow() {
        guard recorder.isRecording else { return }
        controlDockWindow?.dockState.isSaving = true

        Task {
            do {
                let item = try await recorder.stopAndSaveToDesktop()
                controlDockWindow?.orderOut(nil)
                controlDockWindow?.dockState.isSaving = false
                appState.recentRecordings.insert(item, at: 0)
                updateStatusBarAppearance()

                savedToastWindow?.show(
                    item: item,
                    onOpen: { NSWorkspace.shared.open(item.url) },
                    onReveal: { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
                )
            } catch {
                controlDockWindow?.orderOut(nil)
                controlDockWindow?.dockState.isSaving = false
                appState.statusError = "Failed to save MP4: \(error.localizedDescription)"
                showSetupWindow()
                updateStatusBarAppearance()
            }
        }
    }

    private func discardRecordingFlow() {
        guard recorder.isRecording else { return }
        Task {
            await recorder.discardRecording()
            controlDockWindow?.orderOut(nil)
            updateStatusBarAppearance()
            showSetupWindow()
        }
    }

    private func togglePauseFlow() {
        recorder.togglePause()
    }

    private func toggleCameraBubble() {
        config.cameraEnabled.toggle()
    }

    private func cycleBubbleSize() {
        let all = BubbleSize.allCases
        if let idx = all.firstIndex(of: config.bubbleSize) {
            config.bubbleSize = all[(idx + 1) % all.count]
        }
    }

    private func toggleMicMute() {
        guard let dockState = controlDockWindow?.dockState else { return }
        dockState.isMicMuted.toggle()
        recorder.setMicMuted(dockState.isMicMuted)
    }

    // MARK: - UI & Menu Actions

    private func showSetupWindow() {
        setupWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func updateStatusBarAppearance() {
        guard let button = statusItem?.button else { return }

        if recorder.isRecording {
            let total = max(0, Int(recorder.elapsedSeconds))
            let timeStr = String(format: " %02d:%02d", total / 60, total % 60)
            let symbolName = recorder.isPaused ? "pause.circle.fill" : "record.circle.fill"
            let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: "Recording")
            let tintColor: NSColor = recorder.isPaused ? .systemYellow : .systemRed
            let config = NSImage.SymbolConfiguration(paletteColors: [tintColor])
            button.image = img?.withSymbolConfiguration(config)
            button.title = timeStr

            toggleRecordMenuItem?.title = "Stop & Save MP4"
            pauseMenuItem?.isHidden = false
        } else {
            let img = NSImage(systemSymbolName: "record.circle", accessibilityDescription: "LoomClone")
            img?.isTemplate = true
            button.image = img
            button.title = ""

            toggleRecordMenuItem?.title = "Start Recording"
            pauseMenuItem?.isHidden = true
        }
    }

    @objc private func handleMenuToggleRecord() {
        if recorder.isRecording {
            stopRecordingFlow()
        } else if !isStartingRecording {
            startRecordingFlow()
        }
    }

    @objc private func handleMenuPause() {
        togglePauseFlow()
    }

    @objc private func handleToggleCameraBubble() {
        toggleCameraBubble()
    }

    @objc private func handleShowSetup() {
        showSetupWindow()
    }

    @objc private func handleOpenDesktop() {
        if let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first {
            NSWorkspace.shared.open(desktop)
        }
    }
}

private struct SetupRootContainer: View {
    @ObservedObject var config: RecordingConfig
    @ObservedObject var permissions: PermissionManager
    @ObservedObject var micCapture: MicCapture
    @ObservedObject var recorder: ScreenRecorder
    @ObservedObject var appState: AppState

    let onStartRecording: () -> Void
    let onRefreshDevices: () -> Void
    let onOpenRecording: (RecordingItem) -> Void
    let onRevealRecording: (RecordingItem) -> Void

    var body: some View {
        SetupWindowView(
            config: config,
            permissions: permissions,
            micCapture: micCapture,
            recorder: recorder,
            recentRecordings: appState.recentRecordings,
            statusError: appState.statusError,
            onStartRecording: onStartRecording,
            onRefreshDevices: onRefreshDevices,
            onOpenRecording: onOpenRecording,
            onRevealRecording: onRevealRecording
        )
    }
}
