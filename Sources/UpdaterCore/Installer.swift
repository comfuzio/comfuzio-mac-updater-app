// Comfuzio's Mac Updater. Copyright (C) 2026 comfuzio
// SPDX-License-Identifier: GPL-3.0-only

import AppKit
import CryptoKit
import Foundation

public enum InstallStep: Equatable, Sendable {
    case downloading(Double), verifying, closing, installing
    public var label: String {
        switch self {
        case .downloading(let p): return p > 0 ? "Downloading \(Int(p * 100))%" : "Downloading…"
        case .verifying: return "Verifying…"
        case .closing: return "Closing app…"
        case .installing: return "Installing…"
        }
    }
}

/// Downloads, verifies and swaps an app. The old copy goes to the Trash, so any update can be undone.
public enum Installer {
    public static func runningCopies(of app: InstalledApp) -> [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter { $0.bundleURL?.resolvingSymlinksInPath().path == app.url.resolvingSymlinksInPath().path }
    }

    /// Returns a sentence describing the outcome.
    public static func update(_ r: ScanResult, progress: @escaping @Sendable (InstallStep) -> Void) async throws -> String {
        guard r.status == .update, let rel = r.release, case let .download(link, checksum, edSignature) = rel.method else {
            throw UpdaterError("This app can't be updated automatically.")
        }
        guard let url = Net.https(link) else { throw UpdaterError("The download address is not secure.") }
        let fm = FileManager.default, app = r.app
        // Ask before downloading, so a refusal doesn't cost the user a big download.
        if !rel.isPackage, let reason = Replacing.attempt(app) { throw ReplacingBlocked(reason: reason, name: app.name) }
        let work = fm.temporaryDirectory.appendingPathComponent("MacUpdater-\(UUID().uuidString)")
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }

        progress(.downloading(0))
        let file = try await Downloader.fetch(url, into: work, progress: progress)

        progress(.verifying)
        try verify(file, checksum: checksum, edSignature: edSignature, key: app.sparkleKey)
        let team = try await teamID(app.url)

        if file.pathExtension.lowercased() == "pkg" || file.pathExtension.lowercased() == "mpkg" {
            return try await handPackage(file, app: app, team: team)
        }
        let unpacked = work.appendingPathComponent("unpacked")
        try fm.createDirectory(at: unpacked, withIntermediateDirectories: true)
        try await unpack(file, to: unpacked)
        guard let fresh = findApp(app.bundleID, in: unpacked) else {
            if let pkg = findPackage(in: unpacked) { return try await handPackage(pkg, app: app, team: team) }
            throw UpdaterError("The download does not contain \(app.name).")
        }
        try await checkApp(fresh, replacing: app, team: team, locked: r.locked == true)
        if let reason = Replacing.attempt(app) { throw ReplacingBlocked(reason: reason, name: app.name) }

        // Copy next to the target first, so the final swap is a quick rename.
        let staging = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app.url, create: true)
        defer { try? fm.removeItem(at: staging) }
        let staged = staging.appendingPathComponent(app.url.lastPathComponent)
        try await run("/usr/bin/ditto", [fresh.path, staged.path])

        let running = runningCopies(of: app)
        if !running.isEmpty {
            progress(.closing)
            running.forEach { $0.terminate() }
            for _ in 0..<60 where !runningCopies(of: app).isEmpty { try await Task.sleep(for: .milliseconds(500)) }
            guard runningCopies(of: app).isEmpty else { throw UpdaterError("\(app.name) is still open. Quit it and try again.") }
        }

        try Task.checkCancellation()
        progress(.installing)
        var trashed: NSURL?
        try fm.trashItem(at: app.url, resultingItemURL: &trashed)
        do { try fm.moveItem(at: staged, to: app.url) } catch {
            if let t = trashed as URL? { try? fm.moveItem(at: t, to: app.url) }
            throw UpdaterError("The new version could not be put in place, so the old one was restored. \(error.localizedDescription)")
        }
        if !running.isEmpty { _ = try? await NSWorkspace.shared.openApplication(at: app.url, configuration: .init()) }
        return "\(app.name) was updated from \(app.displayVersion) to \(rel.version). The old version is in the Trash."
    }

    // MARK: Checks

    static func verify(_ file: URL, checksum: Checksum?, edSignature: String?, key: String?) throws {
        let data = try Data(contentsOf: file, options: .mappedIfSafe)
        switch checksum {
        case .sha256(let want):
            guard SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == want.lowercased() else { throw UpdaterError("The download doesn't match its published checksum. Nothing was changed.") }
        case .sha512(let want):
            guard Data(SHA512.hash(data: data)).base64EncodedString() == want else { throw UpdaterError("The download doesn't match its published checksum. Nothing was changed.") }
        case nil: break
        }
        if let key, let k = Data(base64Encoded: key), let edSignature, let s = Data(base64Encoded: edSignature) {
            guard let pub = try? Curve25519.Signing.PublicKey(rawRepresentation: k), pub.isValidSignature(s, for: data) else {
                throw UpdaterError("The developer's signature on this download is not valid. Nothing was changed.")
            }
        }
    }

    static func teamID(_ app: URL) async throws -> String? {
        let out = try await run("/usr/bin/codesign", ["-dv", app.path], check: false)
        return out.split(separator: "\n").first { $0.hasPrefix("TeamIdentifier=") }.map { String($0.dropFirst(15)) }.flatMap { $0 == "not set" ? nil : $0 }
    }

    static func checkApp(_ fresh: URL, replacing app: InstalledApp, team: String?, locked: Bool = false) async throws {
        guard let team else { throw UpdaterError("\(app.name) isn't signed by an identified developer, so it won't be replaced automatically.") }
        guard try await teamID(fresh) == team else { throw UpdaterError("The new version is signed by a different developer. Nothing was changed.") }
        do { try await run("/usr/bin/codesign", ["--verify", "--deep", "--strict", fresh.path]) }
        catch { throw UpdaterError("The new version's signature is damaged. Nothing was changed.") }
        do { try await run("/usr/sbin/spctl", ["--assess", "--type", "execute", fresh.path]) }
        catch { throw UpdaterError("macOS does not trust the new version. Nothing was changed.") }
        guard let new = AppFinder.read(fresh) else { throw UpdaterError("The new version could not be read.") }
        if let m = StabilityPolicy.versionMarker(new.displayVersion, appName: app.name) { throw UpdaterError("The download turned out to be a pre-release (\(m)). Nothing was changed.") }
        if locked, !Edition.sameEdition(app.displayVersion, new.displayVersion) {
            throw UpdaterError("The download is version \(new.displayVersion), a different edition from the one you own. Nothing was changed.")
        }
        let order = Version.compare(Version(app.displayVersion), Version(new.displayVersion))
        if order == .orderedDescending { throw UpdaterError("The download is older than the installed version. Nothing was changed.") }
        if order == .orderedSame, Version.compare(Version(app.build), Version(new.build)) != .orderedAscending {
            throw UpdaterError("The download is the version you already have. Nothing was changed.")
        }
    }

    /// Packages need an administrator, so Apple's Installer takes over after the signature check.
    static func handPackage(_ pkg: URL, app: InstalledApp, team: String?) async throws -> String {
        let out: String
        do { out = try await run("/usr/sbin/pkgutil", ["--check-signature", pkg.path]) }
        catch { throw UpdaterError("The installer package is not signed. Nothing was changed.") }
        guard let team, out.contains("(\(team))") else { throw UpdaterError("The installer package is signed by a different developer. Nothing was changed.") }
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        var dest = downloads.appendingPathComponent(pkg.lastPathComponent), n = 2
        while FileManager.default.fileExists(atPath: dest.path) {
            dest = downloads.appendingPathComponent("\(pkg.deletingPathExtension().lastPathComponent)-\(n).\(pkg.pathExtension)"); n += 1
        }
        try FileManager.default.copyItem(at: pkg, to: dest)
        NSWorkspace.shared.open(dest)
        return "The verified installer for \(app.name) is open. Follow its steps to finish."
    }

    // MARK: Unpacking

    static func unpack(_ file: URL, to dir: URL) async throws {
        switch file.pathExtension.lowercased() {
        case "zip": try await run("/usr/bin/ditto", ["-x", "-k", file.path, dir.path])
        case "dmg":
            let mount = dir.deletingLastPathComponent().appendingPathComponent("mount")
            try await run("/usr/bin/hdiutil", ["attach", file.path, "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", mount.path], input: "Y\n")
            do {
                for item in try FileManager.default.contentsOfDirectory(at: mount, includingPropertiesForKeys: [.isSymbolicLinkKey], options: .skipsHiddenFiles)
                where ["app", "pkg", "mpkg"].contains(item.pathExtension.lowercased()) && (try? item.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true {
                    try await run("/usr/bin/ditto", [item.path, dir.appendingPathComponent(item.lastPathComponent).path])
                }
            } catch { _ = try? await run("/usr/bin/hdiutil", ["detach", mount.path, "-force"]); throw error }
            try await run("/usr/bin/hdiutil", ["detach", mount.path, "-force"])
        case "gz", "tgz", "bz2", "tbz", "xz", "tar": try await run("/usr/bin/tar", ["-xf", file.path, "-C", dir.path])
        default: throw UpdaterError("The updater can't open this kind of download (\(file.lastPathComponent)).")
        }
    }

    private static func children(_ dir: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
    }
    static func findApp(_ id: String, in dir: URL) -> URL? {
        for level in [children(dir), children(dir).filter { $0.pathExtension.isEmpty }.flatMap(children)] {
            if let hit = level.first(where: { $0.pathExtension == "app" && Bundle(url: $0)?.bundleIdentifier == id }) { return hit }
        }
        return nil
    }
    static func findPackage(in dir: URL) -> URL? { children(dir).first { ["pkg", "mpkg"].contains($0.pathExtension) } }

    @discardableResult
    static func run(_ tool: String, _ args: [String], input: String? = nil, check: Bool = true) async throws -> String {
        try await withCheckedThrowingContinuation { cont in
            DispatchQueue.global().async {
                let p = Process(), out = Pipe()
                p.executableURL = URL(fileURLWithPath: tool); p.arguments = args
                p.standardOutput = out; p.standardError = out
                if let input {
                    let i = Pipe(); p.standardInput = i
                    i.fileHandleForWriting.write(Data(input.utf8)); try? i.fileHandleForWriting.close()
                } else { p.standardInput = FileHandle.nullDevice }
                do { try p.run() } catch { cont.resume(throwing: error); return }
                let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                p.waitUntilExit()
                if check, p.terminationStatus != 0 {
                    cont.resume(throwing: UpdaterError("\((tool as NSString).lastPathComponent) failed: \(text.suffix(300))"))
                } else { cont.resume(returning: text) }
            }
        }
    }
}

final class Downloader: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let dir: URL, progress: @Sendable (InstallStep) -> Void
    private var cont: CheckedContinuation<URL, Error>?, last = -1

    private init(_ dir: URL, _ p: @escaping @Sendable (InstallStep) -> Void) { self.dir = dir; progress = p }

    static func fetch(_ url: URL, into dir: URL, progress: @escaping @Sendable (InstallStep) -> Void) async throws -> URL {
        let d = Downloader(dir, progress)
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 60
        let s = URLSession(configuration: c, delegate: d, delegateQueue: nil)
        defer { s.finishTasksAndInvalidate() }
        let task = s.downloadTask(with: url)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { d.cont = $0; task.resume() }
        } onCancel: { task.cancel() }
    }

    func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didWriteData _: Int64, totalBytesWritten n: Int64, totalBytesExpectedToWrite total: Int64) {
        guard total > 0 else { return }
        let pct = Int(n * 100 / total)
        if pct != last { last = pct; progress(.downloading(Double(pct) / 100)) }
    }
    func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didFinishDownloadingTo tmp: URL) {
        guard let r = t.response as? HTTPURLResponse, r.statusCode == 200, r.url?.scheme == "https" || (t.originalRequest?.url?.host == "127.0.0.1" && r.url?.host == "127.0.0.1") else {
            finish(.failure(UpdaterError("The download server refused the request."))); return
        }
        do {
            var name = (r.suggestedFilename ?? r.url!.lastPathComponent).replacingOccurrences(of: "/", with: "_")
            if name.hasPrefix(".") { name = "download" + name }
            let known = ["zip", "dmg", "pkg", "mpkg", "gz", "tgz", "bz2", "tbz", "xz", "tar"]
            if !known.contains((name as NSString).pathExtension.lowercased()) {
                name = "download." + (try Self.sniff(tmp))
            }
            let dest = dir.appendingPathComponent(name)
            try FileManager.default.moveItem(at: tmp, to: dest)
            finish(.success(dest))
        } catch { finish(.failure(error)) }
    }
    func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError e: Error?) { if let e { finish(.failure(e)) } }
    private func finish(_ r: Result<URL, Error>) { cont?.resume(with: r); cont = nil }

    private static func sniff(_ f: URL) throws -> String {
        let h = try FileHandle(forReadingFrom: f); defer { try? h.close() }
        let b = try h.read(upToCount: 4) ?? Data()
        if b.starts(with: [0x50, 0x4B]) { return "zip" }
        if b.starts(with: Array("xar!".utf8)) { return "pkg" }
        return "dmg"
    }
}
