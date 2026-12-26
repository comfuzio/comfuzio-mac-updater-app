// Comfuzio's Mac Updater. Copyright (C) 2026 comfuzio
// SPDX-License-Identifier: GPL-3.0-only

import Foundation

/// Reads the vendor's own Sparkle feed and keeps only stable releases this Mac can run.
public final class SparkleFeed: NSObject, XMLParserDelegate {
    public struct Item {
        public var title = "", version = "", short = "", channel = "", minOS = "", maxOS = "", hardware = ""
        public var url = "", signature = "", os = "", date = "", notesURL = "", notes = "", link = ""
        public var informational = false
        public var display: String { short.isEmpty ? version : short }
    }
    private var items: [Item] = [], item: Item?, text = "", inDeltas = false

    public static func parse(_ data: Data) -> [Item] {
        let d = SparkleFeed(), p = XMLParser(data: data)
        p.delegate = d; p.parse()
        return d.items
    }

    public func parser(_ p: XMLParser, didStartElement e: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String]) {
        text = ""
        switch e {
        case "item": item = Item()
        case "sparkle:deltas": inDeltas = true
        case "sparkle:informationalUpdate": item?.informational = true
        case "enclosure" where !inDeltas && item != nil:
            let os = a["sparkle:os"] ?? ""
            guard os.isEmpty || os == "macos" || os == "osx" else { item?.os = os; return }
            item?.url = a["url"] ?? ""
            item?.signature = a["sparkle:edSignature"] ?? ""
            if let v = a["sparkle:version"] { item?.version = v }
            if let v = a["sparkle:shortVersionString"] { item?.short = v }
        default: break
        }
    }
    public func parser(_ p: XMLParser, foundCharacters s: String) { text += s }
    public func parser(_ p: XMLParser, foundCDATA d: Data) { text += String(decoding: d, as: UTF8.self) }
    public func parser(_ p: XMLParser, didEndElement e: String, namespaceURI: String?, qualifiedName: String?) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch e {
        case "item": if let i = item { items.append(i) }; item = nil
        case "sparkle:deltas": inDeltas = false
        case "title": item?.title = t
        case "sparkle:version": item?.version = t
        case "sparkle:shortVersionString": item?.short = t
        case "sparkle:channel": item?.channel = t
        case "sparkle:minimumSystemVersion": item?.minOS = t
        case "sparkle:maximumSystemVersion": item?.maxOS = t
        case "sparkle:hardwareRequirements": item?.hardware = t
        case "sparkle:releaseNotesLink": item?.notesURL = t
        case "description": item?.notes = t
        case "link": item?.link = t
        case "pubDate": item?.date = t
        default: break
        }
        text = ""
    }

    /// Newest acceptable item, plus the pre-releases that were passed over.
    public static func newestStable(_ items: [Item], appName: String, edition: String? = nil) -> (Item?, [String]) {
        var best: Item?, skipped: [String] = []
        for i in items where !(i.version.isEmpty && i.short.isEmpty) {
            if !i.os.isEmpty && i.url.isEmpty { continue }
            if let why = StabilityPolicy.rejection(version: i.display + " " + i.version, title: i.title, channel: i.channel,
                                                   urls: [i.url, i.notesURL], appName: appName) {
                skipped.append("\(i.display): \(why)"); continue
            }
            if let edition, !Edition.sameEdition(edition, i.display) { continue }
            guard System.satisfies(minimum: i.minOS) else { continue }
            if !i.maxOS.isEmpty, Version.compare(System.osVersion, Version(i.maxOS)) == .orderedDescending { continue }
            if i.hardware.contains("arm64"), !System.isARM { continue }
            if let b = best {
                let r = !i.version.isEmpty && !b.version.isEmpty
                    ? Version.compare(Version(b.version), Version(i.version))
                    : Version.compare(Version(b.display), Version(i.display))
                if r == .orderedAscending { best = i }
            } else { best = i }
        }
        return (best, skipped)
    }

    static func check(_ app: InstalledApp, locked: Bool) async throws -> ScanResult? {
        guard let feed = app.feedURL, !feed.isEmpty else { return nil }
        let (data, _) = try await Net.get(feed)
        let (best, skipped) = newestStable(parse(data), appName: app.name, edition: locked ? app.displayVersion : nil)
        guard let b = best else {
            return skipped.isEmpty ? nil : ScanResult(app: app, status: .unknown, note: "The developer's feed only lists pre-releases.", skipped: skipped)
        }
        let order = !b.version.isEmpty && !app.build.isEmpty
            ? Version.compare(Version(app.build), Version(b.version))
            : Version.compare(Version(app.displayVersion), Version(b.display))
        let page = [b.link, b.notesURL].first { !$0.isEmpty }
        let method: UpdateMethod = b.informational || b.url.isEmpty
            ? page.map { .openURL($0) } ?? .openApp
            : .download(url: b.url, checksum: nil, edSignature: b.signature.isEmpty ? nil : b.signature)
        let rel = Release(version: b.display, build: b.version.isEmpty ? nil : b.version, source: "Developer's update feed",
                          method: method, homepage: b.link.isEmpty ? nil : b.link,
                          notesURL: b.notesURL.isEmpty ? nil : b.notesURL, notes: b.notes.isEmpty ? nil : b.notes, date: b.date)
        return ScanResult(app: app, status: Judge.status(order), release: rel, skipped: skipped)
    }
}
