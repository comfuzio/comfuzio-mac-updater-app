// Comfuzio's Mac Updater. Copyright (C) 2026 comfuzio
// SPDX-License-Identifier: GPL-3.0-only

import Foundation

/// A version split into dot/dash separated parts. Numbers are kept as digit strings so
/// very long build numbers never overflow.
public struct Version: Equatable {
    public let raw: String
    public let parts: [String]

    public init(_ raw: String) {
        self.raw = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var s = self.raw.lowercased()
        if s.hasPrefix("v"), s.dropFirst().first?.isNumber == true { s.removeFirst() }
        parts = s.split(whereSeparator: { ".-_ ()+,".contains($0) }).map { part in
            guard Version.isNumeric(part) else { return String(part) }
            let trimmed = part.drop(while: { $0 == "0" })
            return trimmed.isEmpty ? "0" : String(trimmed)
        }
    }

    static func isNumeric<S: StringProtocol>(_ s: S) -> Bool {
        !s.isEmpty && s.utf8.allSatisfy { $0 >= 48 && $0 <= 57 }
    }

    public var major: Int? { parts.first.flatMap { Int($0) } }

    /// nil when the two versions use schemes that cannot be ordered safely.
    public static func compare(_ a: Version, _ b: Version) -> ComparisonResult? {
        if a.parts == b.parts { return .orderedSame }
        for i in 0..<max(a.parts.count, b.parts.count) {
            let x = i < a.parts.count ? a.parts[i] : "0"
            let y = i < b.parts.count ? b.parts[i] : "0"
            if x == y { continue }
            guard isNumeric(x), isNumeric(y) else { return nil }
            if x.count != y.count { return x.count < y.count ? .orderedAscending : .orderedDescending }
            return x < y ? .orderedAscending : .orderedDescending
        }
        return .orderedSame
    }

    /// How alike two version schemes look: shared leading parts, then closeness in digit count.
    func similarity(to other: Version) -> (Int, Int) {
        var i = 0
        while i < parts.count, i < other.parts.count, parts[i] == other.parts[i] { i += 1 }
        let x = i < parts.count ? parts[i].count : 1
        let y = i < other.parts.count ? other.parts[i].count : 1
        return (i, -abs(x - y))
    }
}
