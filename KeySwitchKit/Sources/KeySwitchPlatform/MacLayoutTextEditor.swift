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
        ) == .success else { return nil }
        return decodeRect(value)
    }

    /// The caret's screen bounds through Chromium's text marker attributes, for Electron and Chrome fields that
    /// answer `kAXBoundsForRangeParameterizedAttribute` with nothing. Falls back to the character before the caret
    /// when the collapsed caret range has no height.
    func caretBoundsFromTextMarkers() -> CGRect? {
        var selected: CFTypeRef?
        guard AXUIElementCopyAttributeValue(field, "AXSelectedTextMarkerRange" as CFString, &selected) == .success,
              let selected else { return nil }
        if let rect = markerBounds(selected) { return rect }
        guard let start = parameterized("AXStartTextMarkerForTextMarkerRange", selected),
              let previous = parameterized("AXPreviousTextMarkerForTextMarker", start),
              let range = parameterized(
                  "AXTextMarkerRangeForUnorderedTextMarkers", [previous, start] as CFArray
              ) else { return nil }
        return markerBounds(range)
    }

    /// The field's own screen frame, the last resort for placing a suggestion when no text bounds are available.
    func frame() -> CGRect? {
        var position: CFTypeRef?
        var size: CFTypeRef?
        guard AXUIElementCopyAttributeValue(field, kAXPositionAttribute as CFString, &position) == .success,
              AXUIElementCopyAttributeValue(field, kAXSizeAttribute as CFString, &size) == .success,
              let position, let size, CFGetTypeID(position) == AXValueGetTypeID(),
              CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero
        var extent = CGSize.zero
        guard AXValueGetValue(unsafeDowncast(position, to: AXValue.self), .cgPoint, &origin),
              AXValueGetValue(unsafeDowncast(size, to: AXValue.self), .cgSize, &extent),
              origin.x.isFinite, origin.y.isFinite, extent.width > 0, extent.height > 0,
              extent.width.isFinite, extent.height.isFinite else { return nil }
        return CGRect(origin: origin, size: extent)
    }

    private func markerBounds(_ range: CFTypeRef) -> CGRect? {
        decodeRect(parameterized("AXBoundsForTextMarkerRange", range))
    }

    private func parameterized(_ attribute: String, _ parameter: CFTypeRef) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(field, attribute as CFString, parameter, &value) == .success
        else { return nil }
        return value
    }

    private func decodeRect(_ value: CFTypeRef?) -> CGRect? {
        guard let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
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

    /// Writes `text` over the selection through accessibility, and types it instead when the host drops that write.
    ///
    /// Some hosts (Electron chat editors) accept the selection and report the write as done, yet never change the
    /// text. When the write has not shown up after a short wait while the same text is still selected, the
    /// replacement is typed over the selection, and the host is remembered so its later edits are typed at once.
    /// Returns `true` once the text is in place, or when the field changed some other way, which the caller checks.
    func replaceSelection(with text: String) -> Bool {
        guard let target = selection(), target.length > 0, let original = self.text(in: target),
              let pid = hostPID() else {
            return guardedWrite { writeThroughAccessibility(text) }
        }
        if MacTypingHosts.shared.contains(pid) {
            return typeOverSelection(text, at: target)
        }
        guard guardedWrite({ writeThroughAccessibility(text) }) else { return false }
        if waitForText(text, at: target.location, timeout: Self.accessibilityWriteWait) { return true }
        guard self.text(in: target)?.utf16.elementsEqual(original.utf16) == true, selection() == target else {
            return true
        }
        MacTypingHosts.shared.insert(pid)
        ReplacementTrace.event("accessibility write dropped, typing instead")
        return typeOverSelection(text, at: target)
    }

    /// How long a write through accessibility may take to show up before the host is taken to have dropped it.
    /// Chromium-based hosts report an accepted write within a few tens of milliseconds.
    private static let accessibilityWriteWait: TimeInterval = 0.06
    /// How long typed text may take to reach the host's accessibility value.
    private static let typingWait: TimeInterval = 0.3

    private func typeOverSelection(_ text: String, at target: NSRange) -> Bool {
        // Keystrokes go to whatever has focus, so they are sent only while this field still holds the selection.
        guard isFocused(), selection() == target,
              guardedWrite({ MacSyntheticTyping.type(text) }) else { return false }
        return waitForText(text, at: target.location, timeout: Self.typingWait)
    }

    private func writeThroughAccessibility(_ text: String) -> Bool {
        AXUIElementSetAttributeValue(field, kAXSelectedTextAttribute as CFString, text as CFString) == .success
    }

    /// Runs a write under the automatic replacement setting when it applies, so turning the setting off wins.
    private func guardedWrite(_ write: () -> Bool) -> Bool {
        guard let automaticReplacement else { return write() }
        // The Settings action may briefly wait for this cross-process write.
        guard AXUIElementSetMessagingTimeout(field, 0.05) == .success else { return false }
        // The timeout is stored on the element, so without the reset it would also cut short the reads and the
        // caret rollback that follow, and any later edit through the same element.
        defer { AXUIElementSetMessagingTimeout(field, 0) }
        return automaticReplacement.permission.replaceIfEnabled(for: automaticReplacement.token, write)
    }

    private func waitForText(_ text: String, at location: Int, timeout: TimeInterval) -> Bool {
        let range = NSRange(location: location, length: text.utf16.count)
        let deadline = Date.now.addingTimeInterval(timeout)
        while true {
            if self.text(in: range)?.utf16.elementsEqual(text.utf16) == true { return true }
            guard Date.now < deadline else { return false }
            Thread.sleep(forTimeInterval: 0.005)
        }
    }

    private func hostPID() -> pid_t? {
        var pid: pid_t = 0
        return AXUIElementGetPid(field, &pid) == .success && pid > 0 ? pid : nil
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
