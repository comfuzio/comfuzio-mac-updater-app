// Comfuzio's Mac Updater. Copyright (C) 2026 comfuzio
// SPDX-License-Identifier: GPL-3.0-only

import Foundation

/// Why an app can't be replaced from here, so the user has to update it from inside.
public struct ReplacingBlocked: LocalizedError, Equatable {
    public enum Reason: Sendable { case owner, privacy }
    public let reason: Reason, name: String
    public init(reason: Reason, name: String) { self.reason = reason; self.name = name }
    public var errorDescription: String? {
        switch reason {
        case .owner: "\(name) was installed for the whole Mac by an administrator, so this app can't replace it. Open \(name) and update it from inside, or get it from its website."
        case .privacy: "macOS doesn't allow this app to replace \(name). You can allow it in System Settings › Privacy & Security › App Management, or open \(name) and update it from inside."
        }
    }
}

public enum Replacing {
    /// Looks without touching anything. Before the first refusal macOS doesn't tell, so `attempt` decides.
    public static func obstacle(_ app: InstalledApp) -> ReplacingBlocked.Reason? {
        guard owns(app.path), owns(app.url.deletingLastPathComponent().path) else { return .owner }
        return access(app.path, W_OK) == 0 ? nil : .privacy
    }

    /// Asks macOS for real by opening a file of the app for writing. Nothing is written. A refusal
    /// also puts the updater on the App Management list, where the user can allow it.
    static func attempt(_ app: InstalledApp) -> ReplacingBlocked.Reason? {
        if obstacle(app) == .owner { return .owner }
        let file = app.path + "/Contents/Info.plist"
        guard owns(file) else { return .owner }
        let fd = open(file, O_WRONLY)
        guard fd >= 0 else { return .privacy }
        close(fd)
        return obstacle(app)
    }

    /// The plain file permissions. access() can't be used: it also answers no because of App Management.
    static func owns(_ path: String) -> Bool {
        var s = stat()
        guard stat(path, &s) == 0 else { return false }
        let me = getuid()
        if me == 0 { return true }
        if s.st_uid == me { return s.st_mode & S_IWUSR != 0 }
        var groups = [gid_t](repeating: 0, count: 256)
        let n = Int(getgroups(256, &groups))
        if s.st_gid == getgid() || groups.prefix(max(n, 0)).contains(s.st_gid) { return s.st_mode & S_IWGRP != 0 }
        return s.st_mode & S_IWOTH != 0
    }
}

extension Release {
    /// Packages are opened in Apple's Installer, which asks for the password itself.
    public var isPackage: Bool {
        guard case .download(let u, _, _) = method else { return false }
        return package == true || ["pkg", "mpkg"].contains((URL(string: u)?.pathExtension ?? "").lowercased())
    }
}
