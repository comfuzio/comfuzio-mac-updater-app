// Comfuzio's Mac Updater. Copyright (C) 2026 comfuzio
// SPDX-License-Identifier: GPL-3.0-only

import SwiftUI
import UpdaterCore

@MainActor
final class CleanupModel: ObservableObject {
    static let shared = CleanupModel()
    enum Work { case looking, cleaning }
    @Published private(set) var items: [CleanupItem]?
    @Published var ticked: Set<String> = []
    @Published private(set) var work: Work?
    @Published private(set) var result: String?

    var chosen: [CleanupItem] { (items ?? []).filter { ticked.contains($0.id) && $0.openApps.isEmpty } }
    static func size(_ b: Int64) -> String { b.formatted(.byteCount(style: .file)) }

    func look() {
        guard work == nil else { return }
        result = nil
        Task { await reload() }
    }
    private func reload() async {
        work = .looking; defer { work = nil }
        let open = Cleanup.openApps()
        async let brew = Cleanup.findHomebrew()
        let folders = await Task.detached {
            Cleanup.find(installed: AppFinder.find().map { .init(id: $0.bundleID, name: $0.name) }, open: open)
        }.value
        let all = (folders + [await brew].compactMap { $0 }).sorted { $0.bytes > $1.bytes }
        items = all
        ticked = Set(all.filter { $0.suggested && $0.openApps.isEmpty }.map(\.id))
    }

    func clean() {
        let list = chosen
        guard work == nil, !list.isEmpty else { return }
        let total = Self.size(list.reduce(0) { $0 + $1.bytes })
        guard Store.shared.confirm("Clean \(list.count) \(list.count == 1 ? "item" : "items") (about \(total))?",
            list.map(\.name).joined(separator: ", ") + "\n\nThe files are deleted for good, not moved to the Trash. Apps create them again when needed, so they may start slower the first time.", ok: "Clean") else { return }
        work = .cleaning; result = nil
        Task {
            var freed: Int64 = 0, problems: [String] = []
            for i in list {
                do {
                    switch i.kind {
                    case .homebrew(let tool): freed += try await Cleanup.cleanHomebrew(tool)
                    case .folder(let u):
                        // An app may have been opened since the list was made.
                        let open = Cleanup.openApps()
                        let left = try await Task.detached { () -> Int64? in
                            Cleanup.isInUse(u, open: open) ? nil : try Cleanup.empty(u)
                        }.value
                        if let left { freed += left } else { problems.append("\(i.name) was skipped because its app is open.") }
                    }
                } catch { problems.append("\(i.name): \(error.localizedDescription)") }
            }
            await reload()
            result = (["Freed \(Self.size(freed))."] + problems).joined(separator: " ")
        }
    }
}

struct CleanupView: View {
    @ObservedObject var model = CleanupModel.shared
    var body: some View {
        VStack(spacing: 10) {
            if let items = model.items, !items.isEmpty {
                List(items) { i in
                    let busy = !i.openApps.isEmpty
                    HStack {
                        Toggle(i.name, isOn: Binding(get: { !busy && model.ticked.contains(i.id) }, set: { if $0 { model.ticked.insert(i.id) } else { model.ticked.remove(i.id) } }))
                            .labelsHidden().disabled(busy)
                        VStack(alignment: .leading) {
                            Text(i.name).fontWeight(.medium)
                            Text(busy ? "Quit \(i.openApps.joined(separator: ", ")) first, then look again" : i.note).font(.caption).foregroundStyle(busy ? .orange : .secondary)
                        }
                        Spacer()
                        Text(CleanupModel.size(i.bytes)).monospacedDigit().foregroundStyle(.secondary)
                    }
                    .contextMenu { if case .folder(let u) = i.kind { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([u]) } } }
                }.disabled(model.work != nil)
            } else {
                Spacer()
                Label(model.work == nil ? (model.items == nil ? "Look for cache files that can be cleaned" : "Nothing to clean") : "Looking for cache files…", systemImage: "sparkles").foregroundStyle(.secondary)
                Spacer()
            }
            HStack {
                if model.work != nil { ProgressView().controlSize(.small) }
                Text(model.work == .cleaning ? "Cleaning…" : model.result ?? "Nothing is deleted until you confirm.").font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button(model.items == nil ? "Look for Caches" : "Look Again") { model.look() }.disabled(model.work != nil)
                Button("Clean Selected (\(CleanupModel.size(model.chosen.reduce(0) { $0 + $1.bytes })))…") { model.clean() }
                    .disabled(model.work != nil || model.chosen.isEmpty)
            }
        }.padding(12)
    }
}
