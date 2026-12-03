import ApplicationServices
import Foundation
import Synchronization

/// Types text into the frontmost field with synthetic keyboard events, for hosts that accept a selection through
/// accessibility but silently drop a write to `kAXSelectedTextAttribute` (Electron chat editors, for example).
enum MacSyntheticTyping {
    /// Stored in `eventSourceUserData` of every event posted here, so LayoutFlip's own taps can ignore them.
    static let marker: Int64 = 0x4C61_7946_6C69_70 // "LayFlip"

    /// The most UTF-16 units one keyboard event carries; longer strings are split across several events.
    static let maximumChunk = 20

    static func isOwn(_ event: CGEvent) -> Bool {
        event.getIntegerValueField(.eventSourceUserData) == marker
    }

    /// Splits `text` into pieces of at most `maximumChunk` UTF-16 units without cutting a character in two.
    static func chunks(of text: String) -> [[UniChar]] {
        var chunks: [[UniChar]] = []
        var current: [UniChar] = []
        for character in text {
            let units = Array(String(character).utf16)
            if !current.isEmpty, current.count + units.count > maximumChunk {
                chunks.append(current)
                current = []
            }
            current.append(contentsOf: units)
        }
        if !current.isEmpty { chunks.append(current) }
        return chunks
    }

    /// Posts `text` as key presses. A private event source keeps the user's held modifiers out of the events, and the
    /// flags are cleared so a Shift still held after a double Shift does not reach the host.
    static func type(_ text: String) -> Bool {
        guard let source = CGEventSource(stateID: .privateState) else { return false }
        source.userData = marker
        let pieces = chunks(of: text)
        guard !pieces.isEmpty else { return false }
        for piece in pieces {
            guard let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true),
                  let up = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false) else { return false }
            for event in [down, up] {
                event.flags = []
                event.setIntegerValueField(.eventSourceUserData, value: marker)
                piece.withUnsafeBufferPointer {
                    event.keyboardSetUnicodeString(stringLength: $0.count, unicodeString: $0.baseAddress)
                }
            }
            down.post(tap: .cgSessionEventTap)
            up.post(tap: .cgSessionEventTap)
        }
        return true
    }
}

/// Processes seen dropping accessibility writes during this launch. Their later edits are typed straight away
/// instead of first waiting for a write that never shows up.
final class MacTypingHosts: Sendable {
    static let shared = MacTypingHosts()

    private let pids = Mutex<Set<pid_t>>([])

    func contains(_ pid: pid_t) -> Bool {
        pids.withLock { $0.contains(pid) }
    }

    func insert(_ pid: pid_t) {
        pids.withLock { _ = $0.insert(pid) }
    }
}
