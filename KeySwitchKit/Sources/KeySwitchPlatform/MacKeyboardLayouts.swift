import Carbon
import Foundation
import KeySwitchCore

package enum MacKeyboardLayout: String, Sendable {
    case abc = "com.apple.keylayout.ABC"
    case us = "com.apple.keylayout.US"
    case ukrainian = "com.apple.keylayout.Ukrainian-PC"

    @MainActor
    static func selected() -> Self? {
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let id = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else {
            return nil
        }
        // The selected source can be an IME even when its underlying keyboard layout is ABC.
        return Self(rawValue: Unmanaged<CFString>.fromOpaque(id).takeUnretainedValue() as String)
    }

    @MainActor
    func inputSource(includeDisabled: Bool) -> TISInputSource? {
        let filter = [kTISPropertyInputSourceID as String: rawValue]
        guard let sources = TISCreateInputSourceList(filter as CFDictionary, includeDisabled)?.takeRetainedValue(),
              CFArrayGetCount(sources) > 0,
              let pointer = CFArrayGetValueAtIndex(sources, 0) else {
            return nil
        }
        return Unmanaged<TISInputSource>.fromOpaque(pointer).takeUnretainedValue()
    }

    @MainActor
    func load() -> Data? {
        guard let source = inputSource(includeDisabled: true),
              let data = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else {
            return nil
        }
        return Unmanaged<CFData>.fromOpaque(data).takeUnretainedValue() as Data
    }

    @MainActor
    func selectableSource() -> TISInputSource? {
        guard let source = inputSource(includeDisabled: false),
              let value = TISGetInputSourceProperty(source, kTISPropertyInputSourceIsSelectCapable),
              CFBooleanGetValue(Unmanaged<CFBoolean>.fromOpaque(value).takeUnretainedValue()) else { return nil }
        return source
    }

    var language: LayoutLanguage {
        self == .ukrainian ? .ukrainian : .english
    }

    @MainActor
    static func select(_ language: LayoutLanguage) -> Bool {
        if selected()?.language == language { return true }
        let target = switch language {
        case .english: Self.abc.selectableSource() ?? Self.us.selectableSource()
        case .ukrainian: Self.ukrainian.selectableSource()
        }
        guard let target else { return false }
        return TISSelectInputSource(target) == noErr
    }

    @MainActor
    static func switchEnglishAndUkrainian() -> Bool {
        select(selected()?.language == .english ? .ukrainian : .english)
    }
}

package struct MacKeyboardLayouts: Sendable {
    private let layouts: [MacKeyboardLayout: Data]
    private let preferredEnglish: MacKeyboardLayout

    @MainActor
    package init?() {
        guard let abc = MacKeyboardLayout.abc.load(),
              let us = MacKeyboardLayout.us.load(),
              let ukrainian = MacKeyboardLayout.ukrainian.load() else {
            return nil
        }
        layouts = [.abc: abc, .us: us, .ukrainian: ukrainian]
        preferredEnglish = MacKeyboardLayout.abc.inputSource(includeDisabled: false) == nil
            && MacKeyboardLayout.us.inputSource(includeDisabled: false) != nil ? .us : .abc
    }

    package func characters(
        for keyCode: UInt16,
        in layout: MacKeyboardLayout,
        keyboardType: UInt32,
        shifted: Bool,
        capsLocked: Bool
    ) -> (typed: Character, alternate: Character)? {
        let modifiers = UInt32(((shifted ? shiftKey : 0) | (capsLocked ? alphaLock : 0)) >> 8)
        let alternate = alternate(of: layout)
        guard let typedData = layouts[layout], let alternateData = layouts[alternate],
              let typed = Self.character(
                  in: typedData, keyCode: keyCode, modifiers: modifiers, keyboardType: keyboardType
              ),
              let converted = Self.character(
                  in: alternateData, keyCode: keyCode, modifiers: modifiers, keyboardType: keyboardType
              ) else {
            return nil
        }
        return (typed, converted)
    }

    package func alternate(of layout: MacKeyboardLayout) -> MacKeyboardLayout {
        layout == .ukrainian ? preferredEnglish : .ukrainian
    }

    func convertSelection(_ text: String, from layout: MacKeyboardLayout, keyboardType: UInt32) -> String? {
        var translations: [Character: Set<Character>] = [:]
        // The ANSI typing keys end at Grave. Keypad duplicates have no place in a text-only mapping.
        for code in 0...UInt16(kVK_ANSI_Grave) {
            for shifted in [false, true] {
                guard let pair = characters(
                    for: code, in: layout, keyboardType: keyboardType, shifted: shifted, capsLocked: false
                ), !pair.typed.isWhitespace, !pair.alternate.isWhitespace,
                   pair.typed.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }),
                   pair.alternate.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) })
                else { continue }
                translations[pair.typed, default: []].insert(pair.alternate)
            }
        }

        var result = ""
        for character in text {
            if let alternatives = translations[character] {
                guard alternatives.count == 1, let converted = alternatives.first else { return nil }
                result.append(converted)
            } else {
                guard !character.isLetter else { return nil }
                result.append(character)
            }
        }
        return result
    }

    @MainActor
    static func keyLabel(_ keyCode: UInt16) -> String {
        let special = switch Int(keyCode) {
        case kVK_Return, kVK_ANSI_KeypadEnter: "↩"
        case kVK_Tab: "⇥"
        case kVK_Delete: "⌫"
        case kVK_ForwardDelete: "⌦"
        case kVK_Escape: "⎋"
        case kVK_LeftArrow: "←"
        case kVK_RightArrow: "→"
        case kVK_UpArrow: "↑"
        case kVK_DownArrow: "↓"
        case kVK_Space: String(localized: "Space")
        default: nil as String?
        }
        if let special { return special }
        let functionKeys = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
                            kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20]
        if let position = functionKeys.firstIndex(of: Int(keyCode)) { return "F\(position + 1)" }
        if let data = MacKeyboardLayout.abc.load(),
           let label = character(in: data, keyCode: keyCode, modifiers: 0, keyboardType: UInt32(LMGetKbdType())),
           label.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) {
            return label.uppercased()
        }
        return String(localized: "Key \(keyCode)")
    }

    private static func character(
        in data: Data, keyCode: UInt16, modifiers: UInt32, keyboardType: UInt32
    ) -> Character? {
        data.withUnsafeBytes { bytes in
            guard let layout = bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return nil }
            var deadKeyState: UInt32 = 0
            var length = 0
            var output = [UniChar](repeating: 0, count: 8)
            let status = UCKeyTranslate(
                layout, keyCode, UInt16(kUCKeyActionDown), modifiers, keyboardType, 0,
                &deadKeyState, output.count, &length, &output
            )
            guard status == noErr, deadKeyState == 0, length > 0 else { return nil }
            let text = String(decoding: output.prefix(length), as: UTF16.self)
            return text.count == 1 ? text.first : nil
        }
    }
}
