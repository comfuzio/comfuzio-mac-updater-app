// Comfuzio's Mac Updater. Copyright (C) 2026 comfuzio
// SPDX-License-Identifier: GPL-3.0-only

import Foundation

struct UpdaterError: LocalizedError {
    let errorDescription: String?
    init(_ s: String) { errorDescription = s }
}

enum Net {
    static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 25
        c.httpAdditionalHeaders = ["User-Agent": "MacUpdateChecker/1.0 (macOS)"]
        return URLSession(configuration: c)
    }()

    static func https(_ s: String) -> URL? {
        guard var c = URLComponents(string: s.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        if c.scheme == "http" { c.scheme = "https" }
        return c.scheme == "https" ? c.url : nil
    }

    static func get(_ s: String) async throws -> (Data, HTTPURLResponse) {
        guard let url = https(s) else { throw UpdaterError("Not a secure address") }
        let (d, r) = try await session.data(from: url)
        guard let h = r as? HTTPURLResponse, h.statusCode == 200 else {
            throw UpdaterError("Server answered \((r as? HTTPURLResponse)?.statusCode ?? 0)")
        }
        return (d, h)
    }
}

enum System {
    static let isARM: Bool = {
        var v: Int32 = 0, size = MemoryLayout<Int32>.size
        return sysctlbyname("hw.optional.arm64", &v, &size, nil, 0) == 0 && v == 1
    }()
    static let os = ProcessInfo.processInfo.operatingSystemVersion
    static let osVersion = Version("\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)")
    static let darwin: Version = {
        var u = utsname(); uname(&u)
        return Version(withUnsafeBytes(of: &u.release) { String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self) })
    }()
    static func satisfies(minimum: String?, _ actual: Version = osVersion) -> Bool {
        guard let minimum, !minimum.isEmpty else { return true }
        return Version.compare(actual, Version(minimum)) != .orderedAscending
    }
    /// Homebrew's name for this macOS, used to pick the right download.
    static var brewTag: String? {
        let names = [13: "ventura", 14: "sonoma", 15: "sequoia", 26: "tahoe", 27: "golden_gate"]
        return names[os.majorVersion].map { isARM ? "arm64_\($0)" : $0 }
    }
}
