// Comfuzio's Mac Updater. Copyright (C) 2026 comfuzio
// SPDX-License-Identifier: GPL-3.0-only

import Foundation

/// A Homebrew package with a newer version.
public struct BrewPackage: Codable, Identifiable, Hashable, Sendable {
    public var name: String, isCask: Bool, installed: String, newest: String
    /// Why this one is left alone, if it is.
    public var skip: Skip?
    public enum Skip: String, Codable, Sendable { case pinned, paid, ignored, password }
    public var id: String { (isCask ? "cask/" : "formula/") + name }
    public var terminalCommand: String { "brew upgrade \(isCask ? "--cask" : "--formula") \(name)" }
}

/// Runs the user's own Homebrew: update, upgrade, cleanup.
public struct Homebrew: Sendable {
    public let tool: String
    public init(tool: String) { self.tool = tool }
    public static let installed: Homebrew? = ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"].first(where: FileManager.default.isExecutableFile(atPath:)).map(Homebrew.init)

    /// Without NO_AUTOREMOVE, Homebrew could also uninstall packages.
    private static let settings = ["HOMEBREW_NO_AUTOREMOVE=1", "HOMEBREW_NO_AUTO_UPDATE=1", "HOMEBREW_NO_ENV_HINTS=1", "HOMEBREW_NO_COLOR=1", "HOMEBREW_NO_ASK=1"]

    /// Returns standard output. Errors carry the last line Homebrew wrote.
    @discardableResult
    func run(_ args: [String], onLine: (@Sendable (String) -> Void)? = nil) async throws -> String {
        try await withCheckedThrowingContinuation { cont in
            DispatchQueue.global().async {
                let p = Process(), out = Pipe(), err = Pipe()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/env"); p.arguments = Self.settings + [tool] + args
                p.standardOutput = out; p.standardError = err; p.standardInput = FileHandle.nullDevice
                do { try p.run() } catch { cont.resume(throwing: error); return }
                // Both pipes are read at once, so a full one can't block Homebrew.
                let errors = Box(), done = DispatchGroup()
                DispatchQueue.global().async(group: done) { errors.data = err.fileHandleForReading.readDataToEndOfFile() }
                var all = Data(), line = Data()
                while case let d = out.fileHandleForReading.availableData, !d.isEmpty {
                    all.append(d)
                    guard let onLine else { continue }
                    line.append(d)
                    while let n = line.firstIndex(of: 10) { onLine(String(decoding: line[line.startIndex..<n], as: UTF8.self)); line = Data(line[(n + 1)...]) }
                }
                done.wait(); p.waitUntilExit()
                if p.terminationStatus == 0 { cont.resume(returning: String(decoding: all, as: UTF8.self)); return }
                let lines = String(decoding: errors.data, as: UTF8.self).split(separator: "\n").map(String.init)
                let why = lines.first { $0.hasPrefix("Error:") }.map { String($0.dropFirst(6)).trimmingCharacters(in: .whitespaces) } ?? lines.last ?? "unknown error"
                cont.resume(throwing: UpdaterError("Homebrew: \(why)"))
            }
        }
    }
    private final class Box: @unchecked Sendable { var data = Data() }

    /// "brew update", then the list of outdated packages. `apps` and `keep` protect paid editions and ignored apps.
    public func outdated(refresh: Bool, apps: [InstalledApp], choices: [String: Bool], ignored: Set<String>) async throws -> [BrewPackage] {
        if refresh { try await run(["update"]) }
        var list = try Self.parse(Data(try await run(["outdated", "--json=v2"]).utf8))
        let casks = list.filter(\.isCask).map(\.name)
        if !casks.isEmpty {
            let info = try Self.info(Data(try await run(["info", "--json=v2", "--cask"] + casks).utf8))
            for i in list.indices where list[i].isCask && list[i].skip == nil { list[i].skip = Self.skip(list[i], info[list[i].name], apps, choices, ignored) }
        }
        return list
    }

    static func parse(_ d: Data) throws -> [BrewPackage] {
        guard let j = try JSONSerialization.jsonObject(with: d) as? [String: Any] else { throw UpdaterError("Homebrew's answer could not be read.") }
        func read(_ key: String, _ cask: Bool) -> [BrewPackage] {
            (j[key] as? [[String: Any]] ?? []).compactMap { p in
                guard let n = p["name"] as? String, let v = p["current_version"] as? String else { return nil }
                return BrewPackage(name: n, isCask: cask, installed: (p["installed_versions"] as? [String])?.last ?? "", newest: v, skip: p["pinned"] as? Bool == true ? .pinned : nil)
            }
        }
        return read("formulae", false) + read("casks", true)
    }

    struct Info { var apps: Set<String> = [], needsPassword = false }
    static func info(_ d: Data) throws -> [String: Info] {
        guard let list = (try JSONSerialization.jsonObject(with: d) as? [String: Any])?["casks"] as? [[String: Any]] else { throw UpdaterError("Homebrew's answer could not be read.") }
        var out: [String: Info] = [:]
        for c in list {
            var i = Info()
            for a in c["artifacts"] as? [[String: Any]] ?? [] {
                if let names = a["app"] as? [Any] { i.apps.formUnion(names.compactMap { ($0 as? String).map { ($0 as NSString).lastPathComponent.lowercased() } }) }
                if let t = a["target"] as? String { i.apps.insert((t as NSString).lastPathComponent.lowercased()) }
                if a["pkg"] != nil || a["installer"] != nil { i.needsPassword = true }
                for u in a["uninstall"] as? [[String: Any]] ?? [] where !Set(u.keys).isDisjoint(with: ["launchctl", "pkgutil", "kext", "script", "delete", "early_script"]) { i.needsPassword = true }
            }
            for key in ["token", "full_token"] { if let t = c[key] as? String { out[t] = i } }
        }
        return out
    }

    static func skip(_ p: BrewPackage, _ info: Info?, _ apps: [InstalledApp], _ choices: [String: Bool], _ ignored: Set<String>) -> BrewPackage.Skip? {
        // An app Homebrew says nothing about could be anything, so it is left to the user.
        guard let info else { return .password }
        for a in apps where info.apps.contains((a.path as NSString).lastPathComponent.lowercased()) {
            if ignored.contains(a.path) { return .ignored }
            if Edition.isLocked(a, choices: choices), !Edition.sameEdition(a.displayVersion, p.newest) { return .paid }
        }
        return info.needsPassword ? .password : nil
    }

    public struct Outcome: Sendable { public var problems: [String] = [], restarted: [String] = [], freed: Int64 = 0; public init() {} }

    /// The user's running background services, with their installed versions. Those of the system
    /// administrator are left out: restarting them needs a password.
    func services() async throws -> [String: String] {
        guard let list = try JSONSerialization.jsonObject(with: Data(try await run(["services", "list", "--json"]).utf8)) as? [[String: Any]] else { return [:] }
        let names = list.filter { $0["status"] as? String == "started" && $0["user"] as? String == NSUserName() }.compactMap { $0["name"] as? String }
        guard !names.isEmpty else { return [:] }
        let lines = try await run(["list", "--versions", "--formula"] + names).split(separator: "\n").map { $0.split(separator: " ", maxSplits: 1).map(String.init) }
        return Dictionary(lines.filter { $0.count == 2 }.map { ($0[0], $0[1]) }) { a, _ in a }
    }

    /// Homebrew leaves the old version of a service running after an upgrade. Only services that
    /// were running before and have a new version now are restarted; stopped ones stay stopped.
    private func restart(since before: [String: String], _ out: inout Outcome, onLine: @Sendable (String) -> Void) async {
        guard !before.isEmpty else { return }
        do {
            for (name, version) in try await services().sorted(by: { $0.key < $1.key }) where before[name] != nil && before[name] != version {
                onLine("==> Restarting \(name)")
                do { try await run(["services", "restart", name]); out.restarted.append(name) }
                catch { out.problems.append("\(name) could not be restarted, so its old version may still be running. \(error.localizedDescription)") }
            }
        } catch { out.problems.append("The background services could not be checked. \(error.localizedDescription)") }
    }

    /// Upgrades exactly these packages, restarts their services and cleans up.
    public func upgrade(_ list: [BrewPackage], onLine: @escaping @Sendable (String) -> Void) async -> Outcome {
        var out = Outcome()
        let formulae = list.filter { !$0.isCask && $0.skip == nil }.map(\.name)
        if !formulae.isEmpty {
            let running = (try? await services()) ?? [:]
            do { try await run(["upgrade", "--formula"] + formulae, onLine: onLine) } catch { out.problems.append(error.localizedDescription) }
            // Before the cleanup, which deletes the files the old version still uses.
            await restart(since: running, &out, onLine: onLine)
        }
        // One at a time, so one failing app doesn't stop the others.
        for c in list where c.isCask && c.skip == nil {
            onLine("==> Upgrading \(c.name)")
            do { try await run(["upgrade", "--cask", c.name], onLine: onLine) } catch { out.problems.append("\(c.name): \(error.localizedDescription)") }
        }
        onLine("==> Cleaning up")
        do { out.freed = try await cleanup() } catch { out.problems.append(error.localizedDescription) }
        return out
    }

    /// Old versions and downloads only.
    public func cleanup(preview: Bool = false) async throws -> Int64 {
        Cleanup.freed(try await run(["cleanup", "--prune=all", "-s"] + (preview ? ["--dry-run"] : []))) ?? 0
    }
}
