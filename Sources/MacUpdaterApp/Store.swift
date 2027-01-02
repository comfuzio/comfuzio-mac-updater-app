// Comfuzio's Mac Updater. Copyright (C) 2026 comfuzio
// SPDX-License-Identifier: GPL-3.0-only

import AppKit
import ServiceManagement
import UpdaterCore
import SwiftUI
import UserNotifications

enum Filter: String, CaseIterable, Identifiable {
    case all = "Show all apps", noStore = "Hide App Store apps", auto = "Only apps that update from here", unknown = "Only apps without version info"
    var id: String { rawValue }
}

@MainActor
final class Store: ObservableObject {
    static let shared = Store()

    struct Saved: Codable {
        var results: [ScanResult] = [], lastScan: Date?, ignoredApps: Set<String> = [], ignoredUpdates: Set<String> = [], notified: Set<String> = []
        /// Bundle identifiers the user chose to keep on one edition (true) or not (false).
        var editionChoices: [String: Bool]?
        /// Random key for the shared version list; kept so strikes stay with the same sender.
        var sharedKey: String?
        var standing: SharedVersions.Standing?
        /// Apps (by path) that turned out to be impossible to replace from here.
        var openOnly: Set<String>?
    }
    @Published private(set) var saved = Saved() { didSet { persist() } }
    @Published private(set) var scanning = false
    @Published private(set) var progress = 0.0
    @Published private(set) var updating: [String: InstallStep] = [:]
    /// Messages appear in the window, so it opens when there is one to read.
    @Published var message: String? { didSet { if message != nil { showWindow() } } }
    enum Tab { case apps, homebrew, cleanup, settings }
    @Published var tab = Tab.apps
    var showWindow: () -> Void = {}
    /// Apps being updated outside this app, and until when to look for the result.
    @Published private(set) var waiting: [String: Date] = [:]
    /// Apps that were updated since the last scan, to say so in the list.
    @Published private(set) var finished: Set<String> = []
    private var watcher: Task<Void, Never>?
    private var tasks: [String: Task<Void, Never>] = [:]
    private var timer: Timer?

    private let file: URL = {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("ComfuzioMacUpdater")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d.appendingPathComponent("state.json")
    }()

    var dailyScan: Bool { UserDefaults.standard.object(forKey: "dailyScan") as? Bool ?? true }
    var nextScan: Date? { dailyScan ? saved.lastScan?.addingTimeInterval(86400) : nil }

    private init() {
        if let d = try? Data(contentsOf: file), let s = try? JSONDecoder().decode(Saved.self, from: d) { saved = s }
    }

    func start() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 900, repeats: true) { _ in Task { @MainActor in Store.shared.scanIfDue(); await Store.shared.noticeUpdates() } }
        // Coming back from a website or an installer: look at once.
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in Task { @MainActor in await Store.shared.noticeUpdates() } }
        scanIfDue()
    }
    private func scanIfDue() {
        if saved.lastScan == nil || (dailyScan && Date() > nextScan ?? .distantPast) { scan() }
    }

    // MARK: This app's own updates

    let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
    @Published private(set) var newer: SelfUpdate.Manifest?
    @Published private(set) var selfStep: InstallStep?

    /// The answer to the last check the user asked for, shown next to the button.
    @Published private(set) var selfNote: String?
    @Published private(set) var checkingSelf = false

    /// Returns what to tell the user, or nil when the update bar already says it.
    @discardableResult
    func checkSelf() async -> String? {
        do {
            newer = try await SelfUpdate.check(current: version)
            return newer == nil ? "You have the newest version (\(version))." : nil
        } catch { return "The newest version could not be checked. Try again later." }
    }
    /// The user asked: answer next to the button, or in an alert when asked from the top menu.
    func askSelf(alert: Bool = false) {
        guard !checkingSelf, selfStep == nil else { return }
        checkingSelf = true; selfNote = nil
        Task {
            let answer = await checkSelf()
            checkingSelf = false
            if alert { message = answer } else { selfNote = answer }
        }
    }
    func updateSelf() {
        guard let m = newer, selfStep == nil else { return }
        guard updating.isEmpty, BrewModel.shared.work != .upgrading else { message = "Wait until the other updates have finished."; return }
        selfStep = .downloading(0)
        Task {
            do {
                try await SelfUpdate.install(m, at: Bundle.main.bundleURL) { step in Task { @MainActor in if Store.shared.selfStep != nil { Store.shared.selfStep = step } } }
                SelfUpdate.relaunch(Bundle.main.bundleURL)
            } catch { message = error.localizedDescription }
            selfStep = nil
        }
    }

    // MARK: Lists

    var visible: [ScanResult] { saved.results.filter { !saved.ignoredApps.contains($0.app.path) } }
    func hasUpdate(_ r: ScanResult) -> Bool { r.status == .update && !saved.ignoredUpdates.contains(r.updateKey) }
    var outdated: [ScanResult] { visible.filter(hasUpdate) }
    func isAutomatic(_ r: ScanResult) -> Bool { if case .download? = r.release?.method { return obstacle(r) == nil } else { return false } }
    /// Why this update has to be done inside the app itself, if it does.
    func obstacle(_ r: ScanResult) -> ReplacingBlocked.Reason? {
        guard case .download? = r.release?.method, r.release?.isPackage == false else { return nil }
        return Replacing.obstacle(r.app) ?? (saved.openOnly?.contains(r.id) == true ? .owner : nil)
    }
    /// macOS keeps this app from replacing others until the user allows it.
    var needsPermission: Bool { outdated.contains { obstacle($0) == .privacy } }
    static func openPermission() { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AppBundles")!) }
    private func openToUpdate(_ r: ScanResult) { NSWorkspace.shared.open(r.app.url); watch(r) }

    private func explain(_ b: ReplacingBlocked, _ r: ScanResult) {
        if b.reason == .owner { saved.openOnly = (saved.openOnly ?? []).union([r.id]) } else { objectWillChange.send() }
        let a = NSAlert(); a.messageText = "\(r.app.name) can't be updated from here"
        a.informativeText = b.localizedDescription + (b.reason == .privacy ? "\n\nmacOS may ask for this again after each new version of Comfuzio's Mac Updater." : "")
        a.addButton(withTitle: "Open \(r.app.name)")
        if b.reason == .privacy { a.addButton(withTitle: "Open System Settings") }
        a.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        NSApp.activate(ignoringOtherApps: true)
        switch a.runModal() {
        case .alertFirstButtonReturn: openToUpdate(r)
        case .alertSecondButtonReturn where b.reason == .privacy: Self.openPermission()
        default: break
        }
    }

    // MARK: Scanning

    func scan() {
        guard !scanning else { return }
        scanning = true; progress = 0; finished = []
        Task {
            await checkSelf()
            let apps = await Task.detached { AppFinder.find() }.value
            var found: [ScanResult] = []
            await loadShared()
            await Scanner.scan(apps, editionChoices: saved.editionChoices ?? [:], shared: shared) { r in
                await MainActor.run { found.append(r); self.progress = Double(found.count) / Double(max(apps.count, 1)) }
            }
            // Keep earlier answers if the network is down, so a bad connection never blanks the list.
            let offline = !found.contains { $0.release != nil }
            if offline, !saved.results.isEmpty {
                message = "No update source could be reached. Check your internet connection."
            } else {
                var s = saved
                s.results = found.sorted { $0.app.name.localizedCaseInsensitiveCompare($1.app.name) == .orderedAscending }
                s.lastScan = Date()
                saved = s
                notify()
                await sendShared()
            }
            scanning = false
            await noticeUpdates()
            if !offline { await BrewModel.shared.check(notify: true) }
        }
    }

    func rescan(_ r: ScanResult) async {
        guard let app = AppFinder.read(r.app.url) else { saved.results.removeAll { $0.id == r.id }; return }
        await Scanner.scan([app], editionChoices: saved.editionChoices ?? [:], shared: shared) { new in
            await MainActor.run { if let i = self.saved.results.firstIndex(where: { $0.id == r.id }) { self.saved.results[i] = Scanner.settle(new, after: r) } }
        }
    }

    // MARK: Updates done elsewhere

    static let patience: TimeInterval = 15 * 60

    /// The user was sent to a website, the App Store or an installer: look for the result for a while.
    private func watch(_ r: ScanResult) {
        waiting[r.id] = Date().addingTimeInterval(Self.patience)
        guard watcher == nil else { return }
        watcher = Task {
            while !waiting.isEmpty {
                try? await Task.sleep(for: .seconds(5))
                waiting = waiting.filter { $0.value > Date() }
                await noticeUpdates(only: Set(waiting.keys))
            }
            watcher = nil
        }
    }
    func stopWaiting(_ r: ScanResult) { waiting[r.id] = nil }

    private var noticing = false
    /// Reads the installed versions and checks again only the apps that changed.
    func noticeUpdates(only ids: Set<String>? = nil) async {
        guard !noticing, !scanning else { return }
        noticing = true; defer { noticing = false }
        // A full scan may have seen the finished update first.
        for r in saved.results where waiting[r.id] != nil && r.status != .update {
            waiting[r.id] = nil
            if r.status == .upToDate || r.status == .ahead { finished.insert(r.id) }
        }
        let list = saved.results.filter { (ids?.contains($0.id) ?? true) && updating[$0.id] == nil }
        let changed = await Task.detached { () -> [ScanResult] in
            let first = list.filter(Scanner.hasChanged)
            guard !first.isEmpty else { return [] }
            // An installer may still be copying: the version has to stay the same for a moment.
            let before = first.map(Scanner.current)
            try? await Task.sleep(for: .seconds(2))
            return zip(first, before).filter { $1 != nil && Scanner.current($0) == $1 }.map(\.0)
        }.value
        for r in changed where !scanning {
            await rescan(r)
            guard let new = saved.results.first(where: { $0.id == r.id }) else { continue }
            let waited = waiting.removeValue(forKey: r.id) != nil
            guard r.status == .update, new.status == .upToDate || new.status == .ahead else { continue }
            finished.insert(r.id)
            if waited { post("\(r.app.name) is up to date", new.app.displayVersion == r.app.displayVersion ? new.note ?? "" : "Updated from \(r.app.displayVersion) to \(new.app.displayVersion).") }
        }
    }

    /// A macOS notification, unless the user turned them off or is looking at the app.
    func post(_ title: String, _ body: String) {
        guard UserDefaults.standard.object(forKey: "notify") as? Bool ?? true, !NSApp.isActive else { return }
        let c = UNMutableNotificationContent(); c.title = title; c.body = body
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { ok, _ in
            if ok { UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil)) }
        }
    }
    func notifyBrew(_ list: [BrewPackage]) {
        let keys = list.map { "brew/\($0.id)|\($0.newest)" }
        guard !keys.allSatisfy(saved.notified.contains) else { return }
        saved.notified.formUnion(keys)
        post(list.count == 1 ? "1 Homebrew package can be updated" : "\(list.count) Homebrew packages can be updated", list.prefix(6).map(\.name).joined(separator: ", "))
    }

    private func notify() {
        let fresh = outdated.filter { $0.release?.shared != true && !saved.notified.contains($0.updateKey) }
        guard !fresh.isEmpty else { return }
        saved.notified.formUnion(fresh.map(\.updateKey))
        post(fresh.count == 1 ? "Update available" : "\(fresh.count) updates available",
             fresh.prefix(4).map { "\($0.app.name) \($0.release?.version ?? "")" }.joined(separator: ", "))
    }

    // MARK: Updating

    func update(_ r: ScanResult) {
        guard let rel = r.release, tasks[r.id] == nil else { return }
        switch rel.method {
        case .openURL(let s): if let u = URL(string: s) { NSWorkspace.shared.open(u); watch(r) }
        case .openApp: openToUpdate(r)
        case .download where obstacle(r) != nil: openToUpdate(r)
        case .download:
            if let w = r.warning, !confirm("Update \(r.app.name) to version \(rel.version)?", w, ok: "Update") { return }
            if !Installer.runningCopies(of: r.app).isEmpty,
               !confirm("Quit \(r.app.name) to update it?", "\(r.app.name) is open. It will be asked to quit once the new version is downloaded and checked, then opened again.", ok: "Quit and Update") { return }
            begin(r)
        }
    }

    func updateAll() {
        let list = outdated.filter { isAutomatic($0) && !$0.isMajor && updating[$0.id] == nil }
        let left = outdated.count - list.count
        guard !list.isEmpty else { message = "The remaining updates need your attention one by one."; return }
        let open = list.filter { !Installer.runningCopies(of: $0.app).isEmpty }.map(\.app.name)
        var text = list.map { "\($0.app.name) \($0.app.displayVersion) → \($0.release?.version ?? "")" }.joined(separator: "\n")
        if !open.isEmpty { text += "\n\nThese will be asked to quit and will reopen: \(open.joined(separator: ", "))." }
        if left > 0 { text += "\n\n\(left) more will be left for you: big version jumps, which may cost money, and apps updated elsewhere." }
        guard confirm("Update \(list.count) app\(list.count == 1 ? "" : "s")?", text, ok: "Update") else { return }
        Task {
            // Once macOS has refused one app, the others show Open App too and need no message each.
            for r in list where obstacle(r) == nil { begin(r); await tasks[r.id]?.value }
        }
    }

    private func begin(_ r: ScanResult) {
        guard let rel = r.release else { return }
        updating[r.id] = .downloading(0); waiting[r.id] = nil
        tasks[r.id] = Task {
            do {
                let done = try await Installer.update(r) { step in Task { @MainActor in if Store.shared.updating[r.id] != nil { Store.shared.updating[r.id] = step } } }
                await rescan(r)
                // Still the old version: Apple's Installer has taken over. A message would only cover it.
                if let now = saved.results.first(where: { $0.id == r.id }), hasUpdate(now), now.release?.version == rel.version { watch(now) } else { message = done; finished.insert(r.id) }
            } catch let b as ReplacingBlocked {
                updating[r.id] = nil; tasks[r.id] = nil
                explain(b, r)
                return
            } catch {
                if !Task.isCancelled { message = "\(r.app.name): \(error.localizedDescription)" }
            }
            updating[r.id] = nil; tasks[r.id] = nil
        }
    }
    func cancel(_ r: ScanResult) { tasks[r.id]?.cancel() }

    func confirm(_ title: String, _ text: String, ok: String) -> Bool {
        let a = NSAlert(); a.messageText = title; a.informativeText = text
        a.addButton(withTitle: ok); a.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        return a.runModal() == .alertFirstButtonReturn
    }

    // MARK: Shared version list

    private var shared = SharedVersions()
    /// Checked whenever Settings opens; the switches can't be turned on while the server is away.
    @Published private(set) var sharedOnline: Bool? // nil until the first answer
    func checkShared() async { sharedOnline = await SharedVersions.isOnline() }
    var receives: Bool { UserDefaults.standard.bool(forKey: "sharedReceive") }
    var sends: Bool { UserDefaults.standard.bool(forKey: "sharedSend") && saved.standing?.banned != true }
    var toShare: [SharedVersions.Item] { SharedVersions.shareable(visible) }

    func setReceives(_ on: Bool) {
        if on, !confirm("Use versions shared by other users?", "This information comes from other people, not from the developers, so it can be wrong or out of date. Shared versions are marked in orange, are never installed for you and never send a notification.\n\nIf one is wrong, right-click the app and report it as early access, beta or can't be found.", ok: "Turn On") { return }
        UserDefaults.standard.set(on, forKey: "sharedReceive"); objectWillChange.send(); scan()
    }
    func setSends(_ on: Bool) {
        if on, !confirm("Share your app versions?", "Only final versions may be shared. If you send beta or early access versions as final 3 times, you will be permanently banned from sending any data.\n\nIf you test beta software, leave this off or ignore those apps first.\n\nOnly the name, identifier and version of apps without an official source are sent, with a random key. No name, email or files.", ok: "I Understand, Turn On") { return }
        UserDefaults.standard.set(on, forKey: "sharedSend"); objectWillChange.send()
        if on { Task { await sendShared() } }
    }
    private func loadShared() async {
        guard receives else { shared = .init(); return }
        if let s = try? await SharedVersions.download() { shared = s }
    }
    private func key() async throws -> String {
        if let k = saved.sharedKey { return k }
        let k = try await SharedVersions.register(); saved.sharedKey = k; return k
    }
    private func sendShared() async {
        guard sends, !toShare.isEmpty else { return }
        do { let k = try await key(); saved.standing = try await SharedVersions.send(toShare, key: k) }
        catch {
            if let k = saved.sharedKey, let s = try? await SharedVersions.standing(key: k) { saved.standing = s }
            if saved.standing?.banned == true { message = SharedVersions.bannedMessage }
        }
    }
    func report(_ r: ScanResult, _ p: SharedVersions.Problem) {
        guard let v = r.release?.version, r.release?.shared == true else { return }
        Task {
            do {
                try await SharedVersions.flag(app: r.app.bundleID, version: v, p, key: try await key())
                ignoreUpdate(r)
                message = "Thank you. \(r.app.name) \(v) was reported as “\(p.title.lowercased())” and is now hidden for you."
            } catch { message = error.localizedDescription }
        }
    }
    func deleteShared() {
        guard let k = saved.sharedKey, confirm("Delete everything you shared?", "Your reported versions are removed from the shared list and sharing is turned off. Strikes stay.", ok: "Delete") else { return }
        Task {
            do { try await SharedVersions.deleteMine(key: k); UserDefaults.standard.set(false, forKey: "sharedSend"); objectWillChange.send(); message = "Everything you shared was deleted." }
            catch { message = error.localizedDescription }
        }
    }

    // MARK: Ignoring

    func ignoreApp(_ r: ScanResult) { saved.ignoredApps.insert(r.app.path) }
    func ignoreUpdate(_ r: ScanResult) { saved.ignoredUpdates.insert(r.updateKey) }
    func isLocked(_ r: ScanResult) -> Bool { Edition.isLocked(r.app, choices: saved.editionChoices ?? [:]) }
    func setLocked(_ r: ScanResult, _ on: Bool) {
        saved.editionChoices = (saved.editionChoices ?? [:]).merging([r.app.bundleID: on]) { $1 }
        Task { await rescan(r) }
    }
    func restoreApp(_ path: String) { saved.ignoredApps.remove(path) }
    func restoreUpdate(_ key: String) { saved.ignoredUpdates.remove(key) }

    private func persist() { try? JSONEncoder().encode(saved).write(to: file, options: .atomic) }
}
