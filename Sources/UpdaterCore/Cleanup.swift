// Comfuzio's Mac Updater. Copyright (C) 2026 comfuzio
// SPDX-License-Identifier: GPL-3.0-only

import AppKit

/// Something that can be cleaned: the contents of one cache folder, or Homebrew's leftovers.
public struct CleanupItem: Identifiable, Sendable, Equatable {
    public enum Kind: Sendable, Equatable { case folder(URL), homebrew(String) }
    public let kind: Kind, name: String, note: String, bytes: Int64
    /// Open apps that use it. It can't be cleaned until they quit.
    public let openApps: [String]
    /// Ticked when the list appears.
    public let suggested: Bool
    public var id: String { switch kind { case .folder(let u): u.path; case .homebrew: "homebrew" } }
}

/// Finds caches in a short list of known places. Everything else on the disk is left alone.
public enum Cleanup {
    public struct App: Sendable {
        let id: String, name: String
        public init(id: String, name: String) { self.id = id; self.name = name }
    }

    /// Kept: macOS looks after its own, and JetBrains stores the local file history among its caches.
    static let kept: Set<String> = ["cloudkit", "geoservices", "sharedimagecache", "passkit", "gamekit", "familycircle", "animoji", "askpermissiond", "metadata", "jetbrains", "homebrew", "comfuziomacupdater", SelfUpdate.bundleID]
    static let tools = [
        (".npm/_cacache", "npm downloads", "Downloaded again when a project needs them"),
        (".cargo/registry/cache", "Rust (Cargo) downloads", "Downloaded again when a project needs them"),
        ("Library/Developer/Xcode/DerivedData", "Xcode build files", "The next build of each project takes longer"),
    ]
    static let smallest: Int64 = 1_000_000

    @MainActor public static func openApps() -> [App] {
        NSWorkspace.shared.runningApplications.compactMap { a in a.bundleIdentifier.map { App(id: $0, name: a.localizedName ?? $0) } }
    }

    public static func find(home: URL = FileManager.default.homeDirectoryForCurrentUser, installed: [App], open: [App]) -> [CleanupItem] {
        var items: [CleanupItem] = []
        let caches = home.appendingPathComponent("Library/Caches")
        for name in (try? FileManager.default.contentsOfDirectory(atPath: caches.path)) ?? [] {
            let u = caches.appendingPathComponent(name)
            guard !isKept(name), isRealFolder(u) else { continue }
            let size = bytes(in: u)
            guard size >= smallest else { continue }
            let owners = installed.filter { uses(name, $0) }
            let exact = owners.first { $0.id.lowercased() == name.lowercased() || $0.name.lowercased() == name.lowercased() }
            let note = exact != nil ? "App cache" : owners.isEmpty ? "No installed app was recognised for this folder" : "Used by " + names(owners)
            items.append(CleanupItem(kind: .folder(u), name: exact?.name ?? name, note: note, bytes: size, openApps: unique(open.filter { uses(name, $0) }), suggested: !owners.isEmpty))
        }
        for (path, name, note) in tools {
            let u = home.appendingPathComponent(path)
            guard isRealFolder(u) else { continue }
            let size = bytes(in: u)
            let users = path.contains("Xcode") ? unique(open.filter { $0.id == "com.apple.dt.Xcode" }) : []
            if size >= smallest { items.append(CleanupItem(kind: .folder(u), name: name, note: note, bytes: size, openApps: users, suggested: false)) }
        }
        return items.sorted { $0.bytes > $1.bytes }
    }

    /// Empties the folder but keeps the folder itself. Links are removed, never followed. Returns how much was freed.
    public static func empty(_ u: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser) throws -> Int64 {
        guard isAllowed(u, home: home), isRealFolder(u) else { throw UpdaterError("\(u.lastPathComponent) isn't a cache folder this app may clean.") }
        let before = bytes(in: u)
        for c in try FileManager.default.contentsOfDirectory(at: u, includingPropertiesForKeys: nil) { try? FileManager.default.removeItem(at: c) }
        return max(0, before - bytes(in: u))
    }

    public static func isInUse(_ u: URL, open: [App]) -> Bool {
        open.contains { u.lastPathComponent == "DerivedData" ? $0.id == "com.apple.dt.Xcode" : uses(u.lastPathComponent, $0) }
    }
    static func isAllowed(_ u: URL, home: URL) -> Bool {
        let p = u.standardizedFileURL.path, h = home.standardizedFileURL.path
        if tools.contains(where: { p == h + "/" + $0.0 }) { return true }
        return u.standardizedFileURL.deletingLastPathComponent().path == h + "/Library/Caches" && !isKept(u.lastPathComponent)
    }
    static func isKept(_ name: String) -> Bool {
        let n = name.lowercased()
        return n.hasPrefix(".") || n.hasPrefix("com.apple.") || n == "apple" || kept.contains(n)
    }
    /// Deliberately broad ("Google" belongs to every Google app), so nothing in use gets cleaned.
    static func uses(_ folder: String, _ a: App) -> Bool {
        let f = folder.lowercased(), id = a.id.lowercased(), parts = id.split(separator: "."), fp = f.split(separator: ".")
        if f == id || f == a.name.lowercased() || f.hasPrefix(id + ".") || parts.dropFirst().contains(where: { $0 == f }) { return true }
        return fp.count >= 3 && parts.count >= 3 && fp[0] == parts[0] && fp[1] == parts[1]
    }
    private static func unique(_ a: [App]) -> [String] {
        let all = Set(a.map(\.name))
        return all.filter { n in !all.contains { n.hasPrefix($0 + " Helper") } }.sorted()
    }
    private static func names(_ a: [App]) -> String {
        let n = unique(a); return n.prefix(3).joined(separator: ", ") + (n.count > 3 ? " and \(n.count - 3) more" : "")
    }

    static func isRealFolder(_ u: URL) -> Bool {
        let v = try? u.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        return v?.isDirectory == true && v?.isSymbolicLink != true
    }
    static func bytes(in u: URL) -> Int64 {
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .isRegularFileKey]
        guard let e = FileManager.default.enumerator(at: u, includingPropertiesForKeys: Array(keys)) else { return 0 }
        var sum: Int64 = 0
        for case let f as URL in e { if let v = try? f.resourceValues(forKeys: keys), v.isRegularFile == true { sum += Int64(v.totalFileAllocatedSize ?? 0) } }
        return sum
    }

    // MARK: Homebrew

    /// Old versions and downloads only: without NO_AUTOREMOVE, Homebrew could also uninstall packages.
    private static func brew(_ tool: String, _ args: [String]) async throws -> String {
        try await Installer.run("/usr/bin/env", ["HOMEBREW_NO_AUTOREMOVE=1", "HOMEBREW_NO_AUTO_UPDATE=1", "HOMEBREW_NO_ENV_HINTS=1", "HOMEBREW_NO_COLOR=1", tool, "cleanup", "--prune=all", "-s"] + args)
    }
    public static func findHomebrew() async -> CleanupItem? {
        guard let tool = ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"].first(where: FileManager.default.isExecutableFile(atPath:)),
              let text = try? await brew(tool, ["--dry-run"]) else { return nil }
        let size = freed(text) ?? 0, clean = size < smallest
        return CleanupItem(kind: .homebrew(tool), name: "Homebrew", note: clean ? "Already clean (brew cleanup)" : "Old versions and downloads (brew cleanup)", bytes: size, openApps: [], suggested: !clean)
    }
    public static func cleanHomebrew(_ tool: String) async throws -> Int64 { freed(try await brew(tool, [])) ?? 0 }

    /// Reads "would free approximately 42.5MB" or "has freed approximately 1.2GB".
    static func freed(_ text: String) -> Int64? {
        guard let m = text.firstMatch(of: #/freed? approximately ([0-9.,]+)\s*([KMGT]?)B/#), let n = Double(m.1.replacingOccurrences(of: ",", with: "")) else { return nil }
        let unit: [Substring: Double] = ["": 1, "K": 1024, "M": 1_048_576, "G": 1_073_741_824, "T": 1_099_511_627_776]
        return Int64(n * (unit[m.2] ?? 1))
    }
}
