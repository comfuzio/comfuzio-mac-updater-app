// Comfuzio's Mac Updater. Copyright (C) 2026 comfuzio
// SPDX-License-Identifier: GPL-3.0-only

import UpdaterCore
import SwiftUI

/// Lives in the menu bar. The Dock icon exists only while the window is open.
@MainActor
final class Delegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var window: NSWindow?

    func applicationDidFinishLaunching(_ n: Notification) {
        Store.shared.showWindow = { [weak self] in self?.show() }
        // Started by macOS at login: stay quietly in the menu bar.
        let atLogin = NSAppleEventManager.shared().currentAppleEvent?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
        if !atLogin { show() }
        Store.shared.start()
    }
    /// Opening the app again (Finder, Spotlight, Dock) brings the window back.
    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows: Bool) -> Bool { show(); return false }
    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { false }

    func show() {
        let w = window ?? makeWindow()
        window = w
        NSApp.setActivationPolicy(.regular)
        if w.isMiniaturized { w.deminiaturize(nil) }
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    func windowWillClose(_ n: Notification) {
        window = nil
        NSApp.setActivationPolicy(.accessory)
    }
    private func makeWindow() -> NSWindow {
        let w = NSWindow(contentViewController: NSHostingController(rootView: MainView()))
        w.title = "Comfuzio's Mac Updater"
        w.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        w.isReleasedWhenClosed = false
        w.setContentSize(NSSize(width: 960, height: 692))
        w.center()
        w.setFrameAutosaveName("main")
        w.delegate = self
        return w
    }
}

struct MainView: View {
    @ObservedObject var store = Store.shared
    var body: some View {
        VStack(spacing: 0) {
            if store.newer != nil { SelfUpdateBar().padding([.horizontal, .top], 12).padding(.bottom, 8) }
            TabView(selection: $store.tab) {
                AppsView().tabItem { Label("Apps", systemImage: "square.grid.2x2") }.tag(Store.Tab.apps)
                if Homebrew.installed != nil { BrewView().tabItem { Label("Homebrew", systemImage: "shippingbox") }.tag(Store.Tab.homebrew) }
                CleanupView().tabItem { Label("Cleanup", systemImage: "sparkles") }.tag(Store.Tab.cleanup)
                SettingsView().tabItem { Label("Settings", systemImage: "gearshape") }.tag(Store.Tab.settings)
            }
        }
        .frame(minWidth: 780, minHeight: 480)
        .alert("Comfuzio's Mac Updater", isPresented: Binding(get: { store.message != nil }, set: { if !$0 { store.message = nil } })) { Button("OK") {} } message: { Text(store.message ?? "") }
    }
}

@main
struct MacUpdaterApp: App {
    @NSApplicationDelegateAdaptor(Delegate.self) private var delegate
    @StateObject private var store = Store.shared
    @StateObject private var brew = BrewModel.shared
    private var count: Int { store.outdated.count + brew.upgradable.count }

    var body: some Scene {
        MenuBarExtra {
            MenuBarView()
        } label: {
            Image(systemName: count == 0 ? "checkmark.circle" : "arrow.down.circle")
            if count > 0 { Text("\(count)") }
        }.menuBarExtraStyle(.window)
        .commands {
            CommandGroup(after: .appInfo) { Button("Check for Updates…") { store.askSelf(alert: true) } }
        }
    }
}
