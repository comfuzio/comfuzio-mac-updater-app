// Comfuzio's Mac Updater. Copyright (C) 2026 comfuzio
// SPDX-License-Identifier: GPL-3.0-only

import AppKit
import Foundation

// MARK: Mac App Store

enum AppStore {
    struct Entry { let version: String, minOS: String?, page: String, notes: String?, date: String?, macNative: Bool }

    static func lookup(_ ids: [String]) async -> [String: Entry] {
        var out: [String: Entry] = [:]
        let region = Locale.current.region?.identifier.lowercased() ?? "us"
        for country in region == "us" ? ["us"] : [region, "us"] {
            let missing = ids.filter { out[$0] == nil }
            for start in stride(from: 0, to: missing.count, by: 40) {
                let chunk = missing[start..<min(start + 40, missing.count)].joined(separator: ",")
                guard let (d, _) = try? await Net.get("https://itunes.apple.com/lookup?bundleId=\(chunk)&country=\(country)&entity=macSoftware&limit=200"),
                      let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                      let results = j["results"] as? [[String: Any]] else { continue }
                for r in results {
                    guard let id = r["bundleId"] as? String, let v = r["version"] as? String, let page = r["trackViewUrl"] as? String else { continue }
                    let native = r["kind"] as? String == "mac-software"
                    if let old = out[id], old.macNative, !native { continue }
                    out[id] = Entry(version: v, minOS: r["minimumOsVersion"] as? String, page: page,
                                    notes: r["releaseNotes"] as? String, date: r["currentVersionReleaseDate"] as? String, macNative: native)
                }
            }
        }
        return out
    }

    static func check(_ app: InstalledApp, _ entries: [String: Entry]) -> ScanResult {
        guard let e = entries[app.bundleID] else {
            return ScanResult(app: app, status: .unknown, note: "Not found in the App Store for your country. It may have been withdrawn.")
        }
        var rel = Release(version: e.version, build: nil, source: "Mac App Store", method: .openURL(e.page.replacingOccurrences(of: "https://", with: "macappstore://")),
                          homepage: e.page, notesURL: nil, notes: e.notes, date: e.date)
        var status = Judge.status(Version.compare(Version(app.shortVersion), Version(e.version)))
        var note: String?
        if status == .update, !e.macNative {
            status = .unsure
            note = "Apple lists one shared version for iPhone and Mac, so this may be the iPhone version."
        } else if status == .update, !System.satisfies(minimum: e.minOS) {
            rel.version = app.shortVersion; status = .upToDate
            note = "Version \(e.version) needs macOS \(e.minOS ?? "")."
        }
        return ScanResult(app: app, status: status, release: rel, note: note)
    }
}

// MARK: Electron apps

enum Electron {
    static func fields(_ yml: String) -> [String: String] {
        var out: [String: String] = [:]
        for line in yml.split(whereSeparator: \.isNewline) where line.first?.isLetter == true {
            guard let c = line.firstIndex(of: ":") else { continue }
            out[String(line[..<c])] = clean(line[line.index(after: c)...])
        }
        return out
    }
    private static func clean<S: StringProtocol>(_ s: S) -> String {
        s.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "'\""))
    }

    static func files(_ yml: String) -> [(url: String, sha512: String)] {
        var out: [(url: String, sha512: String)] = []
        for line in yml.split(whereSeparator: \.isNewline) {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("- url:") { out.append((clean(t.dropFirst(6)), "")) }
            else if line.first == " ", t.hasPrefix("sha512:"), !out.isEmpty, out[out.count - 1].sha512.isEmpty {
                out[out.count - 1].sha512 = clean(t.dropFirst(7))
            }
        }
        return out
    }

    static func pick(_ files: [(url: String, sha512: String)]) -> (url: String, sha512: String)? {
        let usable = files.filter { $0.url.hasSuffix(".zip") || $0.url.hasSuffix(".dmg") }
        func score(_ u: String) -> Int {
            let arm = u.contains("arm64"), x64 = u.contains("x64") || u.contains("x86_64")
            if System.isARM { return arm ? 3 : u.contains("universal") ? 2 : x64 ? 0 : 1 }
            return x64 ? 3 : u.contains("universal") ? 2 : arm ? -1 : 1
        }
        return usable.filter { score($0.url) >= 0 }.max { score($0.url) < score($1.url) }
    }

    static func check(_ app: InstalledApp) async throws -> ScanResult? {
        guard let cfg = try? String(contentsOf: app.url.appendingPathComponent("Contents/Resources/app-update.yml"), encoding: .utf8) else { return nil }
        let f = fields(cfg), base: String, page: String?
        switch f["provider"] {
        case "github":
            guard let o = f["owner"], let r = f["repo"], f["private"] != "true" else { return nil }
            // GitHub's "latest" address never points at a release marked as a pre-release.
            page = "https://github.com/\(o)/\(r)/releases/latest"
            base = "https://github.com/\(o)/\(r)/releases/latest/download/"
        case "generic":
            guard let u = f["url"] else { return nil }
            page = nil; base = u.hasSuffix("/") ? u : u + "/"
        default: return nil
        }
        let (d, _) = try await Net.get(base + "latest-mac.yml")
        let yml = String(decoding: d, as: UTF8.self), y = fields(yml)
        guard let v = y["version"], !v.isEmpty else { return nil }
        let file = pick(files(yml))
        if let why = StabilityPolicy.rejection(version: v, urls: [file?.url, base], appName: app.name) {
            return ScanResult(app: app, status: .unknown, note: "The developer only offers a pre-release here.", skipped: ["\(v): \(why)"])
        }
        // electron-builder states the minimum as a Darwin kernel version.
        guard System.satisfies(minimum: y["minimumSystemVersion"], System.darwin) else { return nil }
        let method: UpdateMethod
        if let file, let enc = file.url.hasPrefix("http") ? file.url : file.url.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) {
            method = .download(url: enc.hasPrefix("http") ? enc : base + enc, checksum: file.sha512.isEmpty ? nil : .sha512(file.sha512), edSignature: nil)
        } else { method = page.map { .openURL($0) } ?? .openApp }
        let rel = Release(version: v, build: nil, source: "Developer's update feed", method: method, homepage: page, notesURL: page, notes: nil, date: y["releaseDate"])
        return ScanResult(app: app, status: Judge.compare(app: app, catalogue: v), release: rel)
    }
}

// MARK: GitHub releases for apps listed in recipes.json

/// A free app that lives on as another app, from a given major version.
struct Successor: Codable {
    static func isInstalled(_ id: String) -> Bool { NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) != nil }
    var id: String, name: String, from: Int, warning: String

    static func apply(_ r: ScanResult, installed: (String) -> Bool = isInstalled) -> ScanResult {
        guard r.status == .update, let s = Recipes.successors[r.app.bundleID], r.warning != nil else { return r }
        var r = r
        // The successor may sit next to the old app, which would then look outdated for ever.
        if installed(s.id) {
            r.status = .upToDate
            r.note = "\(s.name), which replaces this app, is already installed. You can delete this one if you no longer use it."
        } else { r.note = s.warning }
        return r
    }
}

extension ScanResult {
    /// Something the user must know before accepting this update.
    public var warning: String? {
        guard status == .update, let s = Recipes.successors[app.bundleID], let old = Version(app.displayVersion).major,
              let new = Version(release?.version ?? "").major, old < s.from, new >= s.from else { return nil }
        return s.warning
    }
}

enum Recipes {
    private struct File: Codable {
        var github: [String: String] = [:], cask: [String: String] = [:], web: [String: WebRecipe] = [:]
        var embedded: [String: String] = [:], launcher: [String: String] = [:], receipt: [String: String] = [:], note: [String: String] = [:], paid: [String: String] = [:]
        var successor: [String: Successor] = [:], asset: [String: String] = [:]
    }
    private static let all: File = {
        guard let u = Bundle.updaterResources?.url(forResource: "recipes", withExtension: "json"), let d = try? Data(contentsOf: u),
              let j = try? JSONDecoder().decode(File.self, from: d) else { return File() }
        return j
    }()
    static let repos = all.github
    /// The file for Apple chips in each GitHub release.
    static let assets = all.asset
    /// Apps whose catalogue entry can't be recognised by name.
    static let casks = all.cask
    static let receipts = all.receipt, launchers = all.launcher
    /// Text that directly follows the version inside the program of apps that leave it out of Info.plist.
    static let embedded = all.embedded
    static let web = all.web, notes = all.note
    /// Keys are lowercase bundle identifiers.
    static let paid = all.paid
    /// Apps that continue under a new name, with what changes for the user.
    static let successors = all.successor
}

enum GitHub {

    static func check(_ app: InstalledApp) async throws -> ScanResult? {
        guard let repo = Recipes.repos[app.bundleID] else { return nil }
        // The redirect target of /releases/latest carries the tag, so no API quota is spent.
        var req = URLRequest(url: URL(string: "https://github.com/\(repo)/releases/latest")!)
        req.httpMethod = "HEAD"
        let (_, r) = try await Net.session.data(for: req)
        guard let u = r.url, u.path.contains("/releases/tag/") else { return nil }
        let tag = u.lastPathComponent
        if let why = StabilityPolicy.rejection(version: tag, appName: app.name) {
            return ScanResult(app: app, status: .unknown, note: "The developer only offers a pre-release here.", skipped: ["\(tag): \(why)"])
        }
        let v = tag.first == "v" ? String(tag.dropFirst()) : tag
        let status = Judge.compare(app: app, catalogue: v)
        var method = UpdateMethod.openURL(u.absoluteString)
        if status == .update, let file = assetURL(app.bundleID, repo: repo, tag: tag, version: v) {
            // If the developer renames the file one day, the release page still works.
            var head = URLRequest(url: file); head.httpMethod = "HEAD"
            if let (_, a) = try? await Net.session.data(for: head), (a as? HTTPURLResponse)?.statusCode == 200 {
                method = .download(url: file.absoluteString, checksum: nil, edSignature: nil)
            }
        }
        let rel = Release(version: v, build: nil, source: "GitHub (\(repo))", method: method,
                          homepage: "https://github.com/\(repo)", notesURL: u.absoluteString, notes: nil, date: nil)
        return ScanResult(app: app, status: status, release: rel)
    }

    static func assetURL(_ id: String, repo: String, tag: String, version: String) -> URL? {
        Recipes.assets[id].flatMap { URL(string: "https://github.com/\(repo)/releases/download/\(tag)/" + $0.replacingOccurrences(of: "{version}", with: version)) }
    }
}

extension Bundle {
    /// Looks inside the app first, then beside the binary (command line and tests).
    static let updaterResources: Bundle? = {
        let name = "ComfuzioMacUpdater_UpdaterCore.bundle"
        let spots = [Bundle.main.resourceURL, Bundle.main.bundleURL, Bundle.main.executableURL?.deletingLastPathComponent(),
                     Bundle(for: SparkleFeed.self).bundleURL.deletingLastPathComponent()]
        return spots.compactMap { $0 }.lazy.compactMap { Bundle(url: $0.appendingPathComponent(name)) }.first
    }()
}

// MARK: Package receipts

/// Some packages update everything except the version written in their app (ZeroTier).
/// For those, macOS's own record of the installed package is the reliable answer.
enum Receipt {
    static func inUse(_ app: InstalledApp, folder: URL = URL(fileURLWithPath: "/var/db/receipts")) -> InstalledApp {
        guard let id = Recipes.receipts[app.bundleID], let d = try? Data(contentsOf: folder.appendingPathComponent(id + ".plist")),
              let p = (try? PropertyListSerialization.propertyList(from: d, format: nil)) as? [String: Any], let v = p["PackageVersion"] as? String,
              Version.compare(Version(app.shortVersion), Version(v)) == .orderedAscending else { return app }
        return InstalledApp(path: app.path, name: app.name, bundleID: app.bundleID, shortVersion: v, build: app.build)
    }

    /// Any developer can forget to raise the version inside the app (Virtual Desktop Streamer 1.34.26
    /// says 1.34.25). macOS's record counts only if it is for this very app in this very place
    /// and names exactly the newest version, so a different numbering can't hide an update.
    static func installed(_ app: InstalledApp, newest: String?, folder: URL = URL(fileURLWithPath: "/var/db/receipts")) -> InstalledApp {
        guard let newest, !app.isAppStore, !app.bundleID.isEmpty, !app.bundleID.contains("/"), app.shortVersion != newest,
              let d = try? Data(contentsOf: folder.appendingPathComponent(app.bundleID + ".plist")),
              let p = (try? PropertyListSerialization.propertyList(from: d, format: nil)) as? [String: Any],
              p["PackageVersion"] as? String == newest, let place = p["InstallPrefixPath"] as? String,
              [app.path, app.url.deletingLastPathComponent().path].contains("/" + place.trimmingCharacters(in: CharacterSet(charactersIn: "/"))),
              Version.compare(Version(app.shortVersion), Version(newest)) == .orderedAscending else { return app }
        return InstalledApp(path: app.path, name: app.name, bundleID: app.bundleID, shortVersion: newest, build: app.build, feedURL: app.feedURL, sparkleKey: app.sparkleKey)
    }

    static func apply(_ r: ScanResult, folder: URL = URL(fileURLWithPath: "/var/db/receipts")) -> ScanResult {
        guard r.status == .update, let rel = r.release else { return r }
        let app = installed(r.app, newest: rel.version, folder: folder)
        guard app != r.app else { return r }
        return ScanResult(app: app, status: .upToDate, release: rel, note: "Version \(rel.version) is installed according to macOS, but the app itself still says \(r.app.shortVersion).", skipped: r.skipped)
    }
}

// MARK: Embedded versions

/// Linphone ships with an empty version in Info.plist, but its program contains it.
enum EmbeddedVersion {
    static func find(in data: Data, before marker: String) -> String? {
        guard let m = data.range(of: Data(("\0" + marker).utf8)) else { return nil }
        let head = data[max(data.startIndex, m.lowerBound - 40)..<m.lowerBound]
        guard let zero = head.lastIndex(of: 0) else { return nil }
        let v = String(decoding: head[(zero + 1)...], as: UTF8.self)
        guard v.range(of: #"^[0-9]+(\.[0-9]+)+[A-Za-z0-9.+-]*$"#, options: .regularExpression) != nil else { return nil }
        // "6.0.0-CallEdition" is the official 6.0.0. Beta markers are kept.
        return v.replacingOccurrences(of: "-[A-Za-z]*Edition$", with: "", options: .regularExpression)
    }
    static func read(_ app: URL, id: String, program: String?) -> String? {
        guard let marker = Recipes.embedded[id], let program,
              let d = try? Data(contentsOf: app.appendingPathComponent("Contents/MacOS/" + program), options: .mappedIfSafe) else { return nil }
        return find(in: d, before: marker)
    }
}

// MARK: Launchers

/// Some apps in /Applications are only launchers that download and start the real app from
/// another folder (Voicemod 1.6.24 starts Voicemod 3). The real app's version is what counts,
/// and the launcher must never be overwritten with the main app's download.
enum Launcher {
    static func inUse(_ app: InstalledApp, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> InstalledApp {
        if app.bundleID == Webex.bundleID { return Webex.inUse(app) }
        guard let path = Recipes.launchers[app.bundleID], let real = AppFinder.read(home.appendingPathComponent(path)),
              real.bundleID == app.bundleID else { return app }
        return InstalledApp(path: app.path, name: app.name, bundleID: app.bundleID, shortVersion: real.shortVersion, build: real.build)
    }
    static func updatesItself(_ app: InstalledApp) -> Bool { app.bundleID == Webex.bundleID || Recipes.launchers[app.bundleID] != nil }

    static func apply(_ r: ScanResult) -> ScanResult {
        guard updatesItself(r.app), r.release != nil else { return r }
        var r = r
        r.release?.method = .openApp
        r.note = r.note ?? "This app downloads its own updates when you open it."
        return r
    }
}

// MARK: Webex

/// Webex leaves the copy in /Applications alone and runs newer versions from its own folder,
/// so the version in /Applications is not the one in use.
enum Webex {
    static let bundleID = "Cisco-Systems.Spark"
    static let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Cisco Spark")

    static func inUse(_ app: InstalledApp, folder: URL = folder) -> InstalledApp {
        let fm = FileManager.default
        let upgrades = ((try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix("Webexteams_upgrades") }
            .flatMap { (try? fm.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil)) ?? [] }
            .compactMap { AppFinder.read($0.appendingPathComponent("Webex.app")) }
            .filter { $0.bundleID == app.bundleID }
        let newest = upgrades.reduce(app) { Version.compare(Version($0.shortVersion), Version($1.shortVersion)) == .orderedAscending ? $1 : $0 }
        return InstalledApp(path: app.path, name: app.name, bundleID: app.bundleID, shortVersion: newest.shortVersion, build: newest.build)
    }
}

// MARK: Steam

/// Steam's app version never changes; the real client build lives in Valve's manifests.
/// Valve serves stable and beta from different files, and only the stable one is read here.
enum Steam {
    static let bundleID = "com.valvesoftware.steam"
    static func version(in manifest: String) -> String? {
        guard let r = manifest.range(of: #""version"\s+"(\d+)""#, options: .regularExpression) else { return nil }
        return manifest[r].split(separator: "\"").last.map(String.init)
    }

    /// The app with the version of the client Steam downloaded, or nil before its first start.
    static func inUse(_ app: InstalledApp) -> InstalledApp? {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/package")
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        let builds = files.filter { $0.pathExtension == "manifest" }
            .compactMap { try? String(contentsOf: $0, encoding: .utf8) }.compactMap { version(in: $0) }.map(Version.init)
        return builds.max { Version.compare($0, $1) == .orderedAscending }
            .map { InstalledApp(path: app.path, name: app.name, bundleID: app.bundleID, shortVersion: $0.raw, build: $0.raw) }
    }

    static func check(_ app: InstalledApp) async throws -> ScanResult {
        let (d, _) = try await Net.get("https://client-update.steamstatic.com/steam_client_osx")
        guard let stable = version(in: String(decoding: d, as: UTF8.self)) else { throw UpdaterError("Valve's version list could not be read") }
        guard let shown = inUse(app) else {
            return ScanResult(app: app, status: .unknown, note: "Open Steam once so it can finish installing.")
        }
        let rel = Release(version: stable, build: nil, source: "Valve's stable channel", method: .openApp,
                          homepage: "https://store.steampowered.com/about/", notesURL: "https://store.steampowered.com/news/collection/steam", notes: nil, date: nil)
        return ScanResult(app: shown, status: Judge.status(Version.compare(Version(shown.shortVersion), Version(stable))), release: rel,
                          note: "Steam updates itself when it opens. Beta client builds are never counted.")
    }
}
