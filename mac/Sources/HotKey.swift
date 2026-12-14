import AppKit
import Carbon.HIToolbox

/// Her uygulamadan çalışan genel kısayol (varsayılan ⌃⌘S): efeScore penceresini açar ya da gizler.
/// Carbon'un RegisterEventHotKey'i kullanılır: Erişilebilirlik izni gerektirmez.
final class HotKey: ObservableObject {
    static let shared = HotKey()
    static let defaultCode = UInt32(kVK_ANSI_S)
    static let defaultMods = UInt32(cmdKey | controlKey)
    static let defaultLabel = "S"

    /// Kısayola basılınca çağrılır (ana iş parçacığında).
    var action: (() -> Void)?
    @Published private(set) var display = ""
    private(set) var code: UInt32
    private(set) var mods: UInt32
    private var label: String
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?
    /// RegisterEventHotKey'in son dönüş değeri (0 = noErr).
    private(set) var lastStatus: OSStatus = -1

    private init() {
        let d = UserDefaults.standard
        if let c = d.object(forKey: "hotKeyCode") as? Int, let m = d.object(forKey: "hotKeyMods") as? Int,
           HotKey.validate(code: UInt32(c), mods: UInt32(m)) == nil {
            code = UInt32(c); mods = UInt32(m)
            label = d.string(forKey: "hotKeyLabel") ?? "?"
        } else {
            code = Self.defaultCode; mods = Self.defaultMods; label = Self.defaultLabel
        }
        display = Self.format(mods: mods, label: label)
    }

    static func format(mods: UInt32, label: String) -> String {
        (mods & UInt32(controlKey) != 0 ? "⌃" : "") + (mods & UInt32(optionKey) != 0 ? "⌥" : "")
            + (mods & UInt32(shiftKey) != 0 ? "⇧" : "") + (mods & UInt32(cmdKey) != 0 ? "⌘" : "") + label
    }

    static func carbonMods(_ f: NSEvent.ModifierFlags) -> UInt32 {
        var m: UInt32 = 0
        if f.contains(.command) { m |= UInt32(cmdKey) }
        if f.contains(.control) { m |= UInt32(controlKey) }
        if f.contains(.option) { m |= UInt32(optionKey) }
        if f.contains(.shift) { m |= UInt32(shiftKey) }
        return m
    }

    /// Geçersizse Türkçe neden, uygunsa nil.
    static func validate(code: UInt32, mods: UInt32) -> String? {
        if mods & UInt32(cmdKey | controlKey | optionKey) == 0 {
            return "Kısayolda en az bir değiştirici tuş (⌘, ⌃ ya da ⌥) olmalı; tek tuş ya da yalnız ⇧ olmaz."
        }
        if code == UInt32(kVK_ANSI_E) && mods == UInt32(cmdKey | optionKey) {
            return "⌥⌘E, efeTrack'in kısayolu; çakışmaması için kullanılamaz."
        }
        let sysLetters: [Int] = [kVK_ANSI_Q, kVK_ANSI_W, kVK_ANSI_H, kVK_ANSI_M, kVK_ANSI_C, kVK_ANSI_V,
                                 kVK_ANSI_X, kVK_ANSI_Z, kVK_ANSI_A]
        if mods == UInt32(cmdKey), sysLetters.contains(Int(code)) {
            return "Bu birleşim her uygulamada kullanılan bir sistem kısayolu; başka bir birleşim seç."
        }
        return nil
    }

    var isRegistered: Bool { ref != nil }

    private func installHandler() {
        guard handler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            DispatchQueue.main.async { HotKey.shared.action?() }
            return noErr
        }, 1, &spec, nil, &handler)
    }

    private func register(code: UInt32, mods: UInt32) -> OSStatus {
        installHandler()
        let id = EventHotKeyID(signature: OSType(0x6566_6553), id: 1)  // 'efeS'
        var newRef: EventHotKeyRef?
        let st = RegisterEventHotKey(code, mods, id, GetApplicationEventTarget(), 0, &newRef)
        lastStatus = st
        if st == noErr { ref = newRef }
        return st
    }

    /// Açılışta kayıtlı birleşimi kaydeder; olmazsa varsayılana düşer.
    @discardableResult
    func register() -> Bool {
        if ref != nil { return true }
        if register(code: code, mods: mods) == noErr { return true }
        efeLog("kısayol \(display) kaydedilemedi (dönüş=\(lastStatus)); varsayılana dönülüyor")
        if (code, mods) != (Self.defaultCode, Self.defaultMods) { _ = change(code: Self.defaultCode, mods: Self.defaultMods, label: Self.defaultLabel) }
        return ref != nil
    }

    /// Kısayol kaydedici dinlerken geçici bırak (yoksa kendi kısayolumuz tuşu yutar).
    func suspend() { unregister() }
    func resume() { if ref == nil { _ = register(code: code, mods: mods) } }

    private func unregister() {
        if let ref { UnregisterEventHotKey(ref) }
        ref = nil
    }

    /// Yeni birleşimi kaydetmeyi dener. Başarısızsa eskisi geri kaydedilir; dönüş noErr değilse hata kodudur.
    func change(code newCode: UInt32, mods newMods: UInt32, label newLabel: String) -> OSStatus {
        unregister()
        let st = register(code: newCode, mods: newMods)
        if st == noErr {
            code = newCode; mods = newMods; label = newLabel
            display = Self.format(mods: mods, label: label)
            let d = UserDefaults.standard
            d.set(Int(code), forKey: "hotKeyCode"); d.set(Int(mods), forKey: "hotKeyMods"); d.set(label, forKey: "hotKeyLabel")
            efeLog("genel kısayol \(display): RegisterEventHotKey dönüşü=0")
        } else {
            efeLog("kısayol \(Self.format(mods: newMods, label: newLabel)) kaydedilemedi, dönüş=\(st); eskisine (\(display)) dönülüyor")
            _ = register(code: code, mods: mods)
        }
        return st
    }

    func resetToDefault() -> OSStatus {
        change(code: Self.defaultCode, mods: Self.defaultMods, label: Self.defaultLabel)
    }
}
