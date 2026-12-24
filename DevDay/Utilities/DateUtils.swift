import Foundation

enum DateUtils {
    static let calendar = Calendar.current

    static func startOfDay(_ date: Date) -> Date {
        calendar.startOfDay(for: date)
    }

    static func date(byAddingDays days: Int, to date: Date = .now) -> Date {
        calendar.date(byAdding: .day, value: days, to: startOfDay(date)) ?? date
    }

    static func isoDayString(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    static func parseDay(_ string: String?) -> Date? {
        guard let raw = string?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        return DateParser.parse(raw)
    }

    static func relativeDueLabel(_ date: Date, now: Date = .now) -> String {
        let cal = Calendar.current
        if cal.isDate(date, inSameDayAs: now) { return "Today" }
        if let tomorrow = cal.date(byAdding: .day, value: 1, to: now), cal.isDate(date, inSameDayAs: tomorrow) {
            return "Tomorrow"
        }
        if let yesterday = cal.date(byAdding: .day, value: -1, to: now), cal.isDate(date, inSameDayAs: yesterday) {
            return "Yesterday"
        }
        let sameYear = cal.component(.year, from: date) == cal.component(.year, from: now)
        return date.formatted(.dateTime.month(.abbreviated).day().year(sameYear ? .omitted : .defaultDigits))
    }

    static func completedLabel(_ date: Date) -> String {
        date.formatted(.dateTime.month(.abbreviated).day().hour().minute())
    }
}

enum DateParser {
    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar.current
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private static let isoFormatter = ISO8601DateFormatter()

    static func parse(_ raw: String, now: Date = .now) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        guard !lower.isEmpty else { return nil }

        let cal = Calendar.current
        switch lower {
        case "today", "tonight", "eod", "end of day": return cal.startOfDay(for: now)
        case "tomorrow", "tmr", "tmrw": return cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now))
        case "yesterday": return cal.date(byAdding: .day, value: -1, to: cal.startOfDay(for: now))
        case "next week": return cal.date(byAdding: .day, value: 7, to: cal.startOfDay(for: now))
        case "next month": return cal.date(byAdding: .month, value: 1, to: cal.startOfDay(for: now))
        default: break
        }

        if let date = dayFormatter.date(from: trimmed) {
            return cal.startOfDay(for: date)
        }
        if let date = isoFormatter.date(from: trimmed) {
            return cal.startOfDay(for: date)
        }

        // Loose date formats such as "Dec 25" or "25 Dec 2026".
        for format in ["MMM d, yyyy", "MMM d yyyy", "MMMM d, yyyy", "MMMM d yyyy", "d MMM yyyy", "MMM d", "MMMM d"] {
            let f = DateFormatter()
            f.calendar = cal
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = format
            if let date = f.date(from: trimmed) {
                if format.contains("y") { return cal.startOfDay(for: date) }
                let year = cal.component(.year, from: now)
                var comps = cal.dateComponents([.month, .day], from: date)
                comps.year = year
                if let candidate = cal.date(from: comps) {
                    return cal.startOfDay(for: candidate < cal.startOfDay(for: now)
                        ? cal.date(byAdding: .year, value: 1, to: candidate) ?? candidate
                        : candidate)
                }
            }
        }

        // Weekday names mean the next occurrence of that weekday (never today).
        let weekdayNames = ["sunday": 1, "monday": 2, "tuesday": 3, "wednesday": 4, "thursday": 5, "friday": 6, "saturday": 7]
        let stripped = lower.replacingOccurrences(of: "next ", with: "").trimmingCharacters(in: .whitespaces)
        if let target = weekdayNames[stripped] {
            let today = cal.startOfDay(for: now)
            let current = cal.component(.weekday, from: today)
            var delta = (target - current + 7) % 7
            if delta == 0 { delta = 7 }
            return cal.date(byAdding: .day, value: delta, to: today)
        }

        // "in 3 days", "in 2 weeks"
        let parts = lower.split(separator: " ")
        if parts.count == 3, parts[0] == "in", let n = Int(parts[1]) {
            if parts[2].hasPrefix("day") { return cal.date(byAdding: .day, value: n, to: cal.startOfDay(for: now)) }
            if parts[2].hasPrefix("week") { return cal.date(byAdding: .day, value: n * 7, to: cal.startOfDay(for: now)) }
        }

        return nil
    }
}
