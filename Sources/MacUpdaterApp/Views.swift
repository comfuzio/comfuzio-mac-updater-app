// Comfuzio's Mac Updater. Copyright (C) 2026 comfuzio
// SPDX-License-Identifier: GPL-3.0-only

import ServiceManagement
import UpdaterCore
import SwiftUI

struct AppIcon: View {
    let path: String, size: CGFloat
    var body: some View { Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().frame(width: size, height: size) }
}

struct UpdateButton: View {
    @ObservedObject var store = Store.shared
    let r: ScanResult
    var title: String {
        if store.obstacle(r) != nil { return "Open App" }
        switch r.release?.method {
        case .openURL(let s)?: return s.hasPrefix("macappstore") ? "App Store" : s.hasPrefix("file:") ? "AutoUpdate" : "Get Update"
        case .openApp?: return "Open App"
        default: return "Update App"
        }
    }
    var body: some View {
        if let step = store.updating[r.id] {
            HStack(spacing: 6) {
                if case .downloading(let p) = step, p > 0 { ProgressView(value: p).help(step.label) }
                else { Text(step.label).font(.caption).foregroundStyle(.secondary); Spacer(minLength: 0) }
                Button { store.cancel(r) } label: { Image(systemName: "xmark") }.buttonStyle(.borderless).help("Cancel").accessibilityLabel("Cancel update")
            }
        } else if store.waiting[r.id] != nil {
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text("Waiting…").font(.caption).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Button { store.stopWaiting(r) } label: { Image(systemName: "xmark") }.buttonStyle(.borderless).help("Stop waiting").accessibilityLabel("Stop waiting for \(r.app.name)")
            }.help("Finish the update there. This list notices it by itself.")
        } else if store.finished.contains(r.id), !store.hasUpdate(r) {
            Label("Updated", systemImage: "checkmark").font(.caption).foregroundStyle(.green)
        } else if store.hasUpdate(r) {
            Button { store.update(r) } label: { Text(title).frame(maxWidth: .infinity) }.controlSize(.small)
                .help(store.obstacle(r) != nil ? "This app can't be replaced from here. Open it and update it from inside." : "")
        }
    }
}

/// Shown only while a newer version of this app exists.
struct SelfUpdateBar: View {
    @ObservedObject var store = Store.shared
    var body: some View {
        if let m = store.newer {
            HStack {
                Text("Version \(m.version) of Comfuzio's Mac Updater is ready.")
                Spacer()
                if let s = store.selfStep { ProgressView().controlSize(.small); Text(s.label).foregroundStyle(.secondary) }
                else { Button("Update and Reopen") { store.updateSelf() } }
            }.padding(10).background(.tint.opacity(0.15), in: RoundedRectangle(cornerRadius: 8))
        }
    }
}

/// The version, the check button and its answer.
struct SelfCheckRow: View {
    @ObservedObject var store = Store.shared
    var body: some View {
        HStack {
            Text(store.selfNote ?? "Version \(store.version)").foregroundStyle(.secondary)
            Spacer()
            if store.checkingSelf { ProgressView().controlSize(.small) }
            Button("Check for a New Version") { store.askSelf() }.disabled(store.checkingSelf || store.selfStep != nil)
        }
    }
}

struct AppsView: View {
    @ObservedObject var store = Store.shared
    @State private var onlyOutdated = false
    @AppStorage("filter") private var filter = Filter.all
    @State private var search = ""
    @State private var selection: ScanResult.ID?
    @State private var info: ScanResult?
    @State private var order = [KeyPathComparator(\ScanResult.app.name, comparator: .localizedStandard)]

    var rows: [ScanResult] {
        store.visible.filter { r in
            if onlyOutdated, !store.hasUpdate(r), store.updating[r.id] == nil, !store.finished.contains(r.id) { return false }
            switch filter {
            case .all: break
            case .noStore: if r.app.isAppStore { return false }
            case .auto: if !store.isAutomatic(r) { return false }
            case .unknown: if r.status != .unknown && r.status != .unsure { return false }
            }
            return search.isEmpty || r.app.name.localizedCaseInsensitiveContains(search)
        }.sorted(using: order)
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                Picker("Show", selection: $onlyOutdated) {
                    Text("All Apps").tag(false)
                    Text("Outdated Apps (\(store.outdated.count))").tag(true)
                }.pickerStyle(.segmented).labelsHidden().frame(maxWidth: 300)
                Picker("Filter", selection: $filter) { ForEach(Filter.allCases) { Text($0.rawValue).tag($0) } }.labelsHidden().frame(maxWidth: 230)
                Spacer(minLength: 0)
                TextField("Search", text: $search).textFieldStyle(.roundedBorder).frame(width: 180)
            }
            if store.needsPermission {
                HStack {
                    Label("macOS doesn't let this app replace other apps yet, so some have to be updated from inside.", systemImage: "lock").font(.callout)
                    Spacer()
                    Button("Allow…") { Store.openPermission() }.help("Opens System Settings › Privacy & Security › App Management")
                }.padding(8).background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
            }
            table
            if !store.outdated.isEmpty {
                Button { store.updateAll() } label: { Text("Update All…").frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent).disabled(!store.updating.isEmpty || store.scanning)
            }
            footer
        }
        .padding(16)
        .sheet(item: $info) { InfoView(r: $0) }
        .background {
            Group {
                Button("") { onlyOutdated = false }.keyboardShortcut("1")
                Button("") { onlyOutdated = true }.keyboardShortcut("2")
                Button("") { info = store.visible.first { $0.id == selection } }.keyboardShortcut("i")
            }.opacity(0).accessibilityHidden(true)
        }
    }

    private var table: some View {
        Table(rows, selection: $selection, sortOrder: $order) {
            TableColumn("Application", value: \.app.name, comparator: .localizedStandard) { r in
                HStack(spacing: 8) { AppIcon(path: r.app.path, size: 20); Text(r.app.name).fontWeight(.semibold).lineLimit(1) }
            }.width(min: 180, ideal: 260)
            TableColumn("Installed Version", value: \.app.displayVersion) { Text($0.app.displayVersion).lineLimit(1) }.width(min: 90, ideal: 150)
            TableColumn("Newest Stable", value: \.status.rawValue) { newest($0) }.width(min: 90, ideal: 150)
            TableColumn("Info") { r in
                Button { info = r } label: {
                    Image(systemName: "info.circle").foregroundStyle(store.hasUpdate(r) ? (r.isMajor ? Color.red : .blue) : .secondary)
                }.buttonStyle(.borderless).help(r.isMajor ? "Big version jump: read before updating" : "Details").accessibilityLabel("Details for \(r.app.name)")
            }.width(34)
            TableColumn("Update") { UpdateButton(r: $0) }.width(min: 110, ideal: 130)
        }
        .alternatingRowBackgrounds()
        .contextMenu(forSelectionType: ScanResult.ID.self) { ids in
            if let r = store.visible.first(where: { ids.contains($0.id) }) { menu(r) }
        } primaryAction: { ids in info = store.visible.first { ids.contains($0.id) } }
        .overlay {
            if rows.isEmpty {
                if store.scanning { ProgressView("Checking your apps…") }
                else if onlyOutdated && search.isEmpty { ContentUnavailableView("Every app is up to date", systemImage: "checkmark.circle") }
                else { ContentUnavailableView("No apps to show", systemImage: "magnifyingglass") }
            }
        }
    }

    @ViewBuilder private func newest(_ r: ScanResult) -> some View {
        switch r.status {
        case .update: Text(r.release?.version ?? "").foregroundStyle(!store.hasUpdate(r) ? Color.secondary : r.release?.shared == true ? Color.orange : Color.red).help(r.release?.shared == true ? r.note ?? "" : "")
        case .upToDate: Text(r.release?.version ?? "").foregroundStyle(r.release?.shared == true ? Color.secondary : Color.green)
        case .ahead: Text(r.app.displayVersion).foregroundStyle(.green).help("Your copy is newer than the newest stable version listed (\(r.release?.version ?? "")).")
        case .held: Text("Keeping \(Edition.label(r.app))").foregroundStyle(.secondary).help(r.note ?? "")
        case .unsure: Text("Can't tell").foregroundStyle(.secondary).help(r.note ?? "")
        case .unknown: Text("No info").foregroundStyle(.secondary).help(r.note ?? "")
        }
    }

    @ViewBuilder private func menu(_ r: ScanResult) -> some View {
        if store.hasUpdate(r) { Button(store.obstacle(r) != nil ? "Open App to Update It" : "Update") { store.update(r) }; Divider() }
        Button("Open") { NSWorkspace.shared.open(r.app.url) }
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([r.app.url]) }
        if let h = r.release?.homepage, let u = URL(string: h) { Button("Open Website") { NSWorkspace.shared.open(u) } }
        Button("Scan This App Again") { Task { await store.rescan(r) } }
        Divider()
        if store.hasUpdate(r) { Button("Ignore This Update") { store.ignoreUpdate(r) } }
        if r.release?.shared == true {
            Menu("Report Version \(r.release?.version ?? "") as") { ForEach(SharedVersions.Problem.allCases, id: \.self) { p in Button(p.title) { store.report(r, p) } } }
        }
        if case let major = Edition.label(r.app), !major.isEmpty {
            Toggle("Only Offer Version \(major) Updates", isOn: Binding(get: { store.isLocked(r) }, set: { store.setLocked(r, $0) }))
        }
        Button("Ignore This App") { store.ignoreApp(r) }
    }

    private var footer: some View {
        HStack {
            let blind = store.visible.filter { $0.status == .unknown || $0.status == .unsure }.count
            VStack(alignment: .leading, spacing: 2) {
                Text("\(store.visible.count) apps, \(store.outdated.count) with stable updates, \(blind) without reliable version info")
                if !store.saved.ignoredApps.isEmpty { Text("\(store.saved.ignoredApps.count) ignored (see Settings)") }
            }
            Spacer()
            if store.scanning { ProgressView(value: store.progress).frame(width: 90) }
            VStack(alignment: .trailing, spacing: 2) {
                Text("Last scan: \(store.saved.lastScan?.formatted(date: .abbreviated, time: .shortened) ?? "never")")
                if let n = store.nextScan { Text("Next scan: \(n.formatted(date: .abbreviated, time: .shortened))") }
            }
            Button { store.scan() } label: { Image(systemName: "arrow.clockwise") }.keyboardShortcut("r").disabled(store.scanning).help("Scan all apps again").accessibilityLabel("Scan again")
        }.font(.caption).foregroundStyle(.secondary)
    }
}

struct InfoView: View {
    @ObservedObject var store = Store.shared
    @Environment(\.dismiss) private var dismiss
    let r: ScanResult

    var verdict: String {
        switch r.status {
        case .update: return r.isMajor ? "Big version jump available. Check whether it needs a new licence before updating." : r.release?.shared == true ? "Other users report a newer version." : "A stable update is available."
        case .upToDate: return "Up to date."
        case .ahead: return "Your copy is newer than the newest stable version listed."
        case .held: return "You're keeping this edition. Newer ones are separate products."
        case .unsure: return "The versions can't be compared reliably, so you won't be alerted."
        case .unknown: return "No reliable version information."
        }
    }
    var notes: String? {
        guard let n = r.release?.notes else { return nil }
        var t = n.replacingOccurrences(of: "<(style|script)[^>]*>[\\s\\S]*?</\\1>", with: "", options: [.regularExpression, .caseInsensitive])
        t = t.replacingOccurrences(of: "<li[^>]*>", with: "• ", options: [.regularExpression, .caseInsensitive])
        t = t.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        for (a, b) in ["&amp;": "&", "&lt;": "<", "&gt;": ">", "&nbsp;": " ", "&#39;": "'", "&quot;": "\""] { t = t.replacingOccurrences(of: a, with: b) }
        t = t.replacingOccurrences(of: "\\n\\s*\\n+", with: "\n", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                AppIcon(path: r.app.path, size: 48)
                VStack(alignment: .leading) { Text(r.app.name).font(.title2.bold()); Text(verdict).foregroundStyle(r.isMajor ? .red : .secondary) }
            }
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                row("Installed", r.app.displayVersion + (r.app.build.isEmpty || r.app.build == r.app.displayVersion ? "" : " (\(r.app.build))"))
                if let rel = r.release { row("Newest stable", rel.version + (rel.build.map { $0 == rel.version ? "" : " (\($0))" } ?? "")); row("Source", rel.source) }
                if let n = r.note { row("Note", n) }
                if store.hasUpdate(r), let why = store.obstacle(r) { row("Updating", ReplacingBlocked(reason: why, name: r.app.name).localizedDescription) }
            }
            if case let major = Edition.label(r.app), !major.isEmpty {
                Toggle("Only offer version \(major) updates (for paid apps)", isOn: Binding(get: { store.isLocked(r) }, set: { store.setLocked(r, $0) }))
            }
            if r.release?.shared == true {
                Menu("Report this version") { ForEach(SharedVersions.Problem.allCases, id: \.self) { p in Button(p.title) { store.report(r, p); dismiss() } } }.fixedSize()
            }
            if !r.skipped.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Skipped because they are not stable").font(.headline)
                    ForEach(Array(r.skipped.prefix(5).enumerated()), id: \.offset) { Text($1).font(.callout).foregroundStyle(.secondary) }
                }
            }
            if let notes {
                Text("What's new").font(.headline)
                ScrollView { Text(notes).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }.frame(maxHeight: 220)
            }
            HStack {
                if let s = r.release?.notesURL ?? r.release?.homepage, let u = URL(string: s) { Link(r.release?.notesURL != nil ? "Release notes" : "Website", destination: u) }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
                if store.hasUpdate(r), store.updating[r.id] == nil { Button(store.obstacle(r) != nil ? "Open App" : "Update") { dismiss(); store.update(r) }.keyboardShortcut(.defaultAction) }
            }
        }.padding(20).frame(width: 500)
    }
    private func row(_ a: String, _ b: String) -> some View {
        GridRow(alignment: .top) { Text(a).foregroundStyle(.secondary); Text(b).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
    }
}

struct SettingsView: View {
    @ObservedObject var store = Store.shared
    @AppStorage("dailyScan") private var daily = true
    @AppStorage("notify") private var notify = true
    @State private var login = SMAppService.mainApp.status == .enabled

    var body: some View {
        Form {
            Section("General") {
                Toggle("Scan once a day", isOn: $daily)
                Toggle("Notify me about new stable updates", isOn: $notify)
                Toggle("Open at login", isOn: $login).onChange(of: login) { _, on in
                    do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
                    catch { store.message = "Login setting: \(error.localizedDescription)" }
                    login = SMAppService.mainApp.status == .enabled
                }
            }
            Section("Shared version list") {
                if store.sharedOnline == false { Text("Not available right now: the server isn't online.").foregroundStyle(.secondary) }
                Toggle(isOn: Binding(get: { store.receives }, set: { store.setReceives($0) })) {
                    Text("Receive versions from other users")
                    Text("Only used when no official source exists. It may contain wrong information.")
                }.disabled(store.sharedOnline != true && !store.receives)
                Toggle(isOn: Binding(get: { store.sends }, set: { store.setSends($0) })) {
                    Text("Send my app versions")
                    Text("Sending beta or early access software as final 3 times means a permanent ban from sending data.")
                }.disabled((store.sharedOnline != true && !store.sends) || store.saved.standing?.banned == true)
                if let s = store.saved.standing {
                    if s.banned { Text(SharedVersions.bannedMessage).foregroundStyle(.red) }
                    else if s.strikes > 0 { Text("You have \(s.strikes) of \(s.limit) strikes.").foregroundStyle(.orange) }
                }
                if store.sharedOnline == true {
                    DisclosureGroup("What would be sent (\(store.toShare.count))") {
                        ForEach(store.toShare, id: \.self) { i in LabeledContent(i.name, value: i.version) }
                        Text("Ignore an app to keep it out of this list.").foregroundStyle(.secondary)
                    }
                    if store.saved.sharedKey != nil { Button("Delete Everything I Shared…") { store.deleteShared() } }
                }
            }
            Section("Ignored apps") {
                if store.saved.ignoredApps.isEmpty { Text("None. Right-click an app to ignore it.").foregroundStyle(.secondary) }
                ForEach(store.saved.ignoredApps.sorted(), id: \.self) { p in
                    HStack { AppIcon(path: p, size: 18); Text(((p as NSString).lastPathComponent as NSString).deletingPathExtension); Spacer(); Button("Stop Ignoring") { store.restoreApp(p) } }
                }
            }
            Section("Ignored updates") {
                if store.saved.ignoredUpdates.isEmpty { Text("None.").foregroundStyle(.secondary) }
                ForEach(store.saved.ignoredUpdates.sorted(), id: \.self) { k in
                    HStack { Text(k.split(separator: "|").prefix(2).joined(separator: "  ")); Spacer(); Button("Stop Ignoring") { store.restoreUpdate(k) } }
                }
            }
            Section("About") {
                SelfCheckRow()
            }
        }.formStyle(.grouped).task { await store.checkShared() }
    }
}

struct MenuBarView: View {
    @ObservedObject var store = Store.shared
    @ObservedObject var brew = BrewModel.shared
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button("Open…") { store.showWindow() }
                Spacer(); Text("Comfuzio's Mac Updater").font(.headline); Spacer()
                Button { store.scan() } label: { Image(systemName: "arrow.clockwise") }.disabled(store.scanning).accessibilityLabel("Scan again")
                Button { NSApp.terminate(nil) } label: { Image(systemName: "power") }.help("Quit Comfuzio's Mac Updater").accessibilityLabel("Quit Comfuzio's Mac Updater")
            }.padding(12)
            Divider()
            if store.newer != nil { SelfUpdateBar().padding(8) }
            if store.outdated.isEmpty {
                Label(store.scanning ? "Checking your apps…" : "Every app is up to date", systemImage: store.scanning ? "hourglass" : "checkmark.circle.fill")
                    .foregroundStyle(.secondary).padding(30)
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(store.outdated) { r in
                            HStack {
                                AppIcon(path: r.app.path, size: 24)
                                Text(r.app.name).fontWeight(.semibold).lineLimit(1)
                                Spacer()
                                Text("\(r.app.displayVersion) → \(r.release?.version ?? "")").font(.callout).foregroundStyle(.secondary).lineLimit(1)
                                UpdateButton(r: r).frame(width: 105)
                            }.padding(.horizontal, 12).padding(.vertical, 6)
                        }
                    }
                }.frame(height: min(CGFloat(store.outdated.count) * 38, 340))
            }
            if !brew.upgradable.isEmpty || brew.work == .upgrading {
                Divider()
                HStack {
                    Image(systemName: "shippingbox").frame(width: 24)
                    Text(brew.work == .upgrading ? "Homebrew: \(brew.line)" : "Homebrew: \(brew.upgradable.count) \(brew.upgradable.count == 1 ? "package" : "packages") to update").lineLimit(1)
                    Spacer()
                    Button("Show") { store.tab = .homebrew; store.showWindow() }.controlSize(.small)
                }.padding(.horizontal, 12).padding(.vertical, 8)
            }
            Divider()
            Text("Last scan: \(store.saved.lastScan?.formatted(date: .abbreviated, time: .shortened) ?? "never")").font(.caption).foregroundStyle(.secondary).padding(8)
            Divider()
            SelfCheckRow().font(.callout).controlSize(.small).padding(.horizontal, 12).padding(.vertical, 8)
        }.frame(width: 460)
    }
}
