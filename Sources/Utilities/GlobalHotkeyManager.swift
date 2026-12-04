import Carbon
import Foundation

enum GlobalHotkeyAction: UInt32 {
    case toggleRecord = 1   // ⌘⇧R
    case togglePause = 2    // ⌘⇧P
    case toggleMute = 3     // ⌘⇧M
    case toggleCamera = 4   // ⌘⇧C
    case toggleDrawing = 5  // ⌘⇧D
}

/// System-wide Carbon hotkeys that work from any application without Accessibility permission.
final class GlobalHotkeyManager {
    private var hotKeyRefs: [EventHotKeyRef] = []
    private var eventHandler: EventHandlerRef?
    private let onAction: (GlobalHotkeyAction) -> Void

    init(onAction: @escaping (GlobalHotkeyAction) -> Void) {
        self.onAction = onAction
        installHandler()
        registerDefaults()
    }

    deinit {
        unregisterAll()
        if let handler = eventHandler {
            RemoveEventHandler(handler)
        }
    }

    private func installHandler() {
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let userData = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, eventRef, userData -> OSStatus in
                guard let userData = userData, let eventRef = eventRef else { return OSStatus(eventNotHandledErr) }
                let manager = Unmanaged<GlobalHotkeyManager>.fromOpaque(userData).takeUnretainedValue()
                var hotKeyID = EventHotKeyID()
                let status = GetEventParameter(
                    eventRef,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                if status == noErr, let action = GlobalHotkeyAction(rawValue: hotKeyID.id) {
                    DispatchQueue.main.async {
                        manager.onAction(action)
                    }
                }
                return noErr
            },
            1,
            &eventType,
            userData,
            &eventHandler
        )
    }

    private func registerDefaults() {
        let mods = UInt32(cmdKey | shiftKey)
        register(keyCode: UInt32(kVK_ANSI_R), modifiers: mods, action: .toggleRecord)
        register(keyCode: UInt32(kVK_ANSI_P), modifiers: mods, action: .togglePause)
        register(keyCode: UInt32(kVK_ANSI_M), modifiers: mods, action: .toggleMute)
        register(keyCode: UInt32(kVK_ANSI_C), modifiers: mods, action: .toggleCamera)
        register(keyCode: UInt32(kVK_ANSI_D), modifiers: mods, action: .toggleDrawing)
    }

    private func register(keyCode: UInt32, modifiers: UInt32, action: GlobalHotkeyAction) {
        var ref: EventHotKeyRef?
        let id = EventHotKeyID(signature: OSType(0x4C4F4F4D), id: action.rawValue) // 'LOOM'
        let status = RegisterEventHotKey(keyCode, modifiers, id, GetApplicationEventTarget(), 0, &ref)
        if status == noErr, let ref = ref {
            hotKeyRefs.append(ref)
        }
    }

    private func unregisterAll() {
        for ref in hotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()
    }
}
