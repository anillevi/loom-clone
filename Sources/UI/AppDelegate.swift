import AppKit
import Combine
import SwiftUI

@MainActor
final class AppState: ObservableObject {
    @Published var recentRecordings: [RecordingItem] = []
    @Published var stagedClips: [RecordingItem] = []
    @Published var statusError: String?
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let config = RecordingConfig()
    private let permissions = PermissionManager()
    private let cameraManager = CameraManager()
    private let micCapture = MicCapture()
    private let recorder = ScreenRecorder()
    private let privacyHelper = PrivacyHelper()
    private let appState = AppState()
    private let tabState = SetupTabState()

    private var hotkeyManager: GlobalHotkeyManager?

    private var setupWindow: NSWindow?
    private var cameraBubbleWindow: CameraBubbleWindow?
    private var controlDockWindow: ControlDockWindow?
    private var countdownWindow: CountdownWindow?
    private var savedToastWindow: SavedToastWindow?
    private var presentationOverlayWindow: PresentationOverlayWindow?
    private var annotationOverlayWindow: AnnotationOverlayWindow?
    private var keystrokeOverlayWindow: KeystrokeOverlayWindow?
    private var regionSelectorWindow: RegionSelectorWindow?
    private var activeEditorWindow: PostRecordingEditorWindow?

    private var statusItem: NSStatusItem?
    private var toggleRecordMenuItem: NSMenuItem?
    private var pauseMenuItem: NSMenuItem?

    private var cancellables = Set<AnyCancellable>()
    private var isStartingRecording = false
    private var mutedAlertWorkItem: DispatchWorkItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        setupMainMenu()
        setupStatusBar()
        setupWindows()
        setupGlobalHotkeys()
        bindState()

        recorder.onUnexpectedStop = { [weak self] error in
            guard let self = self else { return }
            self.teardownRecordingOverlays()
            self.privacyHelper.restoreDesktopIconsIfNeeded()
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
        privacyHelper.restoreDesktopIconsIfNeeded()
        teardownRecordingOverlays()
        cameraManager.stop()
        micCapture.stop()
    }

    // MARK: - Setup & Bindings

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Show LoomClone Studio", action: #selector(handleShowSetup), keyEquivalent: ",")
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
        let toggleItem = NSMenuItem(title: "Start Recording (⌘⇧R)", action: #selector(handleMenuToggleRecord), keyEquivalent: "")
        menu.addItem(toggleItem)
        toggleRecordMenuItem = toggleItem

        let pauseItem = NSMenuItem(title: "Pause Recording (⌘⇧P)", action: #selector(handleMenuPause), keyEquivalent: "")
        pauseItem.isHidden = true
        menu.addItem(pauseItem)
        pauseMenuItem = pauseItem

        menu.addItem(NSMenuItem.separator())
        menu.addItem(withTitle: "Toggle Camera Bubble (⌘⇧C)", action: #selector(handleToggleCameraBubble), keyEquivalent: "")
        menu.addItem(withTitle: "Show Setup Window", action: #selector(handleShowSetup), keyEquivalent: "")
        menu.addItem(withTitle: "Open Save Folder", action: #selector(handleOpenSaveFolder), keyEquivalent: "")
        menu.addItem(NSMenuItem.separator())
        menu.addItem(withTitle: "Quit LoomClone", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        item.menu = menu
        updateStatusBarAppearance()
    }

    private func setupGlobalHotkeys() {
        hotkeyManager = GlobalHotkeyManager { [weak self] action in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                switch action {
                case .toggleRecord:
                    self.handleMenuToggleRecord()
                case .togglePause:
                    if self.recorder.isRecording { self.togglePauseFlow() }
                case .toggleMute:
                    if self.recorder.isRecording { self.toggleMicMute() }
                case .toggleCamera:
                    self.toggleCameraBubble()
                case .toggleDrawing:
                    if self.recorder.isRecording { self.toggleDrawingOverlay() }
                }
            }
        }
    }

    private func setupWindows() {
        let rootView = SetupRootContainer(
            config: config,
            permissions: permissions,
            micCapture: micCapture,
            recorder: recorder,
            tabState: tabState,
            appState: appState,
            onStartRecording: { [weak self] in self?.startRecordingFlow() },
            onSelectArea: { [weak self] in self?.openRegionSelector(startAfterSelect: false) },
            onRefreshDevices: { [weak self] in Task { await self?.refreshPermissionsAndDevices() } },
            onChooseSaveFolder: { [weak self] in self?.chooseSaveFolder() },
            onOpenRecording: { item in NSWorkspace.shared.open(item.url) },
            onEditRecording: { [weak self] item in self?.openEditor(for: item) },
            onRevealRecording: { item in NSWorkspace.shared.activateFileViewerSelecting([item.url]) },
            onStitchClips: { [weak self] in self?.stitchStagedClips() },
            onClearStagedClips: { [weak self] in self?.appState.stagedClips.removeAll() }
        )

        let hostingController = NSHostingController(rootView: rootView)
        if #available(macOS 13.0, *) {
            hostingController.sizingOptions = [.preferredContentSize]
        }

        let window = NSWindow(contentViewController: hostingController)
        window.title = "LoomClone Studio"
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
            diameter: config.bubbleSize.diameter,
            shape: config.bubbleShape
        )
        bubble.restoreOrPlaceDefault(on: config.selectedDisplayID)
        cameraBubbleWindow = bubble

        cameraManager.setPreviewHandler { [weak bubble] cgImage in
            bubble?.updateFrame(cgImage: cgImage)
        }

        let dock = ControlDockWindow(
            onStop: { [weak self] in self?.stopRecordingFlow() },
            onTogglePause: { [weak self] in self?.togglePauseFlow() },
            onRestart: { [weak self] in self?.restartRecordingFlow() },
            onToggleCamera: { [weak self] in self?.toggleCameraBubble() },
            onCycleBubbleSize: { [weak self] in self?.cycleBubbleSize() },
            onToggleMicMute: { [weak self] in self?.toggleMicMute() },
            onToggleDrawing: { [weak self] in self?.toggleDrawingOverlay() },
            onDiscard: { [weak self] in self?.discardRecordingFlow() }
        )
        controlDockWindow = dock

        countdownWindow = CountdownWindow()
        savedToastWindow = SavedToastWindow()

        let pres = PresentationOverlayWindow()
        pres.onNormalizedClick = { [weak self] pt in
            self?.recorder.registerClickForAutoZoom(normalizedPoint: pt)
        }
        presentationOverlayWindow = pres

        let anno = AnnotationOverlayWindow { [weak self] in
            self?.setDrawingActive(false)
        }
        annotationOverlayWindow = anno

        keystrokeOverlayWindow = KeystrokeOverlayWindow()
    }

    private func bindState() {
        config.$cameraEnabled
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.syncCameraBubble() }
            .store(in: &cancellables)

        config.$captureMode
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.syncCameraBubble() }
            .store(in: &cancellables)

        config.$selectedCameraID
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.syncCameraBubble() }
            .store(in: &cancellables)

        config.$mirrorCamera
            .receive(on: DispatchQueue.main)
            .sink { [weak self] mirrored in self?.cameraManager.setMirrored(mirrored) }
            .store(in: &cancellables)

        config.$backgroundBlur
            .receive(on: DispatchQueue.main)
            .sink { [weak self] blur in self?.cameraManager.setBackgroundBlur(blur) }
            .store(in: &cancellables)

        config.$bubbleSize
            .receive(on: DispatchQueue.main)
            .sink { [weak self] size in
                guard let self = self else { return }
                self.cameraBubbleWindow?.updateAppearance(diameter: size.diameter, shape: self.config.bubbleShape)
                self.controlDockWindow?.dockState.bubbleSize = size
            }
            .store(in: &cancellables)

        config.$bubbleShape
            .receive(on: DispatchQueue.main)
            .sink { [weak self] shape in
                guard let self = self else { return }
                self.cameraBubbleWindow?.updateAppearance(diameter: self.config.bubbleSize.diameter, shape: shape)
            }
            .store(in: &cancellables)

        config.$micEnabled
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.syncMicMonitor() }
            .store(in: &cancellables)

        config.$selectedMicID
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.syncMicMonitor() }
            .store(in: &cancellables)

        Publishers.CombineLatest3(config.$micVolume, config.$systemAudioVolume, config.$voiceIsolationEnabled)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] micVol, sysVol, voiceIso in
                self?.recorder.updateAudioGains(micVolume: micVol, systemVolume: sysVol, voiceIsolation: voiceIso)
            }
            .store(in: &cancellables)

        // "You're Muted" live voice detector
        micCapture.$level
            .receive(on: DispatchQueue.main)
            .sink { [weak self] level in
                guard let self = self,
                      self.recorder.isRecording,
                      let dockState = self.controlDockWindow?.dockState,
                      dockState.isMicMuted else { return }

                if level > 0.28 {
                    dockState.speakingWhileMuted = true
                    self.mutedAlertWorkItem?.cancel()
                    let work = DispatchWorkItem { [weak dockState] in
                        dockState?.speakingWhileMuted = false
                    }
                    self.mutedAlertWorkItem = work
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.2, execute: work)
                }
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
                self?.pauseMenuItem?.title = paused ? "Resume Recording (⌘⇧P)" : "Pause Recording (⌘⇧P)"
                self?.updateStatusBarAppearance()
            }
            .store(in: &cancellables)
    }

    // MARK: - Permissions & Devices

    private func refreshPermissionsAndDevices() async {
        permissions.refreshAll()

        if (config.cameraEnabled || config.captureMode == .cameraOnly) && permissions.cameraStatus == .notDetermined {
            _ = await permissions.requestCamera()
        }
        if config.micEnabled && permissions.microphoneStatus == .notDetermined {
            _ = await permissions.requestMicrophone()
        }

        config.refreshMediaDevices()
        await config.refreshDisplaysAndWindows()
        syncCameraBubble()
        syncMicMonitor()
    }

    private func syncCameraBubble() {
        controlDockWindow?.dockState.cameraEnabled = config.cameraEnabled
        let shouldRunCamera = (config.cameraEnabled || config.captureMode == .cameraOnly) && permissions.cameraStatus == .granted
        guard shouldRunCamera else {
            cameraBubbleWindow?.orderOut(nil)
            cameraManager.stop()
            return
        }
        cameraManager.start(
            device: config.selectedCamera,
            mirrored: config.mirrorCamera,
            backgroundBlur: config.backgroundBlur
        )
        cameraBubbleWindow?.updateAppearance(diameter: config.bubbleSize.diameter, shape: config.bubbleShape, animated: false)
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

    // MARK: - Region Selection & Save Folder

    private func openRegionSelector(startAfterSelect: Bool) {
        let targetScreen = NSScreen.screens.first { s in
            guard let id = config.selectedDisplayID else { return false }
            let num = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
            return num?.uint32Value == id
        } ?? NSScreen.main ?? NSScreen.screens.first

        guard let screen = targetScreen else { return }
        setupWindow?.orderOut(nil)

        let selector = RegionSelectorWindow(screen: screen, aspectPreset: config.areaAspectPreset) { [weak self] rect in
            guard let self = self else { return }
            self.regionSelectorWindow = nil
            if let rect = rect {
                self.config.selectedAreaRect = rect
                if startAfterSelect {
                    self.startRecordingFlow()
                } else {
                    self.showSetupWindow()
                }
            } else {
                self.showSetupWindow()
            }
        }
        regionSelectorWindow = selector
        selector.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func chooseSaveFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = config.saveFolderURL
        panel.prompt = "Choose Save Folder"
        if panel.runModal() == .OK, let url = panel.url {
            config.saveFolderPath = url.path
        }
    }

    // MARK: - Recording Flows

    private func startRecordingFlow() {
        guard !recorder.isRecording, !isStartingRecording else { return }
        appState.statusError = nil

        if config.captureMode == .area && config.selectedAreaRect == nil {
            openRegionSelector(startAfterSelect: true)
            return
        }

        Task {
            permissions.refreshAll()

            if config.captureMode != .cameraOnly && !permissions.screenRecordingGranted {
                permissions.requestScreenRecording()
                permissions.refreshAll()
                if !permissions.screenRecordingGranted {
                    appState.statusError = "Screen Recording permission is required. Enable LoomClone in System Settings → Privacy & Security → Screen & System Audio Recording, then click Refresh."
                    return
                }
            }

            if (config.cameraEnabled || config.captureMode == .cameraOnly) && permissions.cameraStatus == .notDetermined {
                _ = await permissions.requestCamera()
            }
            if config.micEnabled && permissions.microphoneStatus == .notDetermined {
                _ = await permissions.requestMicrophone()
            }

            await config.refreshDisplaysAndWindows()
            config.refreshMediaDevices()

            let targetDisplayID = config.selectedDisplay?.id

            isStartingRecording = true
            setupWindow?.orderOut(nil)
            syncCameraBubble()
            syncMicMonitor()

            privacyHelper.hideDesktopIconsIfNeeded(enabled: config.hideDesktopIcons)

            if config.countdownSeconds > 0 {
                for sec in stride(from: config.countdownSeconds, through: 1, by: -1) {
                    if Task.isCancelled || !isStartingRecording {
                        countdownWindow?.orderOut(nil)
                        privacyHelper.restoreDesktopIconsIfNeeded()
                        return
                    }
                    countdownWindow?.show(count: sec, on: targetDisplayID)
                    try? await Task.sleep(nanoseconds: 900_000_000)
                }
                countdownWindow?.orderOut(nil)
            }

            guard isStartingRecording else {
                privacyHelper.restoreDesktopIconsIfNeeded()
                return
            }

            let excluded: [NSWindow] = [
                setupWindow,
                controlDockWindow,
                countdownWindow,
                savedToastWindow,
                annotationOverlayWindow?.palettePanel,
                activeEditorWindow
            ].compactMap { $0 }

            let micActive = config.micEnabled && permissions.microphoneStatus == .granted && config.selectedMic != nil

            do {
                try await recorder.startRecording(
                    config: config,
                    excludedWindows: excluded,
                    cameraBubbleWindow: cameraBubbleWindow,
                    cameraManager: cameraManager,
                    micCapture: micCapture,
                    micEnabled: micActive
                )

                // Start presentation overlays for screen/area modes
                if config.captureMode != .cameraOnly {
                    if config.clickHighlightEnabled || config.cursorHaloEnabled || config.autoZoomOnClicks {
                        presentationOverlayWindow?.clickHighlightEnabled = config.clickHighlightEnabled
                        presentationOverlayWindow?.cursorHaloEnabled = config.cursorHaloEnabled
                        presentationOverlayWindow?.start(on: targetDisplayID)
                    }
                    annotationOverlayWindow?.attach(to: targetDisplayID, autoFade: config.annotationAutoFade)
                    if config.keystrokeOverlayEnabled {
                        keystrokeOverlayWindow?.start(on: targetDisplayID)
                    }
                }

                controlDockWindow?.dockState.elapsedSeconds = 0
                controlDockWindow?.dockState.isPaused = false
                controlDockWindow?.dockState.isSaving = false
                controlDockWindow?.dockState.cameraEnabled = config.cameraEnabled
                controlDockWindow?.dockState.bubbleSize = config.bubbleSize
                controlDockWindow?.dockState.micAvailableInSession = micActive
                controlDockWindow?.dockState.isMicMuted = false
                controlDockWindow?.dockState.speakingWhileMuted = false
                controlDockWindow?.dockState.isDrawingActive = false
                controlDockWindow?.dockState.multiClipCount = config.multiClipMode ? appState.stagedClips.count : 0
                controlDockWindow?.placeBottomCenter(on: targetDisplayID)
                controlDockWindow?.orderFrontRegardless()

                isStartingRecording = false
                updateStatusBarAppearance()
            } catch {
                isStartingRecording = false
                privacyHelper.restoreDesktopIconsIfNeeded()
                teardownRecordingOverlays()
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
                let destURL = config.makeUniqueOutputURL(ext: "mp4")
                let item = try await recorder.stopAndSave(to: destURL)
                teardownRecordingOverlays()
                privacyHelper.restoreDesktopIconsIfNeeded()
                controlDockWindow?.orderOut(nil)
                controlDockWindow?.dockState.isSaving = false
                appState.recentRecordings.insert(item, at: 0)
                updateStatusBarAppearance()

                if config.autoCopyFileToClipboard {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.writeObjects([item.url as NSURL])
                }

                if config.multiClipMode {
                    appState.stagedClips.append(item)
                    showSetupWindow()
                } else if config.openEditorAfterStop {
                    openEditor(for: item)
                } else {
                    savedToastWindow?.show(
                        item: item,
                        onOpen: { NSWorkspace.shared.open(item.url) },
                        onEdit: { [weak self = self] in self?.openEditor(for: item) },
                        onReveal: { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
                    )
                }
            } catch {
                teardownRecordingOverlays()
                privacyHelper.restoreDesktopIconsIfNeeded()
                controlDockWindow?.orderOut(nil)
                controlDockWindow?.dockState.isSaving = false
                appState.statusError = "Failed to save MP4: \(error.localizedDescription)"
                showSetupWindow()
                updateStatusBarAppearance()
            }
        }
    }

    private func restartRecordingFlow() {
        guard recorder.isRecording else { return }
        Task {
            await recorder.discardRecording()
            teardownRecordingOverlays()
            controlDockWindow?.orderOut(nil)
            updateStatusBarAppearance()
            startRecordingFlow()
        }
    }

    private func discardRecordingFlow() {
        guard recorder.isRecording else { return }
        Task {
            await recorder.discardRecording()
            teardownRecordingOverlays()
            privacyHelper.restoreDesktopIconsIfNeeded()
            controlDockWindow?.orderOut(nil)
            updateStatusBarAppearance()
            showSetupWindow()
        }
    }

    private func stitchStagedClips() {
        let urls = appState.stagedClips.map { $0.url }
        guard urls.count >= 2 else { return }
        appState.statusError = nil
        let dest = config.makeUniqueOutputURL(ext: "mp4", suffix: "-stitched")
        Task {
            do {
                let url = try await VideoExporter.stitchClips(urls, to: dest)
                let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
                let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
                let totalDur = appState.stagedClips.reduce(0) { $0 + $1.duration }
                let item = RecordingItem(url: url, createdAt: Date(), duration: totalDur, fileSizeBytes: size)
                appState.stagedClips.removeAll()
                appState.recentRecordings.insert(item, at: 0)
                if config.autoCopyFileToClipboard {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.writeObjects([item.url as NSURL])
                }
                openEditor(for: item)
            } catch {
                appState.statusError = "Stitch failed: \(error.localizedDescription)"
            }
        }
    }

    private func openEditor(for item: RecordingItem) {
        activeEditorWindow?.close()
        let editor = PostRecordingEditorWindow(item: item, config: config) { [weak self] newItem in
            self?.appState.recentRecordings.insert(newItem, at: 0)
        }
        activeEditorWindow = editor
        editor.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func teardownRecordingOverlays() {
        presentationOverlayWindow?.stop()
        annotationOverlayWindow?.detach()
        keystrokeOverlayWindow?.stop()
        controlDockWindow?.dockState.isDrawingActive = false
        controlDockWindow?.dockState.speakingWhileMuted = false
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
        if !dockState.isMicMuted {
            dockState.speakingWhileMuted = false
        }
        recorder.setMicMuted(dockState.isMicMuted)
    }

    private func toggleDrawingOverlay() {
        let currentlyActive = annotationOverlayWindow?.isDrawingActive ?? false
        setDrawingActive(!currentlyActive)
    }

    private func setDrawingActive(_ active: Bool) {
        annotationOverlayWindow?.setDrawingActive(active)
        controlDockWindow?.dockState.isDrawingActive = active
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
            let symbolCfg = NSImage.SymbolConfiguration(paletteColors: [tintColor])
            button.image = img?.withSymbolConfiguration(symbolCfg)
            button.title = timeStr

            toggleRecordMenuItem?.title = "Stop & Save MP4 (⌘⇧R)"
            pauseMenuItem?.isHidden = false
        } else {
            let img = NSImage(systemSymbolName: "record.circle", accessibilityDescription: "LoomClone")
            img?.isTemplate = true
            button.image = img
            button.title = ""

            toggleRecordMenuItem?.title = "Start Recording (⌘⇧R)"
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

    @objc private func handleMenuPause() { togglePauseFlow() }
    @objc private func handleToggleCameraBubble() { toggleCameraBubble() }
    @objc private func handleShowSetup() { showSetupWindow() }
    @objc private func handleOpenSaveFolder() { NSWorkspace.shared.open(config.saveFolderURL) }
}

private struct SetupRootContainer: View {
    @ObservedObject var config: RecordingConfig
    @ObservedObject var permissions: PermissionManager
    @ObservedObject var micCapture: MicCapture
    @ObservedObject var recorder: ScreenRecorder
    @ObservedObject var tabState: SetupTabState
    @ObservedObject var appState: AppState

    let onStartRecording: () -> Void
    let onSelectArea: () -> Void
    let onRefreshDevices: () -> Void
    let onChooseSaveFolder: () -> Void
    let onOpenRecording: (RecordingItem) -> Void
    let onEditRecording: (RecordingItem) -> Void
    let onRevealRecording: (RecordingItem) -> Void
    let onStitchClips: () -> Void
    let onClearStagedClips: () -> Void

    var body: some View {
        SetupWindowView(
            config: config,
            permissions: permissions,
            micCapture: micCapture,
            recorder: recorder,
            tabState: tabState,
            recentRecordings: appState.recentRecordings,
            stagedClips: appState.stagedClips,
            statusError: appState.statusError,
            onStartRecording: onStartRecording,
            onSelectArea: onSelectArea,
            onRefreshDevices: onRefreshDevices,
            onChooseSaveFolder: onChooseSaveFolder,
            onOpenRecording: onOpenRecording,
            onEditRecording: onEditRecording,
            onRevealRecording: onRevealRecording,
            onStitchClips: onStitchClips,
            onClearStagedClips: onClearStagedClips
        )
    }
}
