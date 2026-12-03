package struct CleaningInputSession {
    package static let maximumDuration: Duration = .seconds(120)

    package private(set) var deadline: ContinuousClock.Instant?

    package init() {}

    package static func supports(_ duration: Duration) -> Bool {
        duration > .zero && duration <= maximumDuration
    }

    package mutating func start(for duration: Duration, at now: ContinuousClock.Instant) -> Bool {
        guard deadline == nil, Self.supports(duration) else { return false }
        deadline = now.advanced(by: duration)
        return true
    }

    package func hasExpired(at now: ContinuousClock.Instant) -> Bool {
        deadline.map { now >= $0 } ?? false
    }

    @discardableResult
    package mutating func end() -> Bool {
        guard deadline != nil else { return false }
        deadline = nil
        return true
    }
}
