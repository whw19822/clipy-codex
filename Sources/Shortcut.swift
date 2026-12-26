import AppKit
import Carbon

struct Shortcut: Codable, Equatable {
    let code: UInt32
    let modifiers: UInt32
    let key: String
    static let standard = Shortcut(code: 9, modifiers: UInt32(cmdKey | shiftKey), key: "V")
    var label: String {
        [(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")]
            .filter { modifiers & UInt32($0.0) != 0 }.map(\.1).joined() + key
    }
    static func from(_ event: NSEvent) -> Shortcut? {
        let flags = event.modifierFlags
        guard !flags.intersection([.command, .control, .option]).isEmpty,
            let s = event.charactersIgnoringModifiers?.uppercased(), s.count == 1,
            s.first?.isLetter == true || s.first?.isNumber == true || s == " "
        else { return nil }
        var mods = 0
        if flags.contains(.command) { mods |= cmdKey }
        if flags.contains(.control) { mods |= controlKey }
        if flags.contains(.option) { mods |= optionKey }
        if flags.contains(.shift) { mods |= shiftKey }
        return Shortcut(code: UInt32(event.keyCode), modifiers: UInt32(mods), key: s == " " ? "空格" : s)
    }
    static var saved: Shortcut {
        guard let data = UserDefaults.standard.data(forKey: "shortcut"),
            let value = try? JSONDecoder().decode(Shortcut.self, from: data)
        else { return .standard }
        return value
    }
}

final class HotKey {
    private var current: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let callback: () -> Void
    init(callback: @escaping () -> Void) {
        self.callback = callback
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, ctx in
                guard let ctx, let event else { return OSStatus(eventNotHandledErr) }
                var id = EventHotKeyID()
                GetEventParameter(
                    event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                    nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
                guard id.signature == 0x436C_7079 else { return OSStatus(eventNotHandledErr) }
                Unmanaged<HotKey>.fromOpaque(ctx).takeUnretainedValue().callback()
                return noErr
            }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }
    func register(_ shortcut: Shortcut) -> Bool {
        guard handler != nil else { return false }
        if current != nil && shortcut == Shortcut.saved { return true }
        var next: EventHotKeyRef?
        let result = RegisterEventHotKey(
            shortcut.code, shortcut.modifiers, EventHotKeyID(signature: 0x436C_7079, id: shortcut.code),
            GetApplicationEventTarget(), 0, &next)
        guard result == noErr, next != nil else { return false }
        if let current { UnregisterEventHotKey(current) }
        current = next
        UserDefaults.standard.set(try? JSONEncoder().encode(shortcut), forKey: "shortcut")
        return true
    }
    deinit {
        if let current { UnregisterEventHotKey(current) }
        if let handler { RemoveEventHandler(handler) }
    }
}
