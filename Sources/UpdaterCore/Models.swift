// Comfuzio's Mac Updater. Copyright (C) 2026 comfuzio
// SPDX-License-Identifier: GPL-3.0-only

import Foundation

public struct InstalledApp: Identifiable, Hashable, Codable {
    public var id: String { path }
    public let path: String
    public let name: String
    public let bundleID: String
    public let shortVersion: String
    public let build: String
    public let isAppStore: Bool
    public let feedURL: String?
    public let sparkleKey: String?
    public var url: URL { URL(fileURLWithPath: path) }
    public var displayVersion: String { shortVersion.isEmpty ? build : shortVersion }

    public init(path: String, name: String, bundleID: String, shortVersion: String, build: String,
                isAppStore: Bool = false, feedURL: String? = nil, sparkleKey: String? = nil) {
        self.path = path; self.name = name; self.bundleID = bundleID
        self.shortVersion = shortVersion; self.build = build
        self.isAppStore = isAppStore; self.feedURL = feedURL; self.sparkleKey = sparkleKey
    }
}

public enum Checksum: Hashable, Codable { case sha256(String), sha512(String) }

public enum UpdateMethod: Hashable, Codable {
    /// The updater downloads, verifies and replaces the app.
    case download(url: String, checksum: Checksum?, edSignature: String?)
    /// Must be updated elsewhere: App Store page or a web page.
    case openURL(String)
    /// The app updates itself when opened (Steam).
    case openApp
}

public struct Release: Hashable, Codable {
    public var version: String
    public var build: String?
    public var source: String
    public var method: UpdateMethod
    public var homepage: String?
    public var notesURL: String?
    public var notes: String?
    public var date: String?
    /// True when it was reported by other users instead of an official source.
    public var shared: Bool?
    /// True when the download is known to hold an installer package.
    public var package: Bool?
}

public enum Status: String, Codable {
    case upToDate, update
    /// Only a different paid edition exists; the installed one is being kept on purpose.
    case held
    /// The installed copy is ahead of the newest stable release (usually a beta).
    case ahead
    /// Something was found, but not reliably enough to bother the user.
    case unsure
    case unknown
}

public struct ScanResult: Identifiable, Hashable, Codable {
    public var id: String { app.id }
    public var app: InstalledApp
    public var status: Status
    public var release: Release?
    public var note: String?
    /// Pre-releases that were seen and deliberately skipped.
    public var skipped: [String]
    /// True when the app only accepts updates within its installed major version. Optional so older saved data still loads.
    public var locked: Bool?
    public var isMajor: Bool {
        guard status == .update, let r = release, let a = Version(app.displayVersion).major,
              let b = Version(r.version).major else { return false }
        return b > a
    }
    public init(app: InstalledApp, status: Status, release: Release? = nil, note: String? = nil, skipped: [String] = []) {
        self.app = app; self.status = status; self.release = release; self.note = note; self.skipped = skipped
    }
    /// Key used for "ignore this update".
    public var updateKey: String { "\(app.bundleID)|\(release?.version ?? "")|\(release?.build ?? "")" }
}
