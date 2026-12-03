import AppKit
import Carbon

public enum MacLayoutPanelKey: Equatable {
    case move(backward: Bool)
    case activate
    case dismiss
    case ignoreRepeat

    public init?(keyCode: UInt16, modifiers: NSEvent.ModifierFlags, isRepeat: Bool) {
        let modifiers = modifiers.intersection([.command, .control, .option, .shift])
        let key = Int(keyCode)
        guard modifiers.isEmpty || (key == kVK_Tab && modifiers == .shift) else { return nil }

        switch key {
        case kVK_Tab:
            self = .move(backward: modifiers.contains(.shift))
        case kVK_UpArrow, kVK_LeftArrow:
            self = .move(backward: true)
        case kVK_DownArrow, kVK_RightArrow:
            self = .move(backward: false)
        case kVK_Return, kVK_ANSI_KeypadEnter, kVK_Space:
            self = isRepeat ? .ignoreRepeat : .activate
        case kVK_Escape:
            self = .dismiss
        default:
            return nil
        }
    }
}
