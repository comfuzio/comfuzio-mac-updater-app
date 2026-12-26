// Comfuzio's Mac Updater. Copyright (C) 2026 comfuzio
// SPDX-License-Identifier: GPL-3.0-only

import Foundation

/// Office apps are updated by Microsoft AutoUpdate, so its own production list decides what is
/// newest and the updater only opens it. Other catalogues can run ahead of or behind it.
enum MicrosoftAutoUpdate {
    static let appPath = "/Library/Application Support/Microsoft/MAU2.0/Microsoft AutoUpdate.app"
    static let ids = [
        "com.microsoft.Word": "MSWD2019", "com.microsoft.Excel": "XCEL2019", "com.microsoft.Powerpoint": "PPT32019",
        "com.microsoft.Outlook": "OPIM2019", "com.microsoft.onenote.mac": "ONMC2019",
    ]
    /// Defender is updated by AutoUpdate too, but its list there is out of date, so only the button changes.
    static func handles(_ app: InstalledApp) -> Bool { !app.isAppStore && (ids[app.bundleID] != nil || app.bundleID == "com.microsoft.wdav") }
    static var isInstalled: Bool { FileManager.default.fileExists(atPath: appPath) }

    struct Entry: Equatable { var full: String, shown: String }

    /// The newest stable version offered to this macOS.
    static func newest(in data: Data, appName: String, os: Version = System.osVersion) -> Entry? {
        guard let list = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [[String: Any]] else { return nil }
        var best: Entry?
        for i in list {
            guard let v = i["Update Version"] as? String, System.satisfies(minimum: i["Minimum OS"] as? String, os) else { continue }
            let title = i["Title"] as? String ?? ""
            guard StabilityPolicy.rejection(version: v, title: title, appName: appName) == nil else { continue }
            if let b = best, Version.compare(Version(b.full), Version(v)) != .orderedAscending { continue }
            // "Microsoft Word Update 16.118.1 (26121929)" carries the version people see in About.
            let shown = title.range(of: #"[0-9]+(\.[0-9]+)+(?= \()"#, options: .regularExpression).map { String(title[$0]) }
            best = Entry(full: v, shown: shown ?? v)
        }
        return best
    }

    static func result(_ app: InstalledApp, _ e: Entry) -> ScanResult {
        let rel = Release(version: e.shown, build: e.full, source: "Microsoft AutoUpdate", method: .openApp,
                          homepage: "https://learn.microsoft.com/en-us/officeupdates/release-notes-office-for-mac", notesURL: nil, notes: nil, date: nil)
        return ScanResult(app: app, status: Judge.status(Version.compare(Version(app.build), Version(e.full))), release: rel)
    }

    static func check(_ app: InstalledApp) async throws -> ScanResult? {
        guard isInstalled, let id = ids[app.bundleID] else { return nil }
        let (d, _) = try await Net.get("https://officecdnmac.microsoft.com/pr/C1297A47-86C4-4C1F-97FA-950631F94777/MacAutoupdate/0409\(id).xml")
        return newest(in: d, appName: app.name).map { result(app, $0) }
    }

    static func apply(_ r: ScanResult, installed: Bool = isInstalled) -> ScanResult {
        guard installed, handles(r.app), r.release != nil else { return r }
        var r = r
        r.release?.method = .openURL(URL(fileURLWithPath: appPath).absoluteString)
        r.note = r.note ?? "Updated by Microsoft AutoUpdate."
        return r
    }
}

extension ScanResult {
    /// Sources often write the same version differently ("16.118.1" and "16.118.26121929").
    /// When nothing is newer, show the app's own number so it never looks like an update.
    func sameVersionShownOnce() -> ScanResult {
        guard status == .upToDate, release != nil, !app.displayVersion.isEmpty else { return self }
        var r = self
        r.release?.version = app.displayVersion
        r.release?.build = app.build.isEmpty ? nil : app.build
        return r
    }
}
