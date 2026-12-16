import AgentNotchCore
import Carbon.HIToolbox
import Foundation

/// System-wide hotkey manager powered by Carbon RegisterEventHotKey (works globally without Accessibility permission).
@MainActor
final class GlobalHotkeyManager {
    private var hotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?
    private let onTrigger: @MainActor () -> Void

    // Signature 'ANOT'
    private static let hotKeySignature: OSType = 0x414E4F54
    private static let hotKeyID: UInt32 = 1

    init(onTrigger: @escaping @MainActor () -> Void) {
        self.onTrigger = onTrigger
        installHandler()
    }

    func shutdown() {
        unregister()
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
            self.eventHandlerRef = nil
        }
    }

    func apply(preset: GlobalHotkeyPreset) {
        unregister()
        guard let spec = keySpec(for: preset) else { return }

        let hotKeyID = EventHotKeyID(signature: Self.hotKeySignature, id: Self.hotKeyID)
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            spec.keyCode,
            spec.modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &ref
        )
        if status == noErr {
            hotKeyRef = ref
        }
    }

    func unregister() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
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
            Self.carbonCallback,
            1,
            &eventType,
            userData,
            &eventHandlerRef
        )
    }

    private static let carbonCallback: EventHandlerUPP = { _, event, userData in
        guard let event, let userData else { return noErr }
        var hkID = EventHotKeyID()
        let status = GetEventParameter(
            event,
            EventParamName(kEventParamDirectObject),
            EventParamType(typeEventHotKeyID),
            nil,
            MemoryLayout<EventHotKeyID>.size,
            nil,
            &hkID
        )
        guard status == noErr,
              hkID.signature == GlobalHotkeyManager.hotKeySignature,
              hkID.id == GlobalHotkeyManager.hotKeyID else {
            return noErr
        }

        let manager = Unmanaged<GlobalHotkeyManager>.fromOpaque(userData).takeUnretainedValue()
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                manager.onTrigger()
            }
        }
        return noErr
    }

    private func keySpec(for preset: GlobalHotkeyPreset) -> (keyCode: UInt32, modifiers: UInt32)? {
        switch preset {
        case .optionShiftA:
            return (UInt32(kVK_ANSI_A), UInt32(optionKey | shiftKey))
        case .optionShiftN:
            return (UInt32(kVK_ANSI_N), UInt32(optionKey | shiftKey))
        case .controlOptionA:
            return (UInt32(kVK_ANSI_A), UInt32(controlKey | optionKey))
        case .disabled:
            return nil
        }
    }
}
