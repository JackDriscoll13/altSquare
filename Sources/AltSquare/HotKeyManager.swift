import AltSquareCore
import Carbon.HIToolbox
import Foundation

struct HotKeyBinding {
    let action: SnapAction
    let keyCode: UInt32
    let modifiers: UInt32
}

/// Registers global snap keyboard shortcuts using Carbon `RegisterEventHotKey`.
/// Carbon hotkeys have zero idle overhead when typing normally and cleanly consume matched chords.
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
        let ctrlOptCmd = UInt32(controlKey | optionKey | cmdKey)

        let bindings: [HotKeyBinding] = [
            // Halves
            HotKeyBinding(action: .leftHalf, keyCode: UInt32(kVK_LeftArrow), modifiers: ctrlOpt),
            HotKeyBinding(action: .rightHalf, keyCode: UInt32(kVK_RightArrow), modifiers: ctrlOpt),
            HotKeyBinding(action: .topHalf, keyCode: UInt32(kVK_UpArrow), modifiers: ctrlOpt),
            HotKeyBinding(action: .bottomHalf, keyCode: UInt32(kVK_DownArrow), modifiers: ctrlOpt),

            // Quarters
            HotKeyBinding(action: .topLeft, keyCode: UInt32(kVK_ANSI_U), modifiers: ctrlOpt),
            HotKeyBinding(action: .topRight, keyCode: UInt32(kVK_ANSI_I), modifiers: ctrlOpt),
            HotKeyBinding(action: .bottomLeft, keyCode: UInt32(kVK_ANSI_J), modifiers: ctrlOpt),
            HotKeyBinding(action: .bottomRight, keyCode: UInt32(kVK_ANSI_K), modifiers: ctrlOpt),

            // Thirds & Two-Thirds
            HotKeyBinding(action: .firstThird, keyCode: UInt32(kVK_ANSI_D), modifiers: ctrlOpt),
            HotKeyBinding(action: .centerThird, keyCode: UInt32(kVK_ANSI_F), modifiers: ctrlOpt),
            HotKeyBinding(action: .lastThird, keyCode: UInt32(kVK_ANSI_G), modifiers: ctrlOpt),
            HotKeyBinding(action: .firstTwoThirds, keyCode: UInt32(kVK_ANSI_E), modifiers: ctrlOpt),
            HotKeyBinding(action: .lastTwoThirds, keyCode: UInt32(kVK_ANSI_T), modifiers: ctrlOpt),

            // Maximize & Center
            HotKeyBinding(action: .maximize, keyCode: UInt32(kVK_Return), modifiers: ctrlOpt),
            HotKeyBinding(action: .center, keyCode: UInt32(kVK_ANSI_C), modifiers: ctrlOpt),

            // Multi-display & Restore
            HotKeyBinding(action: .nextDisplay, keyCode: UInt32(kVK_RightArrow), modifiers: ctrlOptCmd),
            HotKeyBinding(action: .previousDisplay, keyCode: UInt32(kVK_LeftArrow), modifiers: ctrlOptCmd),
            HotKeyBinding(action: .restore, keyCode: UInt32(kVK_Delete), modifiers: ctrlOpt),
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

        InstallEventHandler(
            GetApplicationEventTarget(),
            callback,
            1,
            &eventSpec,
            userData,
            &eventHandlerRef
        )
    }

    private func handleHotKey(id: UInt32) {
        guard let action = actionsByID[id] else { return }
        onAction(action)
    }
}
