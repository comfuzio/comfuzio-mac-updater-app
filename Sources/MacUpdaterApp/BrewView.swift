// Comfuzio's Mac Updater. Copyright (C) 2026 comfuzio
// SPDX-License-Identifier: GPL-3.0-only

import SwiftUI
import UpdaterCore

@MainActor
final class BrewModel: ObservableObject {
    static let shared = BrewModel()
    enum Work { case checking, upgrading }
    @Published private(set) var packages: [BrewPackage]?
    @Published private(set) var work: Work?
    @Published private(set) var line = ""
    @Published private(set) var result: String?

    var upgradable: [BrewPackage] { (packages ?? []).filter { $0.skip == nil } }

    /// "brew update" and the list of what is outdated. Nothing is upgraded.
    func check(notify: Bool = false) async {
        guard work == nil, let brew = Homebrew.installed else { return }
        work = .checking; defer { work = nil }
        if !notify { result = nil }
        do {
            packages = try await list(brew, refresh: true)
            if notify, !upgradable.isEmpty { Store.shared.notifyBrew(upgradable) }
        } catch { result = error.localizedDescription }
    }
    private func list(_ brew: Homebrew, refresh: Bool) async throws -> [BrewPackage] {
        let s = Store.shared.saved
        let apps = await Task.detached { AppFinder.find() }.value
        return try await brew.outdated(refresh: refresh, apps: apps, choices: s.editionChoices ?? [:], ignored: s.ignoredApps)
    }

    func upgrade() {
        guard work == nil, let brew = Homebrew.installed, !upgradable.isEmpty else { return }
        let asked = upgradable
        var text = asked.prefix(15).map { "\($0.name) \($0.installed) → \($0.newest)" }.joined(separator: "\n")
        if asked.count > 15 { text += "\nand \(asked.count - 15) more" }
        text += "\n\nHomebrew may also update packages these need. Old versions and downloads are deleted afterwards."
        if asked.contains(where: { !$0.isCask }) { text += " Background services that get a new version are restarted if they are running." }
        if asked.contains(where: \.isCask) { text += " Open apps in this list may be closed, so save your work first." }
        guard Store.shared.confirm("Upgrade \(asked.count) Homebrew \(asked.count == 1 ? "package" : "packages")?", text, ok: "Upgrade and Clean Up") else { return }
        work = .upgrading; line = "Starting…"; result = nil
        Task {
            // Settings may have changed since the list was made, so paid and ignored apps are checked again.
            var todo: [BrewPackage] = [], out = Homebrew.Outcome()
            do {
                todo = try await list(brew, refresh: false).filter { p in p.skip == nil && asked.contains { $0.id == p.id && $0.newest == p.newest } }
                out = await brew.upgrade(todo) { l in
                    guard l.hasPrefix("==> ") else { return }
                    Task { @MainActor in BrewModel.shared.line = String(l.dropFirst(4)) }
                }
                packages = try await list(brew, refresh: false)
            } catch { out.problems.append(error.localizedDescription) }
            let left = Set((packages ?? []).map(\.id)), done = todo.filter { !left.contains($0.id) }.count
            result = (["Updated \(done) of \(asked.count).", out.restarted.isEmpty ? nil : "Restarted \(out.restarted.joined(separator: ", ")).", out.freed > 0 ? "Freed \(CleanupModel.size(out.freed))." : nil].compactMap { $0 } + out.problems).joined(separator: " ")
            work = nil
            Store.shared.post("Homebrew", "Updated \(done) of \(asked.count).")
            await Store.shared.noticeUpdates()
        }
    }
}

struct BrewView: View {
    @ObservedObject var model = BrewModel.shared

    private func why(_ s: BrewPackage.Skip) -> String {
        switch s {
        case .pinned: "Pinned in Homebrew, so it stays on this version"
        case .paid: "You're keeping this edition. The new one is a separate purchase."
        case .ignored: "You ignore this app"
        case .password: "May need your Mac password. Right-click to copy the Terminal command."
        }
    }

    var body: some View {
        VStack(spacing: 10) {
            if let list = model.packages, !list.isEmpty {
                List(list) { p in
                    HStack {
                        Image(systemName: p.isCask ? "macwindow" : "terminal").foregroundStyle(.secondary).frame(width: 22).accessibilityHidden(true)
                        VStack(alignment: .leading) {
                            Text(p.name).fontWeight(.medium)
                            Text(p.skip.map(why) ?? (p.isCask ? "App" : "Command line package")).font(.caption).foregroundStyle(p.skip == nil ? Color.secondary : .orange)
                        }
                        Spacer()
                        Text("\(p.installed) → \(p.newest)").monospacedDigit().foregroundStyle(p.skip == nil ? .primary : .secondary)
                    }
                    .contextMenu { Button("Copy Terminal Command") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(p.terminalCommand, forType: .string) } }
                }
            } else {
                Spacer()
                Label(model.packages != nil ? "Every Homebrew package is up to date" : model.work == nil ? "See which Homebrew packages can be updated" : "Checking Homebrew…",
                      systemImage: model.packages != nil ? "checkmark.circle" : "shippingbox").foregroundStyle(.secondary)
                Spacer()
            }
            HStack {
                if model.work != nil { ProgressView().controlSize(.small) }
                Text(model.work == .upgrading ? model.line : model.work == .checking ? "Checking Homebrew…" : model.result ?? "Checked with every scan. Nothing is upgraded until you confirm.")
                    .font(.callout).foregroundStyle(.secondary).lineLimit(3).textSelection(.enabled)
                Spacer()
                Button("Check Now") { Task { await model.check() } }.disabled(model.work != nil)
                Button("Upgrade and Clean Up (\(model.upgradable.count))…") { model.upgrade() }.disabled(model.work != nil || model.upgradable.isEmpty)
            }
        }.padding(12)
        .task { if model.packages == nil { await model.check() } }
    }
}
