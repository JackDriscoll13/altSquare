import AltSquareCore
import Carbon.HIToolbox
import Foundation

struct HotKeyBinding {
    let action: SnapAction
    let keyCode: UInt32
    let modifiers: UInt32
}

/// Registers global snap keyboard shortcuts using Carbon `RegisterEventHotKey`.
@MainActor
final class HotKeyManager {
    private static let signature: OSType = 0x414C5453 // 'ALTS'

    private var eventHandlerRef: EventHandlerRef?
    private var hotKeyRefs: [EventHotKeyRef] = []
    private var actionsByID: [UInt32: SnapAction] = [:]
    private let onAction: @MainActor (SnapAction) -> Void

    init(onAction: @escaping @MainActor (SnapAction) -> Void) {
        self.onAction = onAction
    }

    func registerDefaultBindings() {
        unregisterAll()
        installEventHandlerIfNeeded()

        let ctrlOpt = UInt32(controlKey | optionKey)
        let cmdOpt = UInt32(cmdKey | optionKey)

        let bindings: [HotKeyBinding] = [
            HotKeyBinding(action: .leftHalf, keyCode: UInt32(kVK_LeftArrow), modifiers: ctrlOpt),
            HotKeyBinding(action: .rightHalf, keyCode: UInt32(kVK_RightArrow), modifiers: ctrlOpt),
            HotKeyBinding(action: .fullscreen, keyCode: UInt32(kVK_Return), modifiers: cmdOpt),
        ]

        for (index, binding) in bindings.enumerated() {
            let id = UInt32(index + 1)
            let hotKeyID = EventHotKeyID(signature: Self.signature, id: id)
            var hotKeyRef: EventHotKeyRef?
            let status = RegisterEventHotKey(
                binding.keyCode,
                binding.modifiers,
                hotKeyID,
                GetApplicationEventTarget(),
                0,
                &hotKeyRef
            )
            if status == noErr, let hotKeyRef {
                hotKeyRefs.append(hotKeyRef)
                actionsByID[id] = binding.action
            } else {
                print("[altSquare] Failed to register hotkey for \(binding.action.displayName) (OSStatus \(status))")
            }
        }

        print("[altSquare] Registered \(actionsByID.count) hotkeys: Left Half (⌃⌥←), Right Half (⌃⌥→), Fullscreen (⌥⌘↩)")
        fflush(stdout)
    }

    func unregisterAll() {
        for ref in hotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()
        actionsByID.removeAll()
    }

    private func installEventHandlerIfNeeded() {
        guard eventHandlerRef == nil else { return }

        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let userData = Unmanaged.passUnretained(self).toOpaque()
        let callback: EventHandlerUPP = { _, event, userData in
            guard let event, let userData else { return OSStatus(eventNotHandledErr) }

            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotKeyID
            )
            guard status == noErr, hotKeyID.signature == HotKeyManager.signature else {
                return OSStatus(eventNotHandledErr)
            }

            let manager = Unmanaged<HotKeyManager>.fromOpaque(userData).takeUnretainedValue()
            let id = hotKeyID.id
            MainActor.assumeIsolated {
                manager.handleHotKey(id: id)
            }
            return noErr
        }

        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            callback,
            1,
            &eventSpec,
            userData,
            &eventHandlerRef
        )
        if status != noErr {
            print("[altSquare] Failed to install Carbon event handler (OSStatus \(status))")
        }
    }

    private func handleHotKey(id: UInt32) {
        guard let action = actionsByID[id] else { return }
        print("[altSquare] Hotkey fired: \(action.displayName)")
        fflush(stdout)
        onAction(action)
    }
}
