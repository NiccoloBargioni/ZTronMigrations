import Foundation

/// The text form in which Django's SQLite backend stores a `DateTimeField`: `str()` of a naive UTC
/// `datetime`, that is `yyyy-MM-dd HH:mm:ss` followed by `.ffffff` unless the microseconds are zero.
///
/// The history table uses it for its `applied` column, so that a file migrated by this package can
/// be read by Django and the reverse. The conversion is plain arithmetic on the proleptic Gregorian
/// calendar; it uses no formatter, locale or time zone database.
package enum DjangoDateTime {
    /// 0001-01-01 00:00:00 and 9999-12-31 23:59:59, the range of Python's `datetime`.
    private static let range: ClosedRange<Double> = -62_135_596_800...253_402_300_799

    /// The text Django would store for `date`. A date outside Python's range is clamped to it.
    package static func string(from date: Date) -> String {
        let interval = date.timeIntervalSince1970
        let clamped = interval.isNaN ? 0 : min(max(interval, range.lowerBound), range.upperBound)
        let microseconds = Int64((clamped * 1_000_000).rounded())
        let seconds = floorDivide(microseconds, 1_000_000)
        let fraction = Int(microseconds - seconds * 1_000_000)
        let days = floorDivide(seconds, 86_400)
        let secondOfDay = Int(seconds - days * 86_400)
        let (year, month, day) = civil(fromDays: Int(days))
        let text = "\(pad(year, 4))-\(pad(month, 2))-\(pad(day, 2)) " +
            "\(pad(secondOfDay / 3600, 2)):\(pad(secondOfDay / 60 % 60, 2)):\(pad(secondOfDay % 60, 2))"
        return fraction == 0 ? text : "\(text).\(pad(fraction, 6))"
    }

    /// Reads Django's form, and the ISO form SQLite.swift stores a `Date` in
    /// (`yyyy-MM-dd'T'HH:mm:ss.SSS`). A trailing `Z` or `±HH:MM` offset is honoured; without one the
    /// text is UTC.
    ///
    /// - Returns: `nil` for text in neither form.
    package static func date(from text: String) -> Date? {
        let bytes = Array(text.utf8)
        func number(_ start: Int, _ length: Int) -> Int? {
            guard start + length <= bytes.count else { return nil }
            var value = 0
            for byte in bytes[start..<start + length] {
                guard (48...57).contains(byte) else { return nil }
                value = value * 10 + Int(byte) - 48
            }
            return value
        }
        func byte(_ index: Int) -> UInt8? {
            index < bytes.count ? bytes[index] : nil
        }
        // Python's datetime starts at year 1, and the calendar arithmetic below relies on it.
        guard let year = number(0, 4), byte(4) == 45, let month = number(5, 2), byte(7) == 45,
              let day = number(8, 2), year >= 1, (1...12).contains(month), (1...31).contains(day) else {
            return nil
        }
        // Whole microseconds, so that the only rounding is the final conversion to seconds.
        var microseconds = Int64(days(fromCivil: year, month, day)) * 86_400_000_000
        guard bytes.count > 10 else {
            return Date(timeIntervalSince1970: Double(microseconds) / 1_000_000)
        }
        guard byte(10) == 32 || byte(10) == 84, let hour = number(11, 2), byte(13) == 58,
              let minute = number(14, 2), byte(16) == 58, let second = number(17, 2),
              hour < 24, minute < 60, second < 61 else {
            return nil
        }
        microseconds += Int64(hour * 3600 + minute * 60 + second) * 1_000_000
        var index = 19
        if byte(index) == 46 {
            index += 1
            var unit: Int64 = 100_000
            while let digit = byte(index), (48...57).contains(digit) {
                microseconds += Int64(digit - 48) * unit
                unit /= 10
                index += 1
            }
        }
        guard let offset = zoneOffset(bytes, index, number) else {
            return nil
        }
        return Date(timeIntervalSince1970: Double(microseconds - Int64(offset) * 1_000_000) / 1_000_000)
    }

    /// The offset in seconds of a zone suffix that starts at `index`: nothing, `Z`, or `±HH:MM`.
    private static func zoneOffset(_ bytes: [UInt8], _ index: Int, _ number: (Int, Int) -> Int?) -> Int? {
        guard index < bytes.count else {
            return 0
        }
        if bytes[index] == 90, index + 1 == bytes.count {
            return 0
        }
        guard bytes[index] == 43 || bytes[index] == 45, index + 6 == bytes.count, bytes[index + 3] == 58,
              let hours = number(index + 1, 2), let minutes = number(index + 4, 2) else {
            return nil
        }
        return (bytes[index] == 45 ? -1 : 1) * (hours * 3600 + minutes * 60)
    }

    private static func floorDivide(_ value: Int64, _ divisor: Int64) -> Int64 {
        let quotient = value / divisor
        return value % divisor < 0 ? quotient - 1 : quotient
    }

    private static func pad(_ value: Int, _ width: Int) -> String {
        let digits = String(value)
        return String(repeating: "0", count: max(0, width - digits.count)) + digits
    }

    // Howard Hinnant, "chrono-Compatible Low-Level Date Algorithms", civil_from_days, without its
    // branch for days before 0000-03-01, which the clamp to Python's range rules out.
    private static func civil(fromDays days: Int) -> (year: Int, month: Int, day: Int) {
        let shifted = days + 719_468
        let era = shifted / 146_097
        let dayOfEra = shifted - era * 146_097
        let yearOfEra = (dayOfEra - dayOfEra / 1460 + dayOfEra / 36_524 - dayOfEra / 146_096) / 365
        let dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100)
        let monthIndex = (5 * dayOfYear + 2) / 153
        let day = dayOfYear - (153 * monthIndex + 2) / 5 + 1
        let month = monthIndex < 10 ? monthIndex + 3 : monthIndex - 9
        return (yearOfEra + era * 400 + (month <= 2 ? 1 : 0), month, day)
    }

    // Howard Hinnant, "chrono-Compatible Low-Level Date Algorithms", days_from_civil, without its
    // branch for negative years: the year is 1 or later.
    private static func days(fromCivil year: Int, _ month: Int, _ day: Int) -> Int {
        let year = month <= 2 ? year - 1 : year
        let era = year / 400
        let yearOfEra = year - era * 400
        let dayOfYear = (153 * (month > 2 ? month - 3 : month + 9) + 2) / 5 + day - 1
        let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
        return era * 146_097 + dayOfEra - 719_468
    }
}
