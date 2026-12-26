// Comfuzio's Mac Updater. Copyright (C) 2026 comfuzio
// SPDX-License-Identifier: GPL-3.0-only

import Foundation

/// The optional list of versions shared by users. Official sources always win; this only fills gaps.
public struct SharedVersions: Sendable {
    static let liveServer = "https://updater.virtualmachine.gr"
    public static var server: String? {
        let s = UserDefaults.standard.string(forKey: "sharedServer") ?? liveServer
        return s.isEmpty ? nil : s
    }
    public static let source = "Shared by users"

    public struct Entry: Codable, Sendable { public var version: String, reports: Int }
    public struct Standing: Codable, Sendable { public var strikes: Int, limit: Int, banned: Bool }
    public enum Problem: String, CaseIterable, Sendable {
        case early, beta, missing
        public var title: String {
            switch self { case .early: return "Early Access"; case .beta: return "Beta"; case .missing: return "Can't Be Found" }
        }
    }
    public struct Item: Codable, Hashable, Sendable { public var app: String, version: String, name: String }

    var apps: [String: [Entry]]
    public init(apps: [String: [Entry]] = [:]) { self.apps = apps }

    // MARK: Deciding

    /// Uses shared versions only when no official source could answer.
    func fill(_ r: ScanResult, locked: Bool) -> ScanResult {
        guard r.status == .unknown || r.status == .unsure, !r.app.isAppStore, !r.app.displayVersion.isEmpty, let list = apps[r.app.bundleID] else { return r }
        var best: Entry?
        for e in list where StabilityPolicy.rejection(version: e.version, appName: r.app.name) == nil {
            if locked, !Edition.sameEdition(r.app.displayVersion, e.version) { continue }
            if let b = best, Version.compare(Version(b.version), Version(e.version)) != .orderedAscending { continue }
            best = e
        }
        guard let best else { return r }
        let status = Judge.compare(app: r.app, catalogue: best.version)
        guard status == .update || status == .upToDate else { return r }
        var out = r
        out.status = status
        out.release = Release(version: best.version, build: nil, source: "\(Self.source) (\(best.reports) people)", method: .openApp)
        out.release?.shared = true
        out.note = "This comes from other users, not from the developer, so it may be wrong."
        return out
    }

    /// What would be sent: only apps no official source covers, and nothing that looks like a beta.
    public static func shareable(_ results: [ScanResult]) -> [Item] {
        results.filter { r in
            let gap = r.status == .unknown || r.status == .unsure || (r.status == .held && r.release == nil) || r.release?.shared == true
            // An official source that is briefly unreachable must not turn its app into a gap.
            let official = [Steam.bundleID, Parsec.bundleID, Webex.bundleID].contains(r.app.bundleID) || Recipes.launchers[r.app.bundleID] != nil
                || Recipes.web[r.app.bundleID] != nil || Recipes.repos[r.app.bundleID] != nil || MicrosoftAutoUpdate.handles(r.app) || r.app.feedURL != nil
            return gap && !official && !r.app.isAppStore && !r.app.displayVersion.isEmpty
                && StabilityPolicy.rejection(version: r.app.displayVersion, title: r.app.name) == nil
        }.map { Item(app: $0.app.bundleID, version: $0.app.displayVersion, name: $0.app.name) }
    }

    // MARK: Talking to the server

    struct ServerError: Decodable { var error: String }
    public static let bannedMessage = "You can no longer send data: beta or early access versions were sent as final 3 times."

    static func call<T: Decodable>(_ method: String, _ path: String, key: String? = nil, body: [String: Any]? = nil, as: T.Type) async throws -> T {
        guard let server, let url = URL(string: server + path),
              url.scheme == "https" || (url.scheme == "http" && ["127.0.0.1", "localhost"].contains(url.host ?? "")) else { throw UpdaterError("The server isn't available.") }
        var q = URLRequest(url: url)
        q.httpMethod = method
        q.cachePolicy = .reloadIgnoringLocalCacheData // a version reported as wrong must disappear at once
        if let key { q.setValue("Bearer " + key, forHTTPHeaderField: "Authorization") }
        if let body { q.httpBody = try JSONSerialization.data(withJSONObject: body); q.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        let (d, r) = try await Net.session.data(for: q)
        guard (r as? HTTPURLResponse)?.statusCode == 200 else {
            let e = (try? JSONDecoder().decode(ServerError.self, from: d))?.error
            throw UpdaterError(e == "banned" ? bannedMessage : "Shared list: \(e ?? "the server didn't answer properly")")
        }
        return try JSONDecoder().decode(T.self, from: d)
    }

    private struct List: Decodable { var apps: [String: [Entry]] }
    private struct Key: Decodable { var key: String }
    private struct Done: Decodable {}
    private struct Health: Decodable { var ok: Bool }

    /// Everyone downloads the same full list, so this tells the server nothing about the Mac.
    public static func download() async throws -> SharedVersions { SharedVersions(apps: try await call("GET", "/v1/versions", as: List.self).apps) }
    /// A random key that stands for this Mac; it holds no personal details.
    public static func register() async throws -> String { try await call("POST", "/v1/register", as: Key.self).key }
    public static func send(_ items: [Item], key: String) async throws -> Standing {
        try await call("POST", "/v1/reports", key: key, body: ["apps": items.prefix(200).map { ["app": $0.app, "version": $0.version, "name": $0.name] }], as: Standing.self)
    }
    public static func flag(app: String, version: String, _ p: Problem, key: String) async throws {
        _ = try await call("POST", "/v1/flags", key: key, body: ["app": app, "version": version, "kind": p.rawValue], as: Done.self)
    }
    /// Nothing about the Mac is sent; it only asks whether the server is there.
    public static func isOnline() async -> Bool { (try? await call("GET", "/health", as: Health.self))?.ok == true }
    public static func standing(key: String) async throws -> Standing { try await call("GET", "/v1/me", key: key, as: Standing.self) }
    public static func deleteMine(key: String) async throws { _ = try await call("DELETE", "/v1/me", key: key, as: Done.self) }
}
