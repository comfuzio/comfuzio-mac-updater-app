# Comfuzio's Mac Updater

A free Mac app that checks your installed apps for updates and only ever reports **stable** releases: no betas, release candidates or nightly builds.

**Download:** https://updater.virtualmachine.gr (Mac with an Apple chip, macOS 14 or later)

- Official sources come first: the App Store, each app's own update feed, developers' pages and GitHub, plus Homebrew's public catalogue.
- Before replacing an app it checks that the new version is signed by the same developer and trusted by macOS. The old version goes to the Trash.
- Paid apps stay on the edition you own.
- After sending you to a website or an installer, it notices by itself when the update is done.
- Apps it can't replace get an Open App button, so you can update them from inside. To let it replace other apps, allow it in System Settings › Privacy & Security › App Management. macOS may ask again after each new version of the updater.
- The Homebrew tab runs `brew update`, `brew upgrade` and `brew cleanup` when you confirm. Paid editions, pinned packages and ignored apps are left alone. Running background services that get a new version are restarted.
- The Cleanup tab finds app caches and Homebrew leftovers. Nothing is deleted until you confirm.

## Privacy

The shared version list is optional, and both of its switches start off.

- **Sending off:** your list of apps is not sent to the updater's server.
- **Sending on:** the name, identifier and version of apps without an official source are sent, with a random key. Settings shows exactly which apps. See `Sources/UpdaterCore/Shared.swift`.
- Apple, GitHub, Homebrew and the developers see your IP address when their sources are checked, and may be able to tell which app is being looked up.

## Building

Needs Xcode's command line tools.

    swift test
    ./scripts/build-app.sh

The app appears in `dist/`. Tests that need a local test server or a particular installed app are skipped when it isn't there.

- `Sources/UpdaterCore`: finds apps, reads update sources, decides what is stable, installs updates, cleans caches
- `Sources/MacUpdaterApp`: the window, settings and menu bar panel
- `Sources/UpdaterCLI`: scans from the command line
- `Sources/UpdaterCore/recipes.json`: hand-made matches for apps that can't be recognised automatically

The server for the shared list is a separate program and is not part of this repository.

## License

Copyright (C) 2026 comfuzio. Licensed under the [GNU General Public License, version 3](LICENSE) only. There is no warranty.

If you distribute this app, changed or not, you must pass on the same license and offer the complete source code to the people you give it to.

Additional terms under section 7(c) and 7(e) of the license: modified versions must be clearly marked as different from the original, and the license gives no trademark rights to the name "Comfuzio's Mac Updater" or its icon. Please give your version its own name, icon, bundle identifier, signing key and server.
