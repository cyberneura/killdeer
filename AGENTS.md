# Killdeer

A macOS menu bar app (AppKit status item and SwiftUI dashboard) and CLI that watch the CPU and find runaway processes. Swift Package Manager, no Xcode project. See README.md for usage and DESIGN.md for design decisions.

## Layout

- `Sources/KilldeerCore`: everything testable without a screen (sampling, detection, the arithmetic behind each menu bar picture). Tests live in `Tests/KilldeerCoreTests`.
- `Sources/KilldeerApp`: the menu bar app, AppKit windows, SwiftUI views, and CLI agent chat.
- `Sources/KilldeerCLI`: the `killdeer` command.

## Commands

`.j-menu.yaml` has an entry for each of these (type `j`).

```shell
swift build
swift test
swift run killdeer-app --interval 2   # debug run; Ctrl-C to quit
scripts/make-app.sh                   # dist/Killdeer.app (universal, unsigned)
scripts/local-deploy.sh               # signed and notarized build into /Applications
```

## Things the code does not tell you

- A debug run (`swift run killdeer-app`) is a bare executable, not an .app. Notifications and Start at Login are skipped there, so check them with `scripts/make-app.sh`.
- A debug run and the installed app share the user defaults domain `com.cyberneura.killdeer`. Changing the menu bar style in one changes it in the other. Both are processes named `killdeer-app`, so quit the installed one first or there are two items in the menu bar.
- The status item uses a popover on primary click and builds a fresh numeric menu on secondary click. Process scans run only while the dashboard is visible. System history continues in the background.
- The dashboard shortcut (⌘⌥⇧K by default) opens the dashboard in its own window, not the popover, because a menu bar manager can move the status item off screen. Process scans run while either is open.
- Internet and LAN rates come from `nettop -m route`, run at most every 5 seconds and only while something shown needs them. Network totals come from the routing socket's interface counters, which macOS cuts to 32 bits for third-party apps, so they wrap every 4 GiB.
- Other users' processes (root daemons, WindowServer) are read through `/bin/ps`, because `proc_pidinfo` refuses them. Their CPU time is in 10 ms steps and approximate, so they are never runaways. Terminate is offered only where `kill(2)` would allow it (`ProcessSnapshot.canTerminate`). `kernel_task` is not listed at all.
- `ProcessSnapshot.executablePath` is the path as exec was given it (`KERN_PROCARGS2`): it can be relative or go through a symlink, so it does not reliably name the bundle a process runs from. `imagePath` (`proc_pidpath`) is absolute and resolved. Anything that leads to terminating a process, such as orphan helper detection, reads `imagePath`.
- To check orphan cleanup against real processes, build a fake bundle in the scratchpad (`Fake.app/Contents/Frameworks/Fake Helper.app/Contents/MacOS/Fake Helper`, a tiny C program that sleeps), start the helper with `--type=renderer` from a parent you then kill, and run `killdeer clean-orphans --app fake`. Never test it against real apps with `--yes`.
- The agent protocol bundle comes from `vendor/beckwell-ai-chat`. After changing the pin or bridge, run `scripts/update-beckwell-engine.sh` and commit the generated file.
- The menu bar item may be hidden by a menu bar manager, so a screenshot can miss it. To check a `MeterArt` change, render `MeterArt.image(for:)` offscreen at 8–10× instead: copy every file of `Sources/KilldeerCore` plus `MeterArt.swift` and `KilldeerBird.swift` into a scratch directory, delete the `import KilldeerCore` lines, and compile them with `swiftc` together with a small `main.swift` that builds a `MeterFrame` and writes the image to a PNG. The Settings window can be checked the same way, with every file of `Sources/KilldeerApp` but `KilldeerApp.swift` and an `NSHostingView` of `SettingsView` drawn through `cacheDisplay`.

## Releasing

Merging a change to `VERSION` into main releases it: the Release workflow builds, signs, notarizes and publishes any version not yet released. Bump the minor version for a feature and the patch version for a fix, in the same pull request.
