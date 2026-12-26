// Comfuzio's Mac Updater. Copyright (C) 2026 comfuzio
// SPDX-License-Identifier: GPL-3.0-only

import Foundation

public enum AppFinder {
    public static var defaultFolders: [URL] {
        [URL(fileURLWithPath: "/Applications"),
         FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")]
    }

    public static func find(in folders: [URL] = defaultFolders) -> [InstalledApp] {
        var out: [InstalledApp] = []
        for f in folders { walk(f, depth: 0, into: &out) }
        var seen = Set<String>()
        return out.filter { seen.insert($0.path).inserted }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private static func walk(_ dir: URL, depth: Int, into out: inout [InstalledApp]) {
        let items = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                                                                  options: .skipsHiddenFiles)) ?? []
        for item in items {
            let v = try? item.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard v?.isDirectory == true, v?.isSymbolicLink != true else { continue }
            if item.pathExtension == "app" {
                if let app = read(item) { out.append(app) }
            } else if depth < 2 {
                walk(item, depth: depth + 1, into: &out)
            }
        }
    }

    public static func read(_ url: URL) -> InstalledApp? {
        guard let data = try? Data(contentsOf: url.appendingPathComponent("Contents/Info.plist")),
              let p = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any],
              let id = p["CFBundleIdentifier"] as? String else { return nil }
        let mas = FileManager.default.fileExists(atPath: url.appendingPathComponent("Contents/_MASReceipt/receipt").path)
        // macOS itself updates Apple's bundled apps; browser web-app shortcuts have no updates of their own.
        if id.hasPrefix("com.apple."), !mas { return nil }
        if id.contains(".app.") && (id.hasPrefix("com.google.Chrome") || id.hasPrefix("com.microsoft.edgemac") || id.hasPrefix("com.brave.Browser")) { return nil }
        // Autodesk's uninstallers are not apps to keep up to date.
        if id.hasPrefix("com.autodesk.Remove_") { return nil }
        // The updater does not list itself.
        if id == "gr.comfuzio.mac-updater" { return nil }
        // Google Docs, Sheets and Slides here are only shortcuts that come with Google Drive.
        if id.hasPrefix("com.google.drivefs.shortcuts.") { return nil }
        var short = (p["CFBundleShortVersionString"] as? String ?? "").components(separatedBy: " Copyright")[0].trimmingCharacters(in: .whitespaces)
        let build = (p["CFBundleVersion"] as? String ?? "").trimmingCharacters(in: .whitespaces)
        if short.isEmpty, build.isEmpty { short = EmbeddedVersion.read(url, id: id, program: p["CFBundleExecutable"] as? String) ?? "" }
        return InstalledApp(path: url.path, name: url.deletingPathExtension().lastPathComponent, bundleID: id,
                            shortVersion: short,
                            build: build,
                            isAppStore: mas, feedURL: p["SUFeedURL"] as? String, sparkleKey: p["SUPublicEDKey"] as? String)
    }
}
