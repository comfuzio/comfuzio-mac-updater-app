// Comfuzio's Mac Updater. Copyright (C) 2026 comfuzio
// SPDX-License-Identifier: GPL-3.0-only

import AppKit
import CryptoKit
import Foundation

/// Updates this app itself. Every release is signed with a private key that never leaves the
/// developer's Mac, so neither the server nor anyone in between can slip in a different app.
public enum SelfUpdate {
    static let publicKey = "UjajTERbzfY0Ke4kak01k5srlrPntvPuXXEefiTrqDI="
    static let bundleID = "gr.comfuzio.mac-updater"

    public struct Manifest: Codable, Equatable, Sendable { public var version: String; var size: Int, sha256: String, signature: String }

    static func isGenuine(_ m: Manifest, key: String = publicKey) -> Bool {
        guard let k = Data(base64Encoded: key), let s = Data(base64Encoded: m.signature), let pub = try? Curve25519.Signing.PublicKey(rawRepresentation: k) else { return false }
        return pub.isValidSignature(s, for: Data("\(m.version)|\(m.sha256)".utf8))
    }

    static func isNewer(_ m: Manifest, than current: String) -> Bool {
        StabilityPolicy.rejection(version: m.version) == nil && Version.compare(Version(current), Version(m.version)) == .orderedAscending
    }

    /// The newer version on offer, or nil. Only asks for the newest version; nothing about the Mac is sent.
    public static func check(current: String) async throws -> Manifest? {
        let m = try await SharedVersions.call("GET", "/v1/latest", as: Manifest.self)
        return isNewer(m, than: current) && isGenuine(m) ? m : nil
    }

    /// Replaces the app at `target`; the old copy goes to the Trash.
    public static func install(_ m: Manifest, at target: URL, progress: @escaping @Sendable (InstallStep) -> Void) async throws {
        let fm = FileManager.default
        guard isGenuine(m) else { throw UpdaterError("This update isn't signed by the developer. Nothing was changed.") }
        guard !target.path.contains("/AppTranslocation/") else { throw UpdaterError("Move the app to your Applications folder first, then open it from there.") }
        guard fm.isWritableFile(atPath: target.deletingLastPathComponent().path), fm.isWritableFile(atPath: target.path) else { throw UpdaterError("The app can't be replaced where it is. Move it to your Applications folder.") }
        guard let old = version(of: target) else { throw UpdaterError("The installed app could not be read.") }
        guard isNewer(m, than: old), let server = SharedVersions.server, let url = URL(string: server + "/download") else { throw UpdaterError("There is no newer version.") }

        let work = fm.temporaryDirectory.appendingPathComponent("MacUpdater-\(UUID().uuidString)")
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }
        progress(.downloading(0))
        let zip = try await Downloader.fetch(url, into: work, progress: progress)
        progress(.verifying)
        try Installer.verify(zip, checksum: .sha256(m.sha256), edSignature: nil, key: nil)
        let out = work.appendingPathComponent("unpacked")
        try fm.createDirectory(at: out, withIntermediateDirectories: true)
        try await Installer.run("/usr/bin/ditto", ["-x", "-k", zip.path, out.path])
        guard let fresh = try fm.contentsOfDirectory(at: out, includingPropertiesForKeys: nil).first(where: { $0.pathExtension == "app" }),
              version(of: fresh) == m.version else { throw UpdaterError("The download is not the announced version. Nothing was changed.") }
        try await Installer.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", fresh.path])

        progress(.installing)
        let staging = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: target, create: true)
        defer { try? fm.removeItem(at: staging) }
        let staged = staging.appendingPathComponent(target.lastPathComponent)
        try await Installer.run("/usr/bin/ditto", [fresh.path, staged.path])
        var trashed: NSURL?
        try fm.trashItem(at: target, resultingItemURL: &trashed)
        do { try fm.moveItem(at: staged, to: target) } catch {
            if let t = trashed as URL? { try? fm.moveItem(at: t, to: target) }
            throw UpdaterError("The new version could not be put in place, so the old one was restored. \(error.localizedDescription)")
        }
    }

    /// Opens the new copy as soon as this one has quit.
    @MainActor public static func relaunch(_ app: URL) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; exec /usr/bin/open \"$2\"", "sh", String(ProcessInfo.processInfo.processIdentifier), app.path]
        do { try p.run(); NSApp.terminate(nil) } catch {}
    }

    static func version(of app: URL) -> String? {
        guard let d = try? Data(contentsOf: app.appendingPathComponent("Contents/Info.plist")),
              let p = (try? PropertyListSerialization.propertyList(from: d, format: nil)) as? [String: Any], p["CFBundleIdentifier"] as? String == bundleID else { return nil }
        return p["CFBundleShortVersionString"] as? String
    }
}
