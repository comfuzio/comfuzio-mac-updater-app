// Comfuzio's Mac Updater. Copyright (C) 2026 comfuzio
// SPDX-License-Identifier: GPL-3.0-only

import Foundation

/// Homebrew's public cask catalogue, used for apps without a readable feed of their own.
/// It is reviewed by people and keeps betas under separate "name@beta" entries, which are dropped.
public struct Catalogue: Codable {
    struct Cask: Codable {
        var token: String, names: [String], version: String, url: String, sha256: String, homepage: String
        var apps: [String], isPkg: Bool, minOS: String?, ids: [String], owned: [String], special: Bool, retired: Bool
    }
    var etag: String?
    var casks: [Cask]
    var savedFor: String?

    static var cacheFile: URL {
        let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("ComfuzioMacUpdater")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d.appendingPathComponent("catalogue.json")
    }

    public static func load() async throws -> Catalogue {
        let tag = "3-" + (System.brewTag ?? "")
        let cached = (try? Data(contentsOf: cacheFile)).flatMap { try? JSONDecoder().decode(Catalogue.self, from: $0) }.flatMap { $0.savedFor == tag ? $0 : nil }
        var req = URLRequest(url: URL(string: "https://formulae.brew.sh/api/cask.json")!)
        req.timeoutInterval = 90
        if let e = cached?.etag { req.setValue(e, forHTTPHeaderField: "If-None-Match") }
        do {
            let (d, r) = try await Net.session.data(for: req)
            let h = r as? HTTPURLResponse
            if h?.statusCode == 304, let cached { return cached }
            guard h?.statusCode == 200 else { throw UpdaterError("Catalogue unavailable") }
            var c = try parse(d)
            c.etag = h?.value(forHTTPHeaderField: "Etag"); c.savedFor = tag
            try? JSONEncoder().encode(c).write(to: cacheFile, options: .atomic)
            return c
        } catch {
            if let cached { return cached }
            throw error
        }
    }

    static func parse(_ data: Data) throws -> Catalogue {
        try autoreleasepool {
            guard let list = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { throw UpdaterError("Catalogue format changed") }
            return Catalogue(etag: nil, casks: list.compactMap(read), savedFor: nil)
        }
    }

    private static func strings(_ v: Any?) -> [String] { (v as? [String]) ?? (v as? String).map { [$0] } ?? [] }

    private static func read(_ c: [String: Any]) -> Cask? {
        guard let token = c["token"] as? String, !token.contains("@") else { return nil }
        var c = c
        if let t = System.brewTag, let v = (c["variations"] as? [String: [String: Any]])?[t] { c.merge(v) { $1 } }
        guard let version = c["version"] as? String, version != "latest", let url = c["url"] as? String else { return nil }
        var apps: [String] = [], ids = Set<String>(), owned = Set<String>(), pkg = false
        for a in c["artifacts"] as? [[String: Any]] ?? [] {
            if let list = a["app"] as? [Any] {
                apps += list.compactMap { $0 as? String }.map { ($0 as NSString).lastPathComponent }
                if let t = a["target"] as? String { apps.append((t as NSString).lastPathComponent) }
            }
            if a["pkg"] != nil { pkg = true }
            for block in a["uninstall"] as? [[String: Any]] ?? [] {
                for key in ["quit", "pkgutil"] { owned.formUnion(strings(block[key]).map { $0.lowercased() }) }
            }
            for block in (a["uninstall"] as? [[String: Any]] ?? []) + (a["zap"] as? [[String: Any]] ?? []) {
                for (key, value) in block {
                    let isPath = key == "trash" || key == "delete" || key == "rmdir"
                    for s in strings(value) {
                        var id = isPath ? (s as NSString).lastPathComponent : s
                        for ext in [".plist", ".savedState", ".binarycookies"] where id.hasSuffix(ext) { id = String(id.dropLast(ext.count)) }
                        if id.split(separator: ".").count >= 3, !id.contains("/"), !id.contains(" "), !id.hasPrefix("com.apple.") { ids.insert(id.lowercased()) }
                    }
                }
            }
        }
        let min = ((c["depends_on"] as? [String: Any])?["macos"] as? [String: Any])?[">="]
        return Cask(token: token, names: strings(c["name"]), version: version, url: url, sha256: c["sha256"] as? String ?? "no_check",
                    homepage: c["homepage"] as? String ?? "", apps: apps, isPkg: pkg, minOS: strings(min).first, ids: Array(ids), owned: Array(owned),
                    special: !((c["url_specs"] as? [String: Any] ?? [:]).isEmpty),
                    retired: c["deprecated"] as? Bool == true || c["disabled"] as? Bool == true)
    }

    /// Finds the entry for an app. A matching name alone is not enough: "Copilot" is made by two companies.
    func match(_ app: InstalledApp) -> Cask? {
        let file = (app.path as NSString).lastPathComponent.lowercased(), id = app.bundleID.lowercased()
        let vendor = id.split(separator: ".").prefix(2).joined(separator: ".")
        if let token = Recipes.casks[app.bundleID] { return casks.first { $0.token == token } }
        var best: (Int, Cask)?
        for c in casks {
            let byFile = c.apps.contains { $0.lowercased() == file }
            let byName = c.names.contains { $0.lowercased() == app.name.lowercased() }
            // Being named only in the cleanup list proves nothing: a successor product often
            // tidies up after the app it replaced (RealVNC Connect lists the old VNC Viewer).
            guard byFile || byName || c.owned.contains(id) else { continue }
            let exact = c.ids.contains(id), related = c.ids.contains { $0.hasPrefix(vendor + ".") }
            var score = (byFile ? 3 : 0) + (byName ? 2 : 0) + (exact ? 3 : 0)
            if !exact, !c.ids.isEmpty { score += related ? 1 : -4 }
            if !byFile, !c.isPkg { score -= 3 }
            if score >= 3, score > (best?.0 ?? 0) { best = (score, c) }
        }
        return best?.1
    }

    func check(_ app: InstalledApp) -> ScanResult? {
        guard let c = match(app) else { return nil }
        if let why = StabilityPolicy.rejection(version: c.version, urls: [c.url], appName: app.name) {
            return ScanResult(app: app, status: .unknown, note: "Only a pre-release is listed.", skipped: ["\(c.version): \(why)"])
        }
        var status = Judge.compare(app: app, catalogue: c.version), note: String?
        if status == .update, !System.satisfies(minimum: c.minOS) {
            status = .upToDate; note = "Version \(c.version) needs macOS \(c.minOS ?? "")."
        }
        if status == .unsure { note = "The catalogue numbers this app differently, so the versions can't be compared." }
        if c.retired { note = "Homebrew has retired this entry; the app may be discontinued." }
        // A setup program with another name can't be swapped in for the app itself.
        let replaceable = c.isPkg || c.apps.contains { $0.lowercased() == (app.path as NSString).lastPathComponent.lowercased() }
        let method: UpdateMethod = c.special || !replaceable ? .openURL(c.homepage)
            : .download(url: c.url, checksum: c.sha256 == "no_check" ? nil : .sha256(c.sha256), edSignature: nil)
        var rel = Release(version: String(c.version.split(separator: ",").first ?? ""), build: nil, source: "Homebrew catalogue (\(c.token))",
                          method: method, homepage: c.homepage, notesURL: nil, notes: nil, date: nil)
        rel.package = c.isPkg ? true : nil
        return ScanResult(app: app, status: status, release: rel, note: note)
    }
}
