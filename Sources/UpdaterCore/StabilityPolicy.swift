// Comfuzio's Mac Updater. Copyright (C) 2026 comfuzio
// SPDX-License-Identifier: GPL-3.0-only

import Foundation

/// The heart of the app: decides whether something a vendor published is a stable release.
/// Any single sign of a pre-release is enough to reject it.
public enum StabilityPolicy {
    static let words: Set<String> = [
        "alpha", "beta", "betas", "rc", "prerelease", "preview", "previews", "nightly", "canary",
        "dev", "snapshot", "insider", "insiders", "experimental", "unstable", "testing", "staging",
        "publicbeta", "testflight", "daily",
    ]
    static let stableChannels: Set<String> = [
        "", "stable", "release", "releases", "production", "prod", "public", "final", "default", "latest", "general", "ga",
    ]

    /// Splits "obs-33.1.0-beta1-macOS" into words and also separates trailing digits ("beta1" -> "beta").
    static func tokens(_ text: String) -> [String] {
        text.lowercased()
            .split(whereSeparator: { !($0.isLetter || $0.isNumber) })
            .flatMap { chunk -> [String] in
                var out: [String] = [], current = "", digits: Bool?
                for ch in chunk {
                    if let d = digits, d != ch.isNumber { out.append(current); current = "" }
                    current.append(ch); digits = ch.isNumber
                }
                return out + [current]
            }
    }

    /// Returns the word that gives a pre-release away, or nil when the text looks stable.
    /// `appName` words are excused, so an app that is really called "Preview" still works.
    public static func marker(in text: String, appName: String = "") -> String? {
        let own = Set(tokens(appName))
        let t = tokens(text)
        for (i, token) in t.enumerated() {
            if words.contains(token), !own.contains(token) { return token }
            if token == "pre", !own.contains("pre"), i + 1 < t.count,
               t[i + 1] == "release" || t[i + 1].first?.isNumber == true { return "pre-release" }
            if token == "release", i + 1 < t.count, t[i + 1] == "candidate" { return "release candidate" }
        }
        return nil
    }

    /// Short forms used only inside version numbers: 1.2b3, 2.0a1.
    public static func versionMarker(_ version: String, appName: String = "") -> String? {
        if let m = marker(in: version, appName: appName) { return m }
        if version.range(of: #"(^|\s)v?\d+(\.\d+)+[ab]\d+(\s|$)"#, options: [.regularExpression, .caseInsensitive]) != nil {
            return "beta-style version number"
        }
        return nil
    }

    /// Reason for rejecting a release, or nil if it is stable.
    public static func rejection(version: String, title: String? = nil, channel: String? = nil,
                                 urls: [String?] = [], appName: String = "") -> String? {
        let ch = (channel ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !stableChannels.contains(ch) { return "published on the “\(ch)” channel" }
        if let m = versionMarker(version, appName: appName) { return "version is marked “\(m)”" }
        if let title, let m = marker(in: title, appName: appName) { return "title says “\(m)”" }
        for case let url? in urls {
            guard let c = URLComponents(string: url) else { continue }
            // Host names are ignored; only the path tells which release is being served.
            if let m = marker(in: c.path, appName: appName) { return "download link says “\(m)”" }
        }
        return nil
    }
}
