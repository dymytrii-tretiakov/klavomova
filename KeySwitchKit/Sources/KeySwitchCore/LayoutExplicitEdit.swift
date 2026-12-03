import Foundation

package struct LayoutExplicitEdit {
    package let range: NSRange
    package let original: String
    package let replacement: String

    package init?(range: NSRange, original: String, replacement: String) {
        guard range.location >= 0, range.location < NSNotFound - max(range.length, replacement.utf16.count),
              range.length > 0, range.length == original.utf16.count, !replacement.isEmpty,
              !original.utf16.elementsEqual(replacement.utf16) else { return nil }
        self.range = range
        self.original = original
        self.replacement = replacement
    }

    package var replacementRange: NSRange {
        NSRange(location: range.location, length: replacement.utf16.count)
    }

    package func selectionAfterEdit(_ selection: NSRange) -> NSRange? {
        if selection == range { return replacementRange }
        guard selection.location >= 0, selection.length >= 0,
              selection.location < NSNotFound - selection.length else { return nil }
        if NSMaxRange(selection) <= range.location { return selection }
        guard selection.location >= NSMaxRange(range) else { return nil }
        let start = NSMaxRange(replacementRange).addingReportingOverflow(selection.location - NSMaxRange(range))
        guard !start.overflow, start.partialValue < NSNotFound - selection.length else { return nil }
        return NSRange(location: start.partialValue, length: selection.length)
    }

    package func apply(
        in editor: some LayoutTextEditing, selection: NSRange, isCurrent: () -> Bool
    ) -> Bool {
        guard let finalSelection = selectionAfterEdit(selection),
              isCurrent(), editor.isFocused(), editor.supportsSelectionEditing(),
              editor.text(in: range)?.utf16.elementsEqual(original.utf16) == true,
              editor.selection() == selection, isCurrent() else { return false }

        let changedSelection = selection != range
        var verifiedWrite = false
        defer {
            if changedSelection, !verifiedWrite, isCurrent(), editor.isFocused(),
               editor.text(in: range)?.utf16.elementsEqual(original.utf16) == true,
               editor.selection() == range, isCurrent() {
                _ = editor.select(selection)
            }
        }

        guard !changedSelection || editor.select(range),
              editor.isFocused(), editor.text(in: range)?.utf16.elementsEqual(original.utf16) == true,
              editor.selection() == range, isCurrent(),
              editor.replaceSelection(with: replacement),
              editor.isFocused(),
              editor.text(in: replacementRange)?.utf16.elementsEqual(replacement.utf16) == true else { return false }

        verifiedWrite = true
        let start = NSRange(location: range.location, length: 0)
        let end = NSRange(location: NSMaxRange(replacementRange), length: 0)
        if isCurrent(), let actual = editor.selection(), actual != finalSelection,
           [start, end, range, replacementRange].contains(actual), editor.isFocused(), isCurrent() {
            _ = editor.select(finalSelection)
        }
        return true
    }
}
