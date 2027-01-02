// Comfuzio's Mac Updater. Copyright (C) 2026 comfuzio
// SPDX-License-Identifier: GPL-3.0-only

import CryptoKit
import XCTest
@testable import UpdaterCore

final class CoreTests: XCTestCase {
    func app(_ short: String, _ build: String = "", name: String = "Demo", id: String = "com.demo.app") -> InstalledApp {
        InstalledApp(path: "/Applications/\(name).app", name: name, bundleID: id, shortVersion: short, build: build)
    }

    func testOrdering() {
        func c(_ a: String, _ b: String) -> ComparisonResult? { Version.compare(Version(a), Version(b)) }
        XCTAssertEqual(c("1.9", "1.10"), .orderedAscending)
        XCTAssertEqual(c("26.3", "26.3.0"), .orderedSame)
        XCTAssertEqual(c("v1.2", "1.2"), .orderedSame)
        XCTAssertEqual(c("1.02", "1.2"), .orderedSame)
        XCTAssertEqual(c("3624198.2610060731", "4113832.2612181414"), .orderedAscending)
        XCTAssertEqual(c("99999999999999999999998", "99999999999999999999999"), .orderedAscending)
        XCTAssertNil(c("150.101.1", "150-105c"))
    }

    func testPreReleasesAreRejected() {
        let bad: [(String, String?, String?, String?)] = [
            ("33.1.0", "33.1.0", "beta", nil),                                     // OBS
            ("33.1.0", nil, nil, "https://cdn.example.com/obs-studio-33.1.0-beta1-macos-apple.dmg"),
            ("7.0.0", nil, nil, "https://vpn.example.com/macos/7.0.0-beta.3/ProtonVPN.dmg"),
            ("163.0b7", nil, nil, nil), ("2.0-rc.1", nil, nil, nil), ("2.0rc1", nil, nil, nil),
            ("1.4.0-pre2", nil, nil, nil), ("4.0", "4.0 Release Candidate", nil, nil),
            ("1.0", nil, "nightly", nil), ("1.0", nil, "internal-ring", nil),
        ]
        for (v, t, c, u) in bad {
            XCTAssertNotNil(StabilityPolicy.rejection(version: v, title: t, channel: c, urls: [u]), "\(v) \(t ?? "") \(c ?? "") \(u ?? "")")
        }
    }

    func testStableReleasesAreAccepted() {
        let good: [(String, String?, String)] = [
            ("33.0.3", nil, "https://cdn.example.com/obs-studio-33.0.3-macos-apple.dmg"),
            ("0.0.429", "stable", "https://stable.example.net/distro/app/stable/osx/Discord.dmg"),
            ("1.2", nil, "https://beta.example.com/files/App-1.2.zip"),
            ("5.0", nil, "https://example.com/developer/arm64/App.dmg"),
            ("3.2.1", nil, "https://example.com/Alphabet-3.2.1.zip"),
        ]
        for (v, c, u) in good { XCTAssertNil(StabilityPolicy.rejection(version: v, channel: c, urls: [u]), v) }
        XCTAssertNil(StabilityPolicy.rejection(version: "2.0", title: "Dev Tools 2.0", appName: "Dev Tools"))
    }

    func testSparkleSkipsBetaAndDeltas() {
        let xml = """
        <?xml version="1.0"?><rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel><title>X</title>
        <item><title>33.1.0</title><sparkle:channel>beta</sparkle:channel><sparkle:version>400</sparkle:version><sparkle:shortVersionString>33.1.0</sparkle:shortVersionString><enclosure url="https://e.com/a.dmg"/></item>
        <item><title>33.0.2</title><enclosure url="https://e.com/old.dmg" sparkle:version="200" sparkle:shortVersionString="33.0.2"/></item>
        <item><title>33.0.3</title><enclosure url="https://e.com/ok.dmg" sparkle:version="300" sparkle:shortVersionString="33.0.3"/>
          <sparkle:deltas><enclosure url="https://e.com/x.delta" sparkle:version="999"/></sparkle:deltas></item>
        <item><title>99</title><sparkle:minimumSystemVersion>99.0</sparkle:minimumSystemVersion><enclosure url="https://e.com/f.dmg" sparkle:version="900"/></item>
        </channel></rss>
        """
        let (best, skipped) = SparkleFeed.newestStable(SparkleFeed.parse(Data(xml.utf8)), appName: "OBS")
        XCTAssertEqual(best?.short, "33.0.3"); XCTAssertEqual(best?.url, "https://e.com/ok.dmg"); XCTAssertEqual(skipped.count, 1)
    }

    func testCatalogueFormats() {
        XCTAssertEqual(Judge.compare(app: app("4.103.0", "249122"), catalogue: "4.103.0,249122"), .upToDate)
        XCTAssertEqual(Judge.compare(app: app("16.118.1", "16.118.26121929"), catalogue: "16.118.26121929"), .upToDate)
        XCTAssertEqual(Judge.compare(app: app("16.118.1", "16.118.26121929"), catalogue: "16.118.26121439"), .ahead)
        XCTAssertEqual(Judge.compare(app: app("27.1.0", "58756"), catalogue: "27.1.0-58756"), .upToDate)
        XCTAssertEqual(Judge.compare(app: app("1.115.0", "1.115.0"), catalogue: "1.115.0.426,4e960a1d"), .upToDate)
        XCTAssertEqual(Judge.compare(app: app("7.3.0 (93366)", "7.3.0.93366"), catalogue: "7.3.0.93366"), .upToDate)
        XCTAssertEqual(Judge.compare(app: app("26.3"), catalogue: "26.3.1"), .update)
        XCTAssertEqual(Judge.compare(app: app("0.0.427"), catalogue: "0.0.429"), .update)
        XCTAssertEqual(Judge.compare(app: app("0.139.0"), catalogue: "20.3.3"), .unsure)
        XCTAssertEqual(Judge.compare(app: app("150.101.1"), catalogue: "150-105c"), .unsure)
    }

    func testCatalogueMatching() throws {
        let json = """
        [{"token":"copilot-money","name":["Copilot"],"version":"7.1","url":"https://e.com/c.zip","artifacts":[{"app":["Copilot.app"]},{"zap":[{"trash":["~/Library/Caches/com.copilot.production"]}]}]},
         {"token":"demo@beta","name":["Demo"],"version":"9.0","url":"https://e.com/d.zip","artifacts":[{"app":["Demo.app"]}]},
         {"token":"demo","name":["Demo"],"version":"2.0","url":"https://e.com/d.zip","artifacts":[{"app":["Demo.app"]},{"uninstall":[{"quit":"com.demo.app"}]}]}]
        """
        let c = try Catalogue.parse(Data(json.utf8))
        XCTAssertNil(c.match(app("1", name: "Copilot", id: "com.microsoft.m365copilot")))
        XCTAssertEqual(c.match(app("1"))?.token, "demo")
    }

    func testVNCViewerIsOfferedItsSuccessorWithAWarning() throws {
        let json = """
        [{"token":"realvnc-connect-viewer","name":["RealVNC Connect Viewer"],"version":"8.7.0","url":"https://e.com/v.pkg","artifacts":[{"pkg":["v.pkg"]},
          {"uninstall":[{"quit":"com.realvnc.rvncconnect"}]},{"zap":[{"trash":["~/Library/Preferences/com.realvnc.vncviewer.plist"]}]}]}]
        """
        let c = try Catalogue.parse(Data(json.utf8)), vnc = app("7.15.1", name: "VNC Viewer", id: "com.realvnc.vncviewer")
        XCTAssertFalse(Edition.isLocked(vnc, choices: [:]))
        let r = try XCTUnwrap(c.check(vnc))
        XCTAssertEqual(r.status, .update)
        XCTAssertEqual(r.release?.version, "8.7.0")
        XCTAssertTrue(r.isMajor, "must stay out of Update All")
        XCTAssertTrue(Successor.apply(r, installed: { _ in false }).note?.contains("sign in") == true)
        XCTAssertEqual(Successor.apply(r, installed: { _ in true }).status, .upToDate)
        // Someone on a paid version 7 plan can still choose to stay there.
        let held = Successor.apply(Edition.apply(r), installed: { _ in false })
        XCTAssertEqual(held.status, .held)
        XCTAssertNil(held.warning)
        // A newer version 8 is an ordinary update, and being named only in a cleanup list still proves nothing.
        XCTAssertNil(try XCTUnwrap(c.check(app("8.6.0", name: "VNC Viewer", id: "com.realvnc.vncviewer"))).warning)
        XCTAssertNil(try Catalogue.parse(Data(json.replacingOccurrences(of: "com.realvnc.vncviewer", with: "com.other.old").utf8)).match(app("1.0", name: "Old", id: "com.other.old")))
    }

    func testDifferentDeveloperIsRefused() async throws {
        let signal = URL(fileURLWithPath: "/Applications/Signal.app")
        guard FileManager.default.fileExists(atPath: signal.path) else { throw XCTSkip("needs a signed app") }
        do { try await Installer.checkApp(signal, replacing: app("1.0"), team: "AAAAAAAAAA"); XCTFail("accepted") }
        catch { XCTAssertTrue(error.localizedDescription.contains("different developer"), error.localizedDescription) }
    }

    func testWebexUsesItsOwnNewerCopy() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        for v in ["46.9.0.1", "46.12.0.36362"] {
            let c = root.appendingPathComponent("Webexteams_upgrades_arm/\(v)_x/Webex.app/Contents")
            try FileManager.default.createDirectory(at: c, withIntermediateDirectories: true)
            let plist = ["CFBundleIdentifier": Webex.bundleID, "CFBundleShortVersionString": v, "CFBundleVersion": "1"]
            try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: c.appendingPathComponent("Info.plist"))
        }
        let base = app("46.10.0.36042", name: "Webex", id: Webex.bundleID)
        XCTAssertEqual(Webex.inUse(base, folder: root).shortVersion, "46.12.0.36362")
        XCTAssertEqual(Webex.inUse(base, folder: root.appendingPathComponent("none")).shortVersion, "46.10.0.36042")
    }

    func testPaidAppsStayOnTheirEdition() {
        let cam = app("2024.1.12", "127921", name: "Camtasia 2024", id: "com.techsmith.camtasia2024")
        func offer(_ v: String) -> ScanResult {
            ScanResult(app: cam, status: Judge.compare(app: cam, catalogue: v),
                       release: Release(version: v, source: "test", method: .openApp))
        }
        XCTAssertEqual(offer("2027.0.3").status, .update)
        XCTAssertEqual(Edition.apply(offer("2027.0.3")).status, .held)
        XCTAssertEqual(Edition.apply(offer("2025.0.0")).status, .held)
        XCTAssertEqual(Edition.apply(offer("2024.1.13")).status, .update)
        XCTAssertEqual(Edition.apply(offer("2024.1.12")).status, .upToDate)
        XCTAssertTrue(Edition.isLocked(cam, choices: [:]))
        XCTAssertFalse(Edition.isLocked(cam, choices: [cam.bundleID: false]))
        XCTAssertTrue(Edition.isLocked(app("1.0"), choices: ["com.demo.app": true]))
        XCTAssertFalse(Edition.isLocked(app("1.0"), choices: [:]))
    }

    func testFeedStillOffersFixesForAnOwnedEdition() {
        let xml = """
        <?xml version="1.0"?><rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel>
        <item><title>2027</title><enclosure url="https://e.com/27.dmg" sparkle:version="300" sparkle:shortVersionString="2027.0.3"/></item>
        <item><title>2024</title><enclosure url="https://e.com/24.dmg" sparkle:version="200" sparkle:shortVersionString="2024.1.13"/></item></channel></rss>
        """
        let items = SparkleFeed.parse(Data(xml.utf8))
        XCTAssertEqual(SparkleFeed.newestStable(items, appName: "Camtasia", edition: "2024.1.12").0?.short, "2024.1.13")
        XCTAssertEqual(SparkleFeed.newestStable(items, appName: "Camtasia").0?.short, "2027.0.3")
    }

    func testWebRecipes() throws {
        XCTAssertEqual(Recipes.web.count, 8, "recipes.json did not load")
        let fz = try XCTUnwrap(Recipes.web["org.filezilla-project.filezilla"])
        let news = "<title>FileZilla Server 9.9.9 released</title><title>FileZilla Client 3.73.0-rc1 released</title><title>FileZilla Client 3.72.1 released</title><title>FileZilla Client 3.9.0 released</title>"
        XCTAssertEqual(fz.newest(in: news, appName: "FileZilla").0, "3.72.1")
        XCTAssertEqual(fz.newest(in: news, appName: "FileZilla").1.count, 1)
        XCTAssertEqual(Parsec.build(in: Data(#"{"so_name":"parsecd-150-105c.dylib"}"#.utf8)), "150-105c")
    }

    func testOldSavedDataStillLoads() throws {
        var r = ScanResult(app: app("1.0"), status: .upToDate)
        r.locked = nil
        var j = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(r)) as? [String: Any])
        j["locked"] = nil
        XCTAssertNoThrow(try JSONDecoder().decode(ScanResult.self, from: JSONSerialization.data(withJSONObject: j)))
    }

    func testZeroTierUsesItsPackageVersion() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: dir) }
        try PropertyListSerialization.data(fromPropertyList: ["PackageVersion": "1.16.2"], format: .xml, options: 0).write(to: dir.appendingPathComponent("com.zerotier.pkg.ZeroTierOne.plist"))
        XCTAssertEqual(Receipt.inUse(app("1.16.1", id: "com.zerotier.ZeroTier-UI"), folder: dir).shortVersion, "1.16.2")
        XCTAssertEqual(Receipt.inUse(app("1.17.0", id: "com.zerotier.ZeroTier-UI"), folder: dir).shortVersion, "1.17.0")
        XCTAssertEqual(Receipt.inUse(app("1.0"), folder: dir).shortVersion, "1.0")
    }

    func testInstallRecordSettlesAForgottenVersion() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), id = "com.demo.streamer"
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: dir) }
        let old = InstalledApp(path: "/Applications/Demo Streamer.app", name: "Demo Streamer", bundleID: id, shortVersion: "1.34.25", build: "1.34.25")
        func record(_ version: String, _ place: String) throws {
            try PropertyListSerialization.data(fromPropertyList: ["PackageVersion": version, "InstallPrefixPath": place], format: .binary, options: 0).write(to: dir.appendingPathComponent(id + ".plist"))
        }
        func check(_ newest: String) -> ScanResult {
            Receipt.apply(ScanResult(app: old, status: .update, release: Release(version: newest, source: "t", method: .openApp)), folder: dir)
        }
        XCTAssertEqual(check("1.34.26").status, .update, "no record")
        try record("1.34.26", "Applications/Demo Streamer.app")
        XCTAssertEqual(check("1.34.26").status, .upToDate)
        XCTAssertEqual(check("1.34.26").app.shortVersion, "1.34.26")
        XCTAssertEqual(check("1.34.27").status, .update, "the next update must still show")
        try record("1.34.26", "Applications")
        XCTAssertEqual(check("1.34.26").status, .upToDate)
        try record("1.34.26", "Applications/Another.app")
        XCTAssertEqual(check("1.34.26").status, .update, "a copy elsewhere doesn't count")
        try record("2026.1", "Applications/Demo Streamer.app")
        XCTAssertEqual(check("1.34.26").status, .update, "another numbering doesn't count")
    }

    func testVoicemodLauncherIsNotMistakenForTheApp() throws {
        let id = "net.voicemod.desktop", home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        let c = home.appendingPathComponent(try XCTUnwrap(Recipes.launchers[id])).appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: c, withIntermediateDirectories: true)
        let plist = ["CFBundleIdentifier": id, "CFBundleShortVersionString": "3.17.83", "CFBundleVersion": "3.17.83.121802"]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: c.appendingPathComponent("Info.plist"))
        let launcher = app("1.6.24", "1.6.24.", name: "Voicemod", id: id), real = Launcher.inUse(launcher, home: home)
        XCTAssertEqual(real.shortVersion, "3.17.83"); XCTAssertEqual(real.path, launcher.path)
        XCTAssertEqual(Judge.compare(app: real, catalogue: "3.17.83"), .upToDate)
        // Even when an update exists, the launcher is opened, never replaced.
        let offer = ScanResult(app: real, status: .update, release: Release(version: "3.18.0", source: "test", method: .download(url: "https://e.com/v.zip", checksum: nil, edSignature: nil)))
        XCTAssertEqual(Launcher.apply(offer).release?.method, .openApp)
        XCTAssertEqual(Launcher.inUse(app("2.0"), home: home).shortVersion, "2.0")
    }

    func testOfficeFollowsMicrosoftAutoUpdate() throws {
        func item(_ v: String, _ shown: String, _ os: String) -> [String: Any] {
            ["Update Version": v, "Title": "Microsoft Word Update \(shown) (1)", "Minimum OS": os]
        }
        let list = [item("16.114.26102720", "16.114", "14.0"), item("16.118.26121929", "16.118.1", "15.0"), item("16.200.27010101", "16.200", "99.0")]
        let data = try PropertyListSerialization.data(fromPropertyList: list, format: .xml, options: 0)
        let new = try XCTUnwrap(MicrosoftAutoUpdate.newest(in: data, appName: "Microsoft Word", os: Version("27.3")))
        XCTAssertEqual(new, .init(full: "16.118.26121929", shown: "16.118.1"))
        XCTAssertEqual(MicrosoftAutoUpdate.newest(in: data, appName: "Microsoft Word", os: Version("14.5"))?.shown, "16.114")

        let word = "com.microsoft.Word"
        let same = MicrosoftAutoUpdate.result(app("16.118.1", "16.118.26121929", id: word), new)
        XCTAssertEqual(same.status, .upToDate); XCTAssertEqual(same.sameVersionShownOnce().release?.version, "16.118.1")
        let old = MicrosoftAutoUpdate.apply(MicrosoftAutoUpdate.result(app("16.115", "16.115.26112915", id: word), new), installed: true)
        XCTAssertEqual(old.status, .update); XCTAssertEqual(old.sameVersionShownOnce().release?.version, "16.118.1")
        guard case .openURL(let u)? = old.release?.method else { return XCTFail("Office must be handed to AutoUpdate") }
        XCTAssertEqual(URL(string: u)?.path, MicrosoftAutoUpdate.appPath)
    }

    func testLinphoneVersionIsReadFromItsProgram() throws {
        let marker = try XCTUnwrap(Recipes.embedded["com.belledonnecommunications.linphone"])
        func read(_ v: String) -> String? { EmbeddedVersion.find(in: Data("Assistant\u{0}6.6.5\u{0}Noto\u{0}\(v)\u{0}help\u{0}version\u{0}Start".utf8), before: marker) }
        XCTAssertEqual(read("6.0.0-CallEdition"), "6.0.0")
        XCTAssertEqual(read("6.2.6"), "6.2.6")
        XCTAssertEqual(read("6.3.0-beta"), "6.3.0-beta")
        XCTAssertNil(read("not a version"))
        XCTAssertNil(EmbeddedVersion.find(in: Data("6.6.5\u{0}".utf8), before: marker))
        XCTAssertEqual(Judge.compare(app: app("6.0.0", ""), catalogue: "6.2.6"), .update)
        let feed = "6.2.6\thttps://download.linphone.org/releases/macosx/app/Linphone-6.2.6-mac.dmg\n", w = try XCTUnwrap(Recipes.web["com.belledonnecommunications.linphone"])
        XCTAssertEqual(w.newest(in: feed, appName: "Linphone").0, "6.2.6")
        XCTAssertEqual(w.matches(try XCTUnwrap(w.download), in: feed), ["https://download.linphone.org/releases/macosx/app/Linphone-6.2.6-mac.dmg"])
    }

    func testAutoCADStaysOnItsEdition() {
        let cad = app("25.0.100.437", "25.0.100.437", name: "AutoCAD 2025", id: "com.autodesk.AutoCAD2025")
        XCTAssertTrue(Edition.isLocked(cad, choices: [:]))
        XCTAssertEqual(Edition.label(cad), "2025")
        XCTAssertEqual(Edition.label(app("27.1.0", name: "Parallels Desktop")), "27")
        XCTAssertEqual(Edition.apply(ScanResult(app: cad, status: .unknown)).status, .held)
        for v in ["26.0.1", "2026.1", "2027.0"] {
            XCTAssertEqual(Edition.apply(ScanResult(app: cad, status: .update, release: Release(version: v, source: "test", method: .openApp))).status, .held)
        }
    }

    func testEpicUsesItsOwnStableList() throws {
        let w = try XCTUnwrap(Recipes.web["com.epicgames.eglv2"])
        XCTAssertEqual(w.newest(in: #"{"version":"0.139.0+g4a988bb","mode":"encouraged"}"#, appName: "Epic Games Launcher").0, "0.139.0")
        XCTAssertNil(w.newest(in: #"{"version":"0.140.0-beta.1+g1"}"#, appName: "Epic Games Launcher").0)
        XCTAssertEqual(w.opensApp, true)
    }

    func testSharedVersionsOnlyFillGaps() {
        let zoiper = app("5.6.16", "5.6.16", name: "Zoiper5", id: "com.securax.zoiper5")
        let gap = ScanResult(app: zoiper, status: .unknown)
        func shared(_ v: String...) -> SharedVersions { .init(apps: [zoiper.bundleID: v.map { .init(version: $0, reports: 3) }]) }
        let got = shared("5.6.17", "5.7.0-beta", "5.6.9").fill(gap, locked: false)
        XCTAssertEqual(got.status, .update); XCTAssertEqual(got.release?.version, "5.6.17"); XCTAssertEqual(got.release?.shared, true)
        XCTAssertEqual(got.release?.method, .openApp, "shared versions are never installed automatically")
        XCTAssertEqual(shared("5.6.16").fill(gap, locked: false).status, .upToDate)
        XCTAssertEqual(shared("6.0").fill(gap, locked: true).status, .unknown, "a paid app stays on its edition")
        XCTAssertEqual(SharedVersions().fill(gap, locked: false), gap)
        let official = ScanResult(app: zoiper, status: .upToDate, release: Release(version: "5.6.16", source: "official", method: .openApp))
        XCTAssertEqual(shared("9.0").fill(official, locked: false), official, "official sources win")
    }

    func testOnlyGapsWithoutBetaSignsAreShared() {
        let known = ScanResult(app: app("1.0", id: "a.known"), status: .upToDate, release: Release(version: "1.0", source: "x", method: .openApp))
        let list = [known, ScanResult(app: app("2.0", id: "a.gap"), status: .unknown), ScanResult(app: app("2.0b3", id: "a.beta"), status: .unknown),
                    ScanResult(app: app("2.0", name: "Demo Nightly", id: "a.nightly"), status: .unknown), ScanResult(app: app("", id: "a.blank"), status: .unknown),
                    ScanResult(app: app("3.0", id: "a.ahead"), status: .ahead), ScanResult(app: app("6.1", id: Steam.bundleID), status: .unknown),
                    ScanResult(app: app("1.6.24", id: "net.voicemod.desktop"), status: .unknown)]
        XCTAssertEqual(SharedVersions.shareable(list).map(\.app), ["a.gap"])
    }

    /// Runs against a local test server when SHARED_TEST_SERVER is set.
    func testSharedServerEndToEnd() async throws {
        guard let url = ProcessInfo.processInfo.environment["SHARED_TEST_SERVER"] else { throw XCTSkip("no local test server") }
        UserDefaults.standard.set(url, forKey: "sharedServer"); defer { UserDefaults.standard.removeObject(forKey: "sharedServer") }
        let id = "com.demo.gap\(Int(Date().timeIntervalSince1970))"
        let item = SharedVersions.Item(app: id, version: "2.0", name: "Demo")
        let online = await SharedVersions.isOnline(); XCTAssertTrue(online)
        var keys: [String] = []; for _ in 0..<5 { keys.append(try await SharedVersions.register()) }
        for k in keys.prefix(3) { let s = try await SharedVersions.send([item], key: k); XCTAssertEqual(s.strikes, 0) }
        _ = try await URLSession.shared.data(from: URL(string: url + "/test/age")!)
        let mine = ScanResult(app: app("1.0", id: id), status: .unknown)
        var list = try await SharedVersions.download()
        XCTAssertEqual(list.fill(mine, locked: false).release?.version, "2.0")
        for (k, p) in zip(keys.suffix(2), [SharedVersions.Problem.beta, .missing]) { try await SharedVersions.flag(app: item.app, version: item.version, p, key: k) }
        list = try await SharedVersions.download()
        XCTAssertEqual(list.fill(mine, locked: false).status, .unknown)
        let s = try await SharedVersions.standing(key: keys[0]); XCTAssertFalse(s.banned)
        try await SharedVersions.deleteMine(key: keys[0])
        for v in ["3.0", "4.0", "5.0"] {
            _ = try await SharedVersions.send([.init(app: item.app, version: v, name: "Demo")], key: keys[1])
            var q = URLRequest(url: URL(string: url + "/v1/admin/decide")!); q.httpMethod = "POST"
            q.setValue("Bearer local-test-admin-key-only", forHTTPHeaderField: "Authorization")
            q.httpBody = Data(#"{"app":"\#(id)","version":"\#(v)","verdict":"beta"}"#.utf8)
            _ = try await URLSession.shared.data(for: q)
        }
        do { _ = try await SharedVersions.send([item], key: keys[1]); XCTFail("a banned key could still send") }
        catch { XCTAssertEqual(error.localizedDescription, SharedVersions.bannedMessage) }
    }

    func testOnlySignedNewerReleasesOfThisAppAreAccepted() throws {
        let key = Curve25519.Signing.PrivateKey(), pub = key.publicKey.rawRepresentation.base64EncodedString(), sha = String(repeating: "ab", count: 32)
        func make(_ v: String, by k: Curve25519.Signing.PrivateKey) throws -> SelfUpdate.Manifest {
            .init(version: v, size: 1, sha256: sha, signature: try k.signature(for: Data("\(v)|\(sha)".utf8)).base64EncodedString())
        }
        let good = try make("1.1.0", by: key)
        XCTAssertTrue(SelfUpdate.isGenuine(good, key: pub))
        XCTAssertFalse(SelfUpdate.isGenuine(good), "only the real release key counts")
        XCTAssertFalse(SelfUpdate.isGenuine(try make("1.1.0", by: .init()), key: pub))
        var swapped = good; swapped.sha256 = String(repeating: "cd", count: 32); XCTAssertFalse(SelfUpdate.isGenuine(swapped, key: pub))
        var renamed = good; renamed.version = "9.0.0"; XCTAssertFalse(SelfUpdate.isGenuine(renamed, key: pub))
        XCTAssertTrue(SelfUpdate.isNewer(good, than: "1.0.0"))
        XCTAssertFalse(SelfUpdate.isNewer(good, than: "1.1.0")); XCTAssertFalse(SelfUpdate.isNewer(good, than: "1.2.0"))
        XCTAssertFalse(SelfUpdate.isNewer(try make("2.0.0-beta1", by: key), than: "1.0.0"))
    }

    /// Runs only with SELF_TEST_APP (an old copy) and SELF_TEST_SERVER (offering a changed zip under the real signature).
    func testTamperedDownloadIsRefused() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["SELF_TEST_APP"], let server = env["SELF_TEST_SERVER"] else { throw XCTSkip("needs a test copy and server") }
        UserDefaults.standard.set(server, forKey: "sharedServer"); defer { UserDefaults.standard.removeObject(forKey: "sharedServer") }
        let app = URL(fileURLWithPath: path), old = try XCTUnwrap(SelfUpdate.version(of: app))
        let offer = try await SelfUpdate.check(current: old), m = try XCTUnwrap(offer)
        do { try await SelfUpdate.install(m, at: app) { _ in }; XCTFail("a changed download was installed") } catch { print("REFUSED:", error.localizedDescription) }
        XCTAssertEqual(SelfUpdate.version(of: app), old)
    }

    func testSteamManifest() {
        XCTAssertEqual(Steam.version(in: "\"osx\"\n{\n\t\"version\"\t\t\"1797911173\"\n"), "1797911173")
    }

    func testElectronPicksRightFile() {
        let yml = "version: 8.4.1\nfiles:\n  - url: A-mac.zip\n    sha512: AAA==\n    size: 1\n  - url: A-arm64-mac.zip\n    sha512: BBB==\npath: A-mac.zip\nsha512: AAA==\n"
        XCTAssertEqual(Electron.fields(yml)["version"], "8.4.1")
        XCTAssertEqual(Electron.pick(Electron.files(yml))?.sha512, System.isARM ? "BBB==" : "AAA==")
    }

    func testTamperedDownloadIsRefused() throws {
        let f = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data("hello".utf8).write(to: f); defer { try? FileManager.default.removeItem(at: f) }
        XCTAssertNoThrow(try Installer.verify(f, checksum: .sha256("2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824"), edSignature: nil, key: nil))
        XCTAssertThrowsError(try Installer.verify(f, checksum: .sha256("00"), edSignature: nil, key: nil))
        XCTAssertThrowsError(try Installer.verify(f, checksum: nil, edSignature: Data(count: 64).base64EncodedString(), key: Data(count: 32).base64EncodedString()))
    }

    // MARK: Updates done elsewhere

    func testNoticesAnUpdateDoneElsewhere() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), app = root.appendingPathComponent("Demo.app")
        defer { try? FileManager.default.removeItem(at: root) }
        func install(_ v: String) throws {
            try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents"), withIntermediateDirectories: true)
            try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "com.demo.app", "CFBundleShortVersionString": v, "CFBundleVersion": "1"], format: .xml, options: 0)
                .write(to: app.appendingPathComponent("Contents/Info.plist"))
        }
        try install("1.0")
        let old = ScanResult(app: try XCTUnwrap(AppFinder.read(app)), status: .update, release: Release(version: "2.0", source: "test", method: .openURL("https://e.com")))
        XCTAssertFalse(Scanner.hasChanged(old))
        try FileManager.default.removeItem(at: app)
        XCTAssertFalse(Scanner.hasChanged(old), "half-way through an installation")
        try install("2.0")
        XCTAssertTrue(Scanner.hasChanged(old))
        let blind = ScanResult(app: try XCTUnwrap(Scanner.current(old)), status: .unknown)
        XCTAssertEqual(Scanner.settle(blind, after: old).status, .upToDate)
        try install("1.5")
        XCTAssertEqual(Scanner.settle(ScanResult(app: try XCTUnwrap(Scanner.current(old)), status: .unknown), after: old).status, .unknown)
    }

    func testGitHubFileForAppleChips() {
        XCTAssertEqual(GitHub.assetURL("io.netbird.client", repo: "netbirdio/netbird", tag: "v0.86.1", version: "0.86.1")?.absoluteString,
                       "https://github.com/netbirdio/netbird/releases/download/v0.86.1/netbird_0.86.1_darwin_arm64.pkg")
        XCTAssertNil(GitHub.assetURL("com.microsoft.powershell", repo: "PowerShell/PowerShell", tag: "v1", version: "1"))
        XCTAssertTrue(Recipes.assets.keys.allSatisfy { Recipes.repos[$0] != nil })
    }

    func testKnowsWhichAppsItCanReplace() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), u = root.appendingPathComponent("Demo.app")
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: u.path); try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: u.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        let plist = u.appendingPathComponent("Contents/Info.plist"), data = Data("unchanged".utf8)
        try data.write(to: plist)
        let demo = InstalledApp(path: u.path, name: "Demo", bundleID: "com.demo.app", shortVersion: "1", build: "1")
        XCTAssertNil(Replacing.attempt(demo))
        XCTAssertEqual(try Data(contentsOf: plist), data, "asking must not change the app")
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: u.path)
        XCTAssertEqual(Replacing.attempt(demo), .owner)
        XCTAssertFalse(Replacing.owns("/System"))
        XCTAssertFalse(Replacing.owns(u.path + "/missing"))
        func rel(_ url: String, _ package: Bool? = nil) -> Release { var r = Release(version: "1", source: "t", method: .download(url: url, checksum: nil, edSignature: nil)); r.package = package; return r }
        XCTAssertTrue(rel("https://e.com/a.pkg?x=1").isPackage)
        XCTAssertTrue(rel("https://e.com/a.dmg", true).isPackage)
        XCTAssertFalse(rel("https://e.com/a.dmg").isPackage)
    }

    // MARK: Homebrew

    func testHomebrewUpgradesOnlyWhatItMay() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let tool = root.appendingPathComponent("brew"), log = root.appendingPathComponent("log")
        try #"""
        #!/bin/sh
        echo "$HOMEBREW_NO_AUTOREMOVE $*" >> "$(dirname "$0")/log"
        case "$*" in
        "outdated --json=v2") echo '{"formulae":[{"name":"gh","installed_versions":["2.0","2.1"],"current_version":"2.2","pinned":false},{"name":"node","installed_versions":["25"],"current_version":"26","pinned":true}],"casks":[{"name":"snagit","installed_versions":["2025.1"],"current_version":"2026.0"},{"name":"zerotier-one","installed_versions":["1"],"current_version":"2"},{"name":"tabby","installed_versions":["1"],"current_version":"2"},{"name":"bad","installed_versions":["1"],"current_version":"2"},{"name":"quiet","installed_versions":["1"],"current_version":"2"},{"name":"mystery","installed_versions":["1"],"current_version":"2"}]}';;
        info*) echo '{"casks":[{"token":"snagit","artifacts":[{"app":["Snagit.app"]}]},{"token":"zerotier-one","artifacts":[{"uninstall":[{"launchctl":"x"}]},{"pkg":["Z.pkg"]}]},{"token":"tabby","artifacts":[{"app":["Tabby.app"]},{"zap":[{"delete":"/x"}]}]},{"token":"bad","artifacts":[{"app":["Bad.app"]}]},{"token":"quiet","artifacts":[{"app":["Quiet.app"]}]}]}';;
        "upgrade --cask bad") echo "Error: it broke" >&2; exit 1;;
        "services list --json") echo '[{"name":"gh","status":"started","user":"ME"},{"name":"same","status":"started","user":"ME"},{"name":"off","status":"none","user":null},{"name":"admin","status":"started","user":"root"}]' | sed "s/ME/$(id -un)/g";;
        "list --versions --formula gh same") if grep -q "upgrade --formula" "$(dirname "$0")/log"; then echo "gh 2.1 2.2"; else echo "gh 2.1"; fi; echo "same 1.0";;
        upgrade*) echo "==> Upgrading"; head -c 300000 /dev/zero | tr '\0' x >&2;;
        cleanup*) echo "==> This operation has freed approximately 2MB of disk space.";;
        esac
        """#.write(to: tool, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
        let brew = Homebrew(tool: tool.path), quiet = app("1", name: "Quiet", id: "com.quiet.app")
        let list = try await brew.outdated(refresh: true, apps: [app("2025.1", name: "Snagit", id: "com.TechSmith.Snagit"), quiet], choices: [:], ignored: [quiet.path])
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: list.map { ($0.name, $0.skip) }),
                       ["gh": nil, "node": .pinned, "snagit": .paid, "zerotier-one": .password, "tabby": nil, "bad": nil, "quiet": .ignored, "mystery": .password])
        XCTAssertEqual(list[0].installed, "2.1")
        let r = await brew.upgrade(list) { _ in }
        XCTAssertEqual(r.freed, 2_097_152)
        XCTAssertEqual(r.problems, ["bad: Homebrew: it broke"])
        XCTAssertEqual(r.restarted, ["gh"])
        let ran = try String(contentsOf: log, encoding: .utf8).split(separator: "\n").map(String.init)
        XCTAssertEqual(ran.first, "1 update")
        XCTAssertEqual(ran.filter { $0.contains("upgrade") }, ["1 upgrade --formula gh", "1 upgrade --cask tabby", "1 upgrade --cask bad"])
        XCTAssertEqual(ran.filter { $0.contains("restart") }, ["1 services restart gh"])
        XCTAssertEqual(ran.last, "1 cleanup --prune=all -s")
    }

    // MARK: Cleanup

    func testCleanupFindsAndEmptiesOnlyCaches() throws {
        let fm = FileManager.default, home = fm.temporaryDirectory.appendingPathComponent("cleanup-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: home) }
        func put(_ path: String) throws -> URL {
            let f = home.appendingPathComponent(path)
            try fm.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(repeating: 7, count: 2_000_000).write(to: f); return f
        }
        let c = "Library/Caches/"
        let demo = try put(c + "com.demo.app/a/b.bin"), apple = try put(c + "com.apple.Safari/x"), jet = try put(c + "JetBrains/IDEA/LocalHistory/x")
        let google = try put(c + "Google/Chrome/x"), odd = try put(c + "Oddity/x"), npm = try put(".npm/_cacache/x"), outside = try put("Documents/keep.bin")
        try fm.createSymbolicLink(at: demo.deletingLastPathComponent().appendingPathComponent("link"), withDestinationURL: outside.deletingLastPathComponent())
        try fm.createSymbolicLink(at: home.appendingPathComponent(c + "linked"), withDestinationURL: outside.deletingLastPathComponent())

        let chrome = Cleanup.App(id: "com.google.Chrome", name: "Google Chrome")
        let items = Cleanup.find(home: home, installed: [.init(id: "com.demo.app", name: "Demo"), chrome], open: [chrome])
        let by = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0) })
        XCTAssertEqual(Set(by.keys), ["Demo", "Google", "Oddity", "npm downloads"])
        XCTAssertEqual(by["Google"]?.openApps, ["Google Chrome"])
        XCTAssertEqual(by["Demo"]?.openApps, [])
        XCTAssertEqual(by.values.filter(\.suggested).map(\.name).sorted(), ["Demo", "Google"])

        let folder = home.appendingPathComponent(c + "com.demo.app")
        XCTAssertGreaterThanOrEqual(try Cleanup.empty(folder, home: home), 2_000_000)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: folder.path), [])
        for f in [apple, jet, google, odd, npm, outside] { XCTAssertTrue(fm.fileExists(atPath: f.path)) }

        for bad in ["Documents", c + "com.apple.Safari", c + "JetBrains", c + "linked", "Library/Caches", c + "../Caches", c + "Google/Chrome", ".npm", c + "../../Documents"] {
            XCTAssertThrowsError(try Cleanup.empty(home.appendingPathComponent(bad), home: home), bad)
        }
        XCTAssertTrue(fm.fileExists(atPath: outside.path))
    }

    func testCleanupReadsHomebrewSizes() {
        XCTAssertEqual(Cleanup.freed("==> This operation would free approximately 42.5MB of disk space."), 44_564_480)
        XCTAssertEqual(Cleanup.freed("==> This operation has freed approximately 1GB of disk space."), 1_073_741_824)
        XCTAssertNil(Cleanup.freed("Nothing to do"))
    }
}
