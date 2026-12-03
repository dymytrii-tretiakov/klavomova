public struct LayoutCandidate: Equatable, Sendable {
    public let typed: String
    public let alternate: String

    public init(typed: String, alternate: String) {
        self.typed = typed
        self.alternate = alternate
    }
}

public struct LayoutInputBuffer: Sendable {
    private struct KeyPair: Sendable {
        let typed: Character
        let alternate: Character
    }

    private var keys: [KeyPair] = []
    private var overflowed = false

    public init() {}

    public var hasPendingKeys: Bool {
        overflowed || !keys.isEmpty
    }

    public mutating func append(typed: Character, alternate: Character) {
        guard typed.isLetter || alternate.isLetter else {
            reset()
            return
        }
        guard !overflowed else { return }
        guard keys.count < 64 else {
            keys.removeAll(keepingCapacity: true)
            overflowed = true
            return
        }
        keys.append(KeyPair(typed: typed, alternate: alternate))
    }

    @discardableResult
    public mutating func backspace() -> Bool {
        keys.popLast() != nil
    }

    public mutating func finishWord() -> LayoutCandidate? {
        defer { reset() }
        guard !keys.isEmpty else { return nil }
        return LayoutCandidate(
            typed: String(keys.map(\.typed)),
            alternate: String(keys.map(\.alternate))
        )
    }

    public mutating func reset() {
        keys.removeAll(keepingCapacity: true)
        overflowed = false
    }
}
