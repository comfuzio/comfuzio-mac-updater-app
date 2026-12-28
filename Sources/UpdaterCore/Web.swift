// Comfuzio's Mac Updater. Copyright (C) 2026 comfuzio
// SPDX-License-Identifier: GPL-3.0-only

import Foundation

/// Reads the newest stable version from a vendor's own page, as described in recipes.json.
struct WebRecipe: Codable {
    var name: String, url: String, pattern: String, page: String, download: String?, text: Bool?
    /// The app installs its own updates, so it is only opened.
    var opensApp: Bool?

    func matches(_ pattern: String, in s: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: pattern, options: .anchorsMatchLines) else { return [] }
        return re.matches(in: s, range: NSRange(s.startIndex..., in: s)).compactMap { Range($0.range(at: 1), in: s).map { String(s[$0]) } }
    }

    static func plainText(_ html: String) -> String {
        html.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "&nbsp;", with: " ").replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
    }

    /// Newest stable version on the page and the pre-releases passed over.
    func newest(in body: String, appName: String, edition: String? = nil) -> (String?, [String]) {
        var best: String?, skipped: [String] = []
        for v in matches(pattern, in: text == true ? Self.plainText(body) : body) {
            if let why = StabilityPolicy.rejection(version: v, appName: appName) { skipped.append("\(v): \(why)"); continue }
            if let edition, !Edition.sameEdition(edition, v) { continue }
            if best.map({ Version.compare(Version($0), Version(v)) == .orderedAscending }) ?? true { best = v }
        }
        return (best, skipped)
    }

    static func check(_ app: InstalledApp, locked: Bool) async throws -> ScanResult? {
        guard let r = Recipes.web[app.bundleID] else { return nil }
        let (d, _) = try await Net.get(r.url.replacingOccurrences(of: "{arch}", with: System.isARM ? "arm64" : "x64"))
        let body = String(decoding: d, as: UTF8.self)
        let (best, skipped) = r.newest(in: body, appName: app.name, edition: locked ? app.displayVersion : nil)
        guard let v = best else { return nil }
        let link = r.download.flatMap { r.matches($0, in: body).first }
        let rel = Release(version: v, build: nil, source: r.name,
                          method: r.opensApp == true ? .openApp : link.map { .download(url: $0, checksum: nil, edSignature: nil) } ?? .openURL(r.page),
                          homepage: r.page, notesURL: nil, notes: nil, date: nil)
        let unnumbered = app.displayVersion.isEmpty
        return ScanResult(app: app, status: unnumbered ? .unsure : Judge.compare(app: app, catalogue: v), release: rel,
                          note: unnumbered ? "This app doesn't record its own version, so it can't be compared. The newest stable version is \(v)." : nil, skipped: skipped)
    }
}

/// Parsec's app shell stays the same while the part that matters updates itself.
enum Parsec {
    static let bundleID = "tv.parsec.www"
    static func build(in data: Data) -> String? {
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let s = j["so_name"] as? String,
              s.hasPrefix("parsecd-"), s.hasSuffix(".dylib") else { return nil }
        return String(s.dropFirst(8).dropLast(6))
    }
    /// The app with the version of the part that matters, or nil before its first start.
    static func inUse(_ app: InstalledApp) -> InstalledApp? {
        (try? Data(contentsOf: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".parsec/appdata.json"))).flatMap(build)
            .map { InstalledApp(path: app.path, name: app.name, bundleID: app.bundleID, shortVersion: $0, build: app.build) }
    }
    static func check(_ app: InstalledApp) async throws -> ScanResult {
        let (d, _) = try await Net.get("https://builds.parsec.app/channel/release/appdata/macos/latest")
        guard let stable = build(in: d) else { throw UpdaterError("Parsec's version list could not be read") }
        let rel = Release(version: stable, build: nil, source: "Parsec's release channel", method: .openApp, homepage: "https://parsec.app/changelog", notesURL: nil, notes: nil, date: nil)
        guard let shown = inUse(app) else { return ScanResult(app: app, status: .unsure, release: rel, note: "Open Parsec once so it can finish installing.") }
        return ScanResult(app: shown, status: shown.shortVersion == stable ? .upToDate : .update, release: rel, note: "Parsec updates itself when it opens.")
    }
}
