import AppKit
import ApplicationServices
import Carbon
import KeySwitchCore

public struct MacLayoutSelection {
    fileprivate let pid: pid_t
    fileprivate let editor: MacLayoutTextEditor
    fileprivate let edit: LayoutExplicitEdit
    fileprivate let source: MacKeyboardLayout
}

// Carry only the retained AX identity across executors. Each executor creates its own editor.
struct LayoutFieldReference: @unchecked Sendable {
    let element: AXUIElement
}

@MainActor
final class MacExplicitLayoutCorrection {
    private struct Undo {
        let editor: MacLayoutTextEditor
        let pid: pid_t
        let edit: LayoutExplicitEdit
        let source: MacKeyboardLayout
        let requiresTrailingSpace: Bool
    }

    private var lastEdit: Undo?
    private lazy var layouts = MacKeyboardLayouts()

    var hasUndo: Bool { lastEdit != nil }

    func captureSelection() -> MacLayoutSelection? {
        guard Self.isSafe, let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              pid != ProcessInfo.processInfo.processIdentifier,
              let source = MacKeyboardLayout.selected(), let layouts,
              layouts.alternate(of: source).selectableSource() != nil else { return nil }
        let focus = KeyboardFocus()
        guard let field = focus.textField(in: pid) else { return nil }
        let editor = MacLayoutTextEditor(field: field) {
            focus.textField(in: pid).map { CFEqual(field, $0) } == true
        }
        guard let selection = editor.selection(), (1...8192).contains(selection.length),
              selection.location < NSNotFound - selection.length,
              let text = editor.text(in: selection), !text.contains("\u{FFFC}"),
              editor.inlineObjectRanges(in: selection)?.isEmpty != false,
              let replacement = layouts.convertSelection(text, from: source, keyboardType: UInt32(LMGetKbdType())),
              let edit = LayoutExplicitEdit(range: selection, original: text, replacement: replacement)
        else { return nil }

        return MacLayoutSelection(pid: pid, editor: editor, edit: edit, source: source)
    }

    func correct(_ snapshot: MacLayoutSelection) -> Bool {
        guard let target = layouts?.alternate(of: snapshot.source).selectableSource(),
              snapshot.edit.apply(
                  in: snapshot.editor, selection: snapshot.edit.range,
                  isCurrent: { Self.isCurrent(pid: snapshot.pid, layout: snapshot.source) }
              ) else { return false }
        record(
            editor: snapshot.editor, pid: snapshot.pid, range: snapshot.edit.range, original: snapshot.edit.original,
            replacement: snapshot.edit.replacement, source: snapshot.source, requiresTrailingSpace: false
        )
        if Self.isCurrent(pid: snapshot.pid, layout: snapshot.source), snapshot.editor.isFocused() {
            _ = TISSelectInputSource(target)
        }
        return true
    }

    func record(
        editor: MacLayoutTextEditor, pid: pid_t, range: NSRange, original: String, replacement: String,
        source: MacKeyboardLayout, requiresTrailingSpace: Bool = true
    ) {
        guard let edit = LayoutExplicitEdit(
            range: NSRange(location: range.location, length: replacement.utf16.count),
            original: replacement, replacement: original
        ) else { return }
        lastEdit = Undo(editor: editor, pid: pid, edit: edit, source: source, requiresTrailingSpace: requiresTrailingSpace)
    }

    func undo() -> Bool {
        guard Self.isSafe, let lastEdit, let layout = MacKeyboardLayout.selected(),
              let target = lastEdit.source.selectableSource(),
              lastEdit.editor.isFocused(), let selection = lastEdit.editor.selection() else { return false }
        let edit = lastEdit.edit
        if lastEdit.requiresTrailingSpace {
            let space = NSRange(location: NSMaxRange(edit.range), length: 1)
            guard lastEdit.editor.text(in: space) == " " else { return false }
        }
        guard edit.apply(
            in: lastEdit.editor, selection: selection,
            isCurrent: { Self.isCurrent(pid: lastEdit.pid, layout: layout) }
        ) else { return false }

        self.lastEdit = nil
        if Self.isCurrent(pid: lastEdit.pid, layout: layout), lastEdit.editor.isFocused(),
           layout != lastEdit.source {
            _ = TISSelectInputSource(target)
        }
        return true
    }

    private static func isCurrent(pid: pid_t, layout: MacKeyboardLayout) -> Bool {
        isSafe && NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
            && MacKeyboardLayout.selected() == layout
    }

    private static var isSafe: Bool {
        AXIsProcessTrusted() && !IsSecureEventInputEnabled()
    }
}
