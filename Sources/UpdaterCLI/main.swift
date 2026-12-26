// Comfuzio's Mac Updater. Copyright (C) 2026 comfuzio
// SPDX-License-Identifier: GPL-3.0-only

import Foundation
import UpdaterCore

// updater-cli                       scan and print
// updater-cli --update <App.app>    update one app in place
setvbuf(stdout, nil, _IOLBF, 0)
let args = Array(CommandLine.arguments.dropFirst())
if args.first == "--update", args.count == 2 {
    guard let app = AppFinder.read(URL(fileURLWithPath: args[1])) else { print("Not an app"); exit(1) }
    await Scanner.scan([app]) { r in
        print("\(app.name) \(app.displayVersion) → \(r.release?.version ?? "?") [\(r.status.rawValue)]")
        guard r.status == .update else { return }
        do { print(try await Installer.update(r) { print("  \($0.label)") }) } catch { print("FAILED: \(error.localizedDescription)"); exit(1) }
    }
} else {
    let folders = args.isEmpty ? AppFinder.defaultFolders : args.map { URL(fileURLWithPath: $0) }
    actor Box { var all: [ScanResult] = []; func add(_ r: ScanResult) { all.append(r) } }
    let box = Box(), start = Date()
    await Scanner.scan(AppFinder.find(in: folders)) { await box.add($0) }
    let order: [Status] = [.update, .held, .ahead, .unsure, .unknown, .upToDate]
    let all = await box.all.sorted { (order.firstIndex(of: $0.status)!, $0.app.name) < (order.firstIndex(of: $1.status)!, $1.app.name) }
    for r in all {
        print("\(r.status.rawValue)\t\(r.app.name)\t\(r.app.displayVersion)\t\(r.release?.version ?? "-")\t\(r.release?.source ?? "-")\t\(r.note ?? "")\(r.skipped.isEmpty ? "" : "  skipped: " + r.skipped.prefix(2).joined(separator: "; "))")
    }
    print("\(all.count) apps in \(Int(Date().timeIntervalSince(start)))s")
}
