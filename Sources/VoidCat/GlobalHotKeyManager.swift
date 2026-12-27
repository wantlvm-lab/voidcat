import AppKit
import Carbon.HIToolbox

/// Zero-permission native macOS global shortcuts powered by Carbon `RegisterEventHotKey`:
/// - `⌥⇧Space`: Toggle open/collapse VoidCat shelf (unhides desktop cat if hidden).
/// - `⌥⇧V`: Immediately swallow the current system clipboard.
@MainActor
final class GlobalHotKeyManager {
    private static let signature: OSType = 0x56434154 // 'VCAT'
    private static let toggleShelfID: UInt32 = 1
    private static let swallowClipboardID: UInt32 = 2

    private var eventHandlerRef: EventHandlerRef?
    private var toggleShelfHotKeyRef: EventHotKeyRef?
    private var swallowHotKeyRef: EventHotKeyRef?
    private var isEnabled = false

    var onToggleShelf: (() -> Void)?
    var onSwallowClipboard: (() -> Void)?

    func updateEnabled(_ enabled: Bool) {
        guard enabled != isEnabled else { return }
        isEnabled = enabled
        if enabled {
            registerAll()
        } else {
            unregisterAll()
        }
    }

    func stop() {
        isEnabled = false
        unregisterAll()
    }

    private func registerAll() {
        unregisterAll()

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let userData = Unmanaged.passUnretained(self).toOpaque()
        let installStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData -> OSStatus in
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
                guard status == noErr, hotKeyID.signature == GlobalHotKeyManager.signature else {
                    return OSStatus(eventNotHandledErr)
                }
                let manager = Unmanaged<GlobalHotKeyManager>.fromOpaque(userData).takeUnretainedValue()
                let id = hotKeyID.id
                Task { @MainActor in
                    manager.handleHotKey(id: id)
                }
                return noErr
            },
            1,
            &eventType,
            userData,
            &eventHandlerRef
        )
        guard installStatus == noErr else { return }

        let modifiers = UInt32(optionKey | shiftKey)

        let toggleID = EventHotKeyID(signature: Self.signature, id: Self.toggleShelfID)
        RegisterEventHotKey(
            UInt32(kVK_Space),
            modifiers,
            toggleID,
            GetApplicationEventTarget(),
            0,
            &toggleShelfHotKeyRef
        )

        let swallowID = EventHotKeyID(signature: Self.signature, id: Self.swallowClipboardID)
        RegisterEventHotKey(
            UInt32(kVK_ANSI_V),
            modifiers,
            swallowID,
            GetApplicationEventTarget(),
            0,
            &swallowHotKeyRef
        )
    }

    private func unregisterAll() {
        if let ref = toggleShelfHotKeyRef {
            UnregisterEventHotKey(ref)
            toggleShelfHotKeyRef = nil
        }
        if let ref = swallowHotKeyRef {
            UnregisterEventHotKey(ref)
            swallowHotKeyRef = nil
        }
        if let handler = eventHandlerRef {
            RemoveEventHandler(handler)
            eventHandlerRef = nil
        }
    }

    private func handleHotKey(id: UInt32) {
        switch id {
        case Self.toggleShelfID:
            onToggleShelf?()
        case Self.swallowClipboardID:
            onSwallowClipboard?()
        default:
            break
        }
    }
}
