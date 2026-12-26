// Comfuzio's Mac Updater. Copyright (C) 2026 comfuzio
// SPDX-License-Identifier: GPL-3.0-only

import Foundation

public enum Judge {
    static func status(_ order: ComparisonResult?) -> Status {
        switch order {
        case .orderedAscending: return .update
        case .orderedSame: return .upToDate
        case .orderedDescending: return .ahead
        case nil: return .unsure
        }
    }

    /// Compares an installed app with a catalogue version whose format may differ from the
    /// app's own ("4.103.0,249122", "16.118.26121929", "27.1.0-58756").
    public static func compare(app: InstalledApp, catalogue: String) -> Status {
        let main = Version(String(catalogue.split(separator: ",").first ?? ""))
        let short = Version(app.shortVersion), build = Version(app.build)
        let fields = [short, build].filter { !$0.parts.isEmpty }
        guard !fields.isEmpty, !main.parts.isEmpty else { return .unknown }

        if fields.contains(where: { Version.compare($0, main) == .orderedSame }) { return .upToDate }
        if !build.parts.isEmpty, short.parts + build.parts == main.parts { return .upToDate }

        let best = fields.max { a, b in a.similarity(to: main) < b.similarity(to: main) }!
        // "1.115.0" vs "1.115.0.426": the catalogue only adds a build number.
        if main.parts.count == best.parts.count + 1, Array(main.parts.dropLast()) == best.parts,
           let extra = main.parts.last, Version.isNumeric(extra), extra.count >= 3 { return .upToDate }

        // Wildly different major numbers mean two unrelated numbering schemes.
        if let a = best.major, let b = main.major, abs(a - b) > 10, max(a, b) > 5 * max(min(a, b), 1) { return .unsure }
        return status(Version.compare(best, main))
    }
}
