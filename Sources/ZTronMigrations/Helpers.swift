import Foundation
import SQLite

// MARK: - SQL assembly

/// Joins expressions the way the fork's internal `String.join` does: templates with `separator`
/// between them, bindings in order.
package func join(_ expressions: [Expressible], separator: String = " ") -> SQLite.Expression<Void> {
    var templates = [String]()
    var bindings = [Binding?]()
    for expressible in expressions {
        let expression = expressible.expression
        templates.append(expression.template)
        bindings.append(contentsOf: expression.bindings)
    }
    return SQLite.Expression<Void>(templates.joined(separator: separator), bindings)
}

/// A keyword or other fixed SQL text. Never called with a client value.
package func keyword(_ text: String) -> SQLite.Expression<Void> {
    SQLite.Expression<Void>(literal: text)
}

/// An identifier quoted by the library.
package func quoteName(_ name: String) -> String {
    SQLite.Expression<Void>(name).template
}

/// A quoted identifier as an expression.
package func column(_ name: String) -> SQLite.Expression<Void> {
    SQLite.Expression<Void>(name)
}

// Django: django.db.backends.sqlite3.schema.DatabaseSchemaEditor.quote_value
/// The SQL literal for a bound value, or `nil` for a type SQLite.swift cannot bind.
package func quoteValue(_ value: Binding?) -> String? {
    guard let value else { return "NULL" }
    switch value {
    case let bool as Bool:
        return bool ? "1" : "0"
    case let integer as Int64:
        return String(integer)
    case let integer as Int:
        return String(integer)
    case let double as Double:
        return String(describing: double)
    case let string as String:
        return "'" + string.replacingOccurrences(of: "'", with: "''") + "'"
    case let blob as Blob:
        return "X'" + blob.bytes.map { byte in
            (byte < 16 ? "0" : "") + String(byte, radix: 16)
        }.joined() + "'"
    default:
        return nil
    }
}

// MARK: - Python semantics

/// `str < str` in Python: by code point, not by Unicode collation.
extension String {
    /// The string as SQLite folds a name to compare it: the letters `A` to `Z` in lower case and every
    /// other character unchanged. SQLite ignores case in the ASCII range only, so `Ä` and `ä` differ.
    package var sqliteFolded: String {
        // Built from scalars, not with `String(bytes:encoding:)`, which drops a leading U+FEFF.
        var folded = String.UnicodeScalarView()
        for scalar in unicodeScalars {
            folded.append(("A"..."Z").contains(scalar) ? Unicode.Scalar(UInt8(scalar.value) + 0x20) : scalar)
        }
        return String(folded)
    }
}

package func pythonLess(_ lhs: String, _ rhs: String) -> Bool {
    lhs.unicodeScalars.lexicographicallyPrecedes(rhs.unicodeScalars)
}

/// `repr(str)` for the strings that occur in Django's messages.
package func pythonRepr(_ string: String) -> String {
    let quote: Unicode.Scalar = string.contains("'") && !string.contains("\"") ? "\"" : "'"
    var result = String.UnicodeScalarView()
    result.append(quote)
    for scalar in string.unicodeScalars {
        switch scalar {
        case "\\":
            result.append(contentsOf: "\\\\".unicodeScalars)
        case "\n":
            result.append(contentsOf: "\\n".unicodeScalars)
        case "\r":
            result.append(contentsOf: "\\r".unicodeScalars)
        case "\t":
            result.append(contentsOf: "\\t".unicodeScalars)
        case quote:
            result.append("\\")
            result.append(scalar)
        default:
            result.append(scalar)
        }
    }
    result.append(quote)
    return String(result)
}

/// `repr(list_of_str)`: `['a', 'b']`.
package func pythonRepr(_ strings: [String]) -> String {
    "[" + strings.map { pythonRepr($0) }.joined(separator: ", ") + "]"
}

/// `str.title()` for an ASCII word: first letter upper case, the rest lower case.
package func pythonCapitalized(_ string: String) -> String {
    string.prefix(1).uppercased() + string.dropFirst().lowercased()
}

// MARK: - Name digests

// Django: django.db.backends.utils.names_digest
/// The first `length` hexadecimal digits of the MD5 of the concatenated names.
///
/// The digest shortens generated index and constraint names. It is not used for security.
package func namesDigest(_ names: [String], length: Int) -> String {
    String(MD5.hexDigest(names.flatMap { Array($0.utf8) }).prefix(length))
}

/// RFC 1321, written out because the package has no dependency that provides it on every platform.
package enum MD5 {
    private static let shifts: [UInt32] = [
        7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22,
        5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20,
        4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23,
        6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21
    ]

    private static let constants: [UInt32] = (0..<64).map { index in
        UInt32(truncatingIfNeeded: Int64(abs(sin(Double(index + 1))) * 4_294_967_296))
    }

    package static func hexDigest(_ message: [UInt8]) -> String {
        digest(message).map { byte in
            (byte < 16 ? "0" : "") + String(byte, radix: 16)
        }.joined()
    }

    package static func digest(_ message: [UInt8]) -> [UInt8] {
        var state: [UInt32] = [0x6745_2301, 0xefcd_ab89, 0x98ba_dcfe, 0x1032_5476]
        let bytes = padded(message)
        for chunk in stride(from: 0, to: bytes.count, by: 64) {
            let words = (0..<16).map { index -> UInt32 in
                let base = chunk + index * 4
                return UInt32(bytes[base]) | UInt32(bytes[base + 1]) << 8 |
                    UInt32(bytes[base + 2]) << 16 | UInt32(bytes[base + 3]) << 24
            }
            let round = process(words, state)
            for index in 0..<4 {
                state[index] = state[index] &+ round[index]
            }
        }
        return state.flatMap { word in
            (0..<4).map { UInt8(truncatingIfNeeded: word >> UInt32($0 * 8)) }
        }
    }

    private static func padded(_ message: [UInt8]) -> [UInt8] {
        var bytes = message
        let bitLength = UInt64(message.count) &* 8
        bytes.append(0x80)
        while bytes.count % 64 != 56 {
            bytes.append(0)
        }
        for shift in stride(from: 0, to: 64, by: 8) {
            bytes.append(UInt8(truncatingIfNeeded: bitLength >> UInt64(shift)))
        }
        return bytes
    }

    private static func process(_ words: [UInt32], _ state: [UInt32]) -> [UInt32] {
        var (first, second, third, fourth) = (state[0], state[1], state[2], state[3])
        for index in 0..<64 {
            var mixed: UInt32
            let word: Int
            switch index / 16 {
            case 0:
                mixed = (second & third) | (~second & fourth)
                word = index
            case 1:
                mixed = (fourth & second) | (~fourth & third)
                word = (5 * index + 1) % 16
            case 2:
                mixed = second ^ third ^ fourth
                word = (3 * index + 5) % 16
            default:
                mixed = third ^ (second | ~fourth)
                word = (7 * index) % 16
            }
            mixed = mixed &+ first &+ constants[index] &+ words[word]
            first = fourth
            fourth = third
            third = second
            second = second &+ ((mixed << shifts[index]) | (mixed >> (32 - shifts[index])))
        }
        return [first, second, third, fourth]
    }
}
