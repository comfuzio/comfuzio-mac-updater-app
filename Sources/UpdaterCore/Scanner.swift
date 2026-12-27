// Comfuzio's Mac Updater. Copyright (C) 2026 comfuzio
// SPDX-License-Identifier: GPL-3.0-only

import Foundation

public enum Scanner {
    /// Checks every app, reporting each result as it arrives.
    public static func scan(_ apps: [InstalledApp], editionChoices: [String: Bool] = [:], shared: SharedVersions = .init(), onResult: @escaping @Sendable (ScanResult) async -> Void) async {
        async let catalogueTask = try? Catalogue.load()
        async let storeTask = AppStore.lookup(apps.filter(\.isAppStore).map(\.bundleID))
        let (catalogue, store) = await (catalogueTask, storeTask)
        await withTaskGroup(of: ScanResult.self) { group in
            var it = apps.makeIterator()
            func next() { if let a = it.next() { group.addTask {
                let locked = Edition.isLocked(a, choices: editionChoices)
                var r = await check(a, catalogue, store, locked: locked)
                r = MicrosoftAutoUpdate.apply(Launcher.apply(r))
                r = shared.fill(r, locked: locked)
                if locked { r = Edition.apply(r) }
                r = Successor.apply(r)
                if r.status == .unknown || r.status == .unsure, let n = Recipes.notes[a.bundleID] { r.note = n }
                return r.sameVersionShownOnce()
            } } }
            for _ in 0..<6 { next() }
            for await r in group { await onResult(r); next() }
        }
    }

    static func check(_ found: InstalledApp, _ catalogue: Catalogue?, _ store: [String: AppStore.Entry], locked: Bool) async -> ScanResult {
        let app = Receipt.inUse(Launcher.inUse(found))
        if app.isAppStore { return AppStore.check(app, store) }
        if app.bundleID == Steam.bundleID {
            do { return try await Steam.check(app) }
            catch { return ScanResult(app: app, status: .unknown, note: error.localizedDescription) }
        }
        if app.bundleID == Parsec.bundleID, let r = try? await Parsec.check(app) { return r }
        // Its answer is final: another list must not offer what AutoUpdate itself doesn't.
        if let r = try? await MicrosoftAutoUpdate.check(app) { return r }
        // The developer's own channels come first; the catalogue fills the gaps.
        var skipped: [String] = [], fallback: ScanResult?
        let direct: [(InstalledApp) async throws -> ScanResult?] = [
            { try await SparkleFeed.check($0, locked: locked) }, Electron.check, GitHub.check, { try await WebRecipe.check($0, locked: locked) },
        ]
        for source in direct {
            guard let r = try? await source(app) else { continue }
            skipped += r.skipped
            if r.status == .upToDate || r.status == .update {
                return ScanResult(app: r.app, status: r.status, release: r.release, note: r.note, skipped: skipped)
            }
            if fallback == nil || fallback?.release == nil { fallback = r }
        }
        if var c = catalogue?.check(app), c.status != .unknown, !(c.status == .unsure && fallback?.release != nil) {
            c.skipped = skipped; return c
        }
        if var f = fallback { f.skipped = skipped; return f }
        return ScanResult(app: app, status: .unknown, note: catalogue == nil ? "The catalogue could not be downloaded." : "No trustworthy source for this app yet.", skipped: skipped)
    }
}
