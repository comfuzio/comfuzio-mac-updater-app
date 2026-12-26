// Comfuzio's Mac Updater. Copyright (C) 2026 comfuzio
// SPDX-License-Identifier: GPL-3.0-only

import Foundation

/// Paid apps are often sold per major version: Camtasia 2027 is a new purchase, not an update to
/// Camtasia 2024. Apps under this rule are only ever offered updates within the installed edition.
public enum Edition {
    /// The user's own choice wins over the built-in list. Keys are bundle identifiers.
    public static func isLocked(_ app: InstalledApp, choices: [String: Bool]) -> Bool {
        choices[app.bundleID] ?? (Recipes.paid[app.bundleID.lowercased()] != nil)
    }

    /// What people call the edition: "2025" for AutoCAD 2025, even though it reports version 25.0.
    public static func label(_ app: InstalledApp) -> String {
        if let y = app.name.range(of: #"\b20[0-9]{2}\b"#, options: .regularExpression) { return String(app.name[y]) }
        return app.displayVersion.split(separator: ".").first.map(String.init) ?? ""
    }

    static func sameEdition(_ installed: String, _ offered: String) -> Bool {
        guard let a = Version(installed).major, let b = Version(offered).major else { return false }
        return a == b
    }

    /// Turns an offer of another edition into a quiet "held" result.
    static func apply(_ r: ScanResult) -> ScanResult {
        var r = r
        r.locked = true
        let mine = label(r.app)
        if r.status == .unknown, r.release == nil, !mine.isEmpty {
            r.status = .held
            r.note = "You're staying on version \(mine). Newer editions are separate products, so they aren't offered. "
                + "No public list of fixes for version \(mine) was found, so check inside the app or your account for those."
            return r
        }
        guard r.status == .update || r.status == .unsure, let rel = r.release, Version(r.app.displayVersion).major != nil,
              !sameEdition(r.app.displayVersion, rel.version) else { return r }
        r.status = .held
        r.note = "You're staying on version \(mine). Version \(rel.version) is a separate edition, so it isn't offered as an update. "
            + "The source only lists the newest edition, so a late fix for version \(mine) can't be ruled out."
        return r
    }
}
