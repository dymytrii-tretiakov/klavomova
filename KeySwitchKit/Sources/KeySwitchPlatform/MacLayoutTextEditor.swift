import ApplicationServices
import Foundation
import KeySwitchCore

struct MacLayoutTextEditor: LayoutTextEditing {
    // The string value of kAXAttachmentTextAttribute, which is imported as a mutable C global.
    private static let attachmentAttribute = NSAttributedString.Key("AXAttachment")
    let field: AXUIElement
    let matchesFocus: () -> Bool
    var automaticReplacement: (permission: AutomaticReplacementPermission, token: UUID)?

    func isFocused() -> Bool {
        matchesFocus()
    }

    func selection() -> NSRange? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(field, kAXSelectedTextRangeAttribute as CFString, &value) == .success,
              let range = decodeRange(value) else { return nil }
        var ranges: CFTypeRef?
        switch AXUIElementCopyAttributeValue(field, kAXSelectedTextRangesAttribute as CFString, &ranges) {
        case .success:
            guard let selections = ranges as? [CFTypeRef] else { return nil }
            if selections.isEmpty { return range.length == 0 ? range : nil }
            return selections.count == 1 && decodeRange(selections[0]) == range ? range : nil
        case .attributeUnsupported, .noValue, .notImplemented:
            return range
        default:
            return nil
        }
    }

    func text(in range: NSRange) -> String? {
        guard let parameter = makeValue(for: range) else { return nil }
        var value: CFTypeRef?
        let result = AXUIElementCopyParameterizedAttributeValue(
            field, kAXStringForRangeParameterizedAttribute as CFString, parameter, &value
        )
        return result == .success ? value as? String : nil
    }

    func inlineObjectRanges(in range: NSRange) -> [NSRange]? {
        guard let parameter = makeValue(for: range) else { return nil }
        var value: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(
            field, kAXAttributedStringForRangeParameterizedAttribute as CFString, parameter, &value
        ) == .success, let text = value as? NSAttributedString, text.length == range.length else { return nil }

        var objects: [NSRange] = []
        text.enumerateAttribute(Self.attachmentAttribute, in: NSRange(location: 0, length: text.length)) { value, span, _ in
            guard value != nil else { return }
            objects.append(NSRange(location: range.location + span.location, length: span.length))
        }
        return objects
    }

    func bounds(for range: NSRange) -> CGRect? {
        guard let parameter = makeValue(for: range) else { return nil }
        var value: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(
            field, kAXBoundsForRangeParameterizedAttribute as CFString, parameter, &value
        ) == .success, let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        let bounds = unsafeDowncast(value, to: AXValue.self)
        var rect = CGRect.zero
        guard AXValueGetType(bounds) == .cgRect, AXValueGetValue(bounds, .cgRect, &rect),
              rect.origin.x.isFinite, rect.origin.y.isFinite, rect.width.isFinite, rect.height.isFinite,
              rect.height > 0, rect.width >= 0 else { return nil }
        return rect
    }

    func supportsSelectionEditing() -> Bool {
        isSettable(kAXSelectedTextRangeAttribute) && isSettable(kAXSelectedTextAttribute)
    }

    func select(_ range: NSRange) -> Bool {
        guard let value = makeValue(for: range) else { return false }
        return AXUIElementSetAttributeValue(field, kAXSelectedTextRangeAttribute as CFString, value) == .success
    }

    func replaceSelection(with text: String) -> Bool {
        func replace() -> Bool {
            AXUIElementSetAttributeValue(field, kAXSelectedTextAttribute as CFString, text as CFString) == .success
        }
        if let automaticReplacement {
            // The Settings action may briefly wait for this cross-process write.
            guard AXUIElementSetMessagingTimeout(field, 0.05) == .success else { return false }
            // The timeout is stored on the element, so without the reset it would also cut short the reads and the
            // caret rollback that follow, and any later edit through the same element.
            defer { AXUIElementSetMessagingTimeout(field, 0) }
            return automaticReplacement.permission.replaceIfEnabled(for: automaticReplacement.token, replace)
        }
        return replace()
    }

    private func makeValue(for range: NSRange) -> AXValue? {
        var value = CFRange(location: range.location, length: range.length)
        return AXValueCreate(.cfRange, &value)
    }

    private func decodeRange(_ value: CFTypeRef?) -> NSRange? {
        guard let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        let rangeValue = unsafeDowncast(value, to: AXValue.self)
        guard AXValueGetType(rangeValue) == .cfRange, AXValueGetValue(rangeValue, .cfRange, &range),
              range.location >= 0, range.length >= 0 else { return nil }
        return NSRange(location: range.location, length: range.length)
    }

    private func isSettable(_ attribute: String) -> Bool {
        var settable: DarwinBoolean = false
        let result = AXUIElementIsAttributeSettable(field, attribute as CFString, &settable)
        return result == .success && settable.boolValue
    }
}
