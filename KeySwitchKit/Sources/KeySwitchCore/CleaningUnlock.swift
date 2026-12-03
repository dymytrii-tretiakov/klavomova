public enum CleaningDuration: Int, CaseIterable, Identifiable, Sendable {
    case short = 30
    case standard = 60
    case long = 120

    public var id: Self { self }
    public var duration: Duration { .seconds(rawValue) }
}

package enum CleaningUnlockKey: Sendable {
    case letter(Character)
    case incorrect
    case delete
    case returnDown(UInt16)
    case returnUp(UInt16)
}

public struct CleaningUnlockProgress: Equatable, Sendable {
    public enum Feedback: Equatable, Sendable {
        case none, incorrectLetter, incomplete, ready
    }

    public static let command = Array("unlock")
    public private(set) var matched = 0
    public private(set) var feedback: Feedback = .none
    /// Counts rejected keys, so two wrong keys in a row are still two distinct changes for the screen.
    public private(set) var mistakes = 0
    private var submittedKey: UInt16?

    public init() {}

    package mutating func consume(_ key: CleaningUnlockKey) -> Bool {
        switch key {
        case .returnUp(let code):
            guard submittedKey == code else { return false }
            submittedKey = nil
            return true
        case .returnDown(let code):
            if matched == Self.command.count {
                submittedKey = code
            } else {
                feedback = .incomplete
            }
        case .delete:
            submittedKey = nil
            matched = max(0, matched - 1)
            feedback = .none
        case .letter(let character):
            submittedKey = nil
            if matched < Self.command.count, character == Self.command[matched] {
                matched += 1
                feedback = matched == Self.command.count ? .ready : .none
            } else {
                matched = character == Self.command.first ? 1 : 0
                feedback = .incorrectLetter
                mistakes += 1
            }
        case .incorrect:
            submittedKey = nil
            matched = 0
            feedback = .incorrectLetter
            mistakes += 1
        }
        return false
    }
}
