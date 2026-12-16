import AgentNotchCore
import Carbon.HIToolbox
import Foundation

enum BannerHotkeyMode: Equatable {
    case none
    case approval
    case question
}

enum BannerHotkeyAction {
    case allowOnce
    case allowForSession
    case deny
    case askInTerminal
    case replyQuestion
}

/// System-wide hotkey manager powered by Carbon RegisterEventHotKey (works globally without Accessibility permission).
/// Supports the persistent HUD toggle hotkey plus temporary modifier-guarded shortcuts while an approval/question banner is active.
@MainActor
final class GlobalHotkeyManager {
    private var hotKeyRef: EventHotKeyRef?
    private var bannerHotKeyRefs: [EventHotKeyRef] = []
    private var currentBannerMode: BannerHotkeyMode = .none
    private var eventHandlerRef: EventHandlerRef?
    private let onTrigger: @MainActor () -> Void
    var onBannerAction: (@MainActor (BannerHotkeyAction) -> Void)?

    // Signature 'ANOT'
    private static let hotKeySignature: OSType = 0x414E4F54
    private static let toggleHotKeyID: UInt32 = 1
    private static let allowOnceID: UInt32 = 2
    private static let allowSessionID: UInt32 = 3
    private static let denyID: UInt32 = 4
    private static let askTerminalID: UInt32 = 5
    private static let replyQuestionID: UInt32 = 6

    init(onTrigger: @escaping @MainActor () -> Void) {
        self.onTrigger = onTrigger
        installHandler()
    }

    func shutdown() {
        unregister()
        unregisterBannerHotkeys()
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
            self.eventHandlerRef = nil
        }
    }

    func apply(preset: GlobalHotkeyPreset) {
        unregister()
        guard let spec = keySpec(for: preset) else { return }

        let hotKeyID = EventHotKeyID(signature: Self.hotKeySignature, id: Self.toggleHotKeyID)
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

    func setBannerHotkeys(mode: BannerHotkeyMode) {
        guard mode != currentBannerMode else { return }
        unregisterBannerHotkeys()
        currentBannerMode = mode

        switch mode {
        case .none:
            return
        case .approval:
            // ⌥↵ Allow, ⌥⇧↵ Allow for Session, ⌥⌫ Deny, ⌥⇧T Ask in Terminal
            registerBannerKey(id: Self.allowOnceID, keyCode: UInt32(kVK_Return), modifiers: UInt32(optionKey))
            registerBannerKey(id: Self.allowSessionID, keyCode: UInt32(kVK_Return), modifiers: UInt32(optionKey | shiftKey))
            registerBannerKey(id: Self.denyID, keyCode: UInt32(kVK_Delete), modifiers: UInt32(optionKey))
            registerBannerKey(id: Self.askTerminalID, keyCode: UInt32(kVK_ANSI_T), modifiers: UInt32(optionKey | shiftKey))
        case .question:
            // ⌥↵ Jump to Terminal to reply
            registerBannerKey(id: Self.replyQuestionID, keyCode: UInt32(kVK_Return), modifiers: UInt32(optionKey))
        }
    }

    func unregister() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
    }

    private func registerBannerKey(id: UInt32, keyCode: UInt32, modifiers: UInt32) {
        let hotKeyID = EventHotKeyID(signature: Self.hotKeySignature, id: id)
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            keyCode,
            modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &ref
        )
        if status == noErr, let ref {
            bannerHotKeyRefs.append(ref)
        }
    }

    private func unregisterBannerHotkeys() {
        for ref in bannerHotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        bannerHotKeyRefs.removeAll()
        currentBannerMode = .none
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

    private func dispatchHotKey(id: UInt32) {
        switch id {
        case Self.toggleHotKeyID:
            onTrigger()
        case Self.allowOnceID:
            onBannerAction?(.allowOnce)
        case Self.allowSessionID:
            onBannerAction?(.allowForSession)
        case Self.denyID:
            onBannerAction?(.deny)
        case Self.askTerminalID:
            onBannerAction?(.askInTerminal)
        case Self.replyQuestionID:
            onBannerAction?(.replyQuestion)
        default:
            break
        }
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
              hkID.signature == GlobalHotkeyManager.hotKeySignature else {
            return noErr
        }

        let pressedID = hkID.id
        let manager = Unmanaged<GlobalHotkeyManager>.fromOpaque(userData).takeUnretainedValue()
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                manager.dispatchHotKey(id: pressedID)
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
