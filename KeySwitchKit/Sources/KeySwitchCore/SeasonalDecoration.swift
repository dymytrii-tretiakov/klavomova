import Foundation

public enum SeasonalEffect: String, CaseIterable, Sendable {
    case garland
    case snow
}

public enum SeasonalDecoration {
    public static func isInSeason(on date: Date, in timeZone: TimeZone = .autoupdatingCurrent) -> Bool {
        season(on: date, in: timeZone) != nil
    }

    /// The year a season began in (18 December – 15 January), or `nil` outside one. January belongs to the
    /// season that started the previous December, so one season keeps one identity across New Year.
    public static func season(on date: Date, in timeZone: TimeZone = .autoupdatingCurrent) -> Int? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        guard let year = parts.year, let month = parts.month, let day = parts.day else { return nil }
        if month == 12, day >= 18 { return year }
        if month == 1, day <= 15 { return year - 1 }
        return nil
    }
}
