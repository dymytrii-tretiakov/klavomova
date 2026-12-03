import Foundation

public enum SeasonalEffect: String, CaseIterable, Sendable {
    case garland
    case snow
}

public enum SeasonalDecoration {
    public static func isInSeason(on date: Date, in timeZone: TimeZone = .autoupdatingCurrent) -> Bool {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.month, .day], from: date)
        guard let month = parts.month, let day = parts.day else { return false }
        return (month == 12 && day >= 18) || (month == 1 && day <= 15)
    }
}
