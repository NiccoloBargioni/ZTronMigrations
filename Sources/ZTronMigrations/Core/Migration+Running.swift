import Foundation

// MARK: - Naming

extension Migration {
    // Django: django.db.migrations.migration.Migration.suggest_name
    /// Suggests a name for what the migration's operations do, without its number.
    ///
    /// Names are not guaranteed to be unique. The fallback contains the time, to make a clash between
    /// two branches unlikely.
    ///
    /// - Parameters:
    ///   - now: The time the fallback name `auto_<timestamp>` is made from.
    ///   - timeZone: The time zone the timestamp is written in. Django uses local time.
    /// - Returns: `initial`, the name fragments of the operations joined by `_`, or `auto_<timestamp>`
    ///   when an operation has no fragment.
    package func suggestName(now: Date, timeZone: TimeZone = .current) -> String {
        if initial == true {
            return "initial"
        }
        let operations = operationList.list
        let fragments = operations.compactMap(\.migrationNameFragment).filter { !$0.isEmpty }.map(Self.wordsOnly)
        if fragments.isEmpty || fragments.count != operations.count {
            return "auto_\(Self.nameTimestamp(now, timeZone: timeZone))"
        }
        var name = fragments[0]
        for fragment in fragments.dropFirst() {
            let newName = "\(name)_\(fragment)"
            if newName.unicodeScalars.count > 52 {
                name = "\(name)_and_more"
                break
            }
            name = newName
        }
        return name
    }

    // Django: django.db.migrations.utils.get_migration_name_timestamp
    /// The time as `yyyyMMdd_HHmm`, the form a generated migration name carries.
    package static func nameTimestamp(_ date: Date, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyyMMdd_HHmm"
        return formatter.string(from: date)
    }

    /// Python: `re.sub(r"\W+", "_", name)`. Every run of characters that are not letters, digits or
    /// underscores becomes one underscore.
    private static func wordsOnly(_ name: String) -> String {
        var result = ""
        var inRun = false
        for character in name {
            if character.isLetter || character.isNumber || character == "_" {
                result.append(character)
                inRun = false
            } else if !inRun {
                result.append("_")
                inRun = true
            }
        }
        return result
    }
}
