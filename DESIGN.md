# Killdeer — Design Document

## Overview
A macOS menu bar app. It detects runaway processes (especially orphaned Chrome Helpers left behind by AI agents), warns about them, and makes them easy to Kill.

## Name
**Killdeer** — a North American bird. It is wary and known for "sounding the alarm", and its name contains `kill`.

## Owner
cyberneura

## Tech stack
- **Swift (SwiftUI MenuBarExtra + AppKit)** — macOS only; no need for cross-platform support. Reading temperatures and fan speeds needs the C / Objective-C APIs of IOKit / SMC / IOReport, which would mean more FFI under Tauri. Swift can call them directly with no FFI.
- **No Tauri** — it carries a WKWebView that idles at about 80 MB, temperature / fan readings would need FFI, and the app is macOS only, so the cross-platform advantage does not apply.
- **Deployment**: Developer ID + notarization (incompatible with the App Sandbox, so no Mac App Store)
- **Always running**: a Login Item through SMAppService

## MVP features (implemented first)
1. **Process monitoring**: detection by scoring every second (CPU threshold + extra points for orphaned processes; no single criterion decides on its own, to avoid false positives)
2. **Menu bar icon changes**: normal = the usual icon / warning = a colour change. A CPU use meter
   (an upright gauge in 10% steps) is always shown to the right of the bird. Colour expresses warnings and shape expresses load; the two meanings are never mixed.
   The gauge draws its frame even at 0%, so the status item does not change width right after launch.
   **The display style can be switched in the settings** (CYBERNEURA-DEV-1099, `MeterStyle`. From both
   Menu Bar Style in the menu and Settings…. Saved in UserDefaults as `meterStyle`):
   bird + gauge (default) / ring gauge (two concentric rings: the outer one is the 1st, the inner one the 2nd. Both start at 0% at seven o'clock and run clockwise to 100% at five o'clock) / flapping bird
   (still at 0, faster as the value rises. `FlapRate` sets the interval, capped at 12.5 fps) / per-core bars /
   core heatmap (tile shade = alpha. With 17 or more cores, neighbours are averaged down to at most 16. At the right-hand edge, a meter for the top parameter other than the CPU) /
   moon phase / weather (sun → cloud → rain → thunder) / coffee cup (liquid level = 1st, overflows at 100%. Steam = 2nd, or the 1st when the 2nd cannot be read) /
   history graph (the last 30 readings = 5 minutes at the default interval. A bar graph that stacks the top 2–4 parameters one row each. The row count is a setting.
   Template images are a single colour, and overlaid lines and areas are hard to tell apart, so each parameter gets its own row. With 2 rows each is 7 pt, in 7 steps of 1 pt;
   with 3 rows each is 5 pt and with 4 rows each is 4 pt. In 1 pt steps those would have only 5 and 4 levels and could not tell 60% memory from 80%, so
   they use 0.5 pt steps for 10 and 8 levels (1 px on Retina; on non-Retina, a 1 px line at half intensity). `LoadHistory` records all four on every poll
   regardless of the style, so the past is shown right after switching. A missing reading draws no bar and leaves a gap).
   **Which value is drawn where is decided by priority, not by style** (`MeterParameter` = CPU / temperature / memory / swap.
   The order is rearranged in Settings… and saved in UserDefaults as `meterParameterOrder`. The default is CPU → temperature → memory → swap.
   The history graph's row count is `historyGraphRows`, default 4).
   Each style takes as many parameters from the top as it can draw (`MeterStyle.slots`). The two per-core styles are pictures of the CPU of each core,
   so the order does not replace what they show. On a Mac with no temperature sensor, the temperature is skipped and the rest move up (decided at launch;
   a single failed reading does not reshuffle the assignment).
   Memory = Activity Monitor's "Memory Used" (app + wired + compressed, without the file cache) ÷ installed RAM.
   Swap = used ÷ **installed RAM** (not ÷ the total swap. On macOS the total is not a limit but the sum of the swap files that currently exist,
   and it grows as they fill, so a share of the total stays high whenever there is any swap and drops just when things get worse).
   The temperature scale is 30–100 °C for every style (`TemperatureMeter`).
   Apart from the per-core styles and the history graph, every style is drawn from the same 10-step level, and the rule that warnings are shown by colour (red) still holds.
   Drawing lives in `MeterArt` (app side, flipped context. Arcs are drawn as polylines of clock angles rather than with `addArc` —
   in a flipped context the clockwise direction of addArc is reversed), and the decision arithmetic lives in Core
   (`MeterStyle.swift`) where it is tested. Per-core values are the cumulative tick deltas of `host_processor_info`
3. **Two-stage Kill**: SIGTERM → grace period → SIGKILL (the process start time is also checked, to guard against PID reuse)
4. **Process details**: the process's role and arguments
5. **"Clean all orphaned Chrome" button**: the most used feature
6. **System status**: CPU use, temperature, memory and swap are always shown in the menu, one line each, in priority order.
   For values that appear in the picture, the line says which part of the picture it is (`CPU 12.3% — outer ring`, because an 18 pt picture has no room for labels).
   A value that could not be read keeps its line and shows `—` (lines appearing and disappearing would shift the items below). On a Mac with no temperature sensor
   the temperature line is not shown at all (decided at launch; it does not come and go while running).
   While the menu is open its contents are frozen, and changes are applied when it closes (`MenuContent`),
   because lines appearing or disappearing on a scan shift the items below and close any open submenu.
   The menu bar icon keeps updating while the menu is open.
   **System-wide warnings** (`SystemStrain`): even with no runaway process, when CPU use stays at 95% or more
   for 30 seconds (`PeggedCPUDetector`. Cleared below 85%. Each reading is an average over one polling interval,
   so the real elapsed time between samples is added up and the warning fires when it reaches 30 seconds. A missing reading restarts the count), and when `ProcessInfo.thermalState` is serious or higher
   (the stage at which Apple says performance starts to be affected; fair comes and goes during ordinary work, so it does not warn),
   the icon turns red, the menu shows one line, and a notification is sent once when it starts.
   The thermal state is received through `thermalStateDidChangeNotification` (so a state entered and left between polls is not missed).
   Killdeer does not make its own judgement from temperature thresholds — the OS is what knows whether it is throttling,
   and the temperature sensors are a private API that differs between models
7. **Open Activity Monitor**: the way out for when you want more detail
8. **Chrome instance list**: lists the running Chromium-based browsers one instance at a time, with the profile,
   user-data-dir, whether it is headless, the debugging port and what launched it.
   When AI agents automate browsers, several browsers of the same kind start up, and it becomes unclear which one an extension is
   connected to. The CLI shows every field; the menu shows a one-line summary
9. **List of heavy processes (Top Processes)**: not limited to Chrome and without going through runaway detection (the score),
   the menu shows the top 5 processes by CPU use (excluding those under 1%), each of which can be Killed with two presses.
   This answers "what is heavy?" before anything counts as a runaway. The CLI is `killdeer top`.
   Other users' processes (root daemons, WindowServer) are included in the list but not in runaway detection
   (they cannot be terminated, and since there is no telling when ps read them, their CPU % is approximate and could trigger false notifications).
   `proc_pidinfo` cannot read them, so the CPU time and RSS come from the setuid root `/bin/ps`
   (the path, parent, start time and user come from `proc_pidpath` and `kinfo_proc`, which can be read without privileges).
   A privileged helper would need administrator approval and a resident root process, which is too heavy for a monitoring tool, so none is used.
   The trade-off is that ps reports CPU time in 10 ms units, and each snapshot costs one ps run (about 0.1 CPU seconds).
   Kill is offered only for processes that the uid rules of `kill(2)` allow signalling (macOS also refuses some others; those show up as failures.
   Asking every process with `kill(pid, 0)` would show security software hundreds of signal checks per scan, so this is not done).
   Chrome instance and orphaned helper detection leave out other users' processes, whose arguments cannot be read, and do not use them when walking ancestors either.
   AI agent detection never counts another user's process as an agent, but does walk ancestors through them
   (a root child started with sudo by your own session counts towards that session).
   kernel_task does not appear in ps either, so it is not in the list.
   CPU % is divided, per process, by the actual interval between its two readings (the wait for ps shifts the one-second window)

10. **AI agent instance list (AI Agents)**: lists the running Claude Code / Codex sessions one at a time, with the working directory,
   what launched them, the processes under them, and their total CPU / memory. When 20 or more of the same agent
   run in parallel, it becomes unclear which session is slowing the machine down. The CLI is `killdeer agents`.
   The menu shows a one-line summary with the list of processes below it (by CPU, each line with a two-stage Kill)

## Next features
- Exclusion rules (ignore by process name or pattern)
- Kill history log
- Threshold settings UI (the Settings… window holds the display style, the parameter order and the history graph's row count)
- Forwarding to Slack

## Out of scope (design decisions)
- **Automatic Kill** — a high risk of breaking work through false positives
- **Fan speed** — Stats covers it; it would not set the app apart
- **Reading tab information** — it needs Accessibility (TCC), which suddenly makes things much harder
- **App Sandbox** — poorly compatible with reading temperatures / fan speeds

## Permissions
- Listing and killing the same user's processes: no special permission needed (no Full Disk Access / Accessibility)
- Reading temperatures: neither sudo nor an entitlement is needed. The sensors on the AppleVendor usage page are read through
  IOHIDEventSystemClient (a private API). It is not a public API, so there is a risk of differences between models and of future
  incompatibility. If it cannot be read, only the temperature disappears from the menu; the CPU use remains
- Global shortcut: uses Carbon's `RegisterEventHotKey`. A global `NSEvent`
  monitor needs the Accessibility permission, and it only watches, so the key is still passed to the frontmost app
- Network: interface totals come from the `NET_RT_IFLIST2` counters (no sudo). The fields are 64 bit, but
  apps other than the OS get values rounded to KiB and truncated to 32 bit, so they wrap at 4 GiB. A single wrap is undone from the delta,
  but only when the increase is under 2 GiB, so that an interface recreated under the same name (unplugging and replugging a USB adapter) is not
  mistaken for a wrap and reported as several GB/s.
  The internet / LAN breakdown comes from the per-route counters of `nettop -m route` (no sudo; the output format is undocumented)

## Technical notes
- **Splitting internet from LAN**: macOS counts bytes per route, and adds the traffic of a host route cloned per destination
  to the route it was cloned from as well. So the sum of the default route and the network routes through a gateway is
  internet, and the sum of the subnet routes with no gateway (directly attached to the link) is the local network (LAN). Traffic is not split by whether
  the destination address is private: a private address beyond a gateway is not LAN.
  The default route of a tunnel (utun etc.) is not counted, because that would count both the contents of the VPN and the encrypted
  traffic that passes through the physical interface. Deltas are taken per key, and only keys that went backwards (routes recreated by a Wi-Fi reconnect)
  are dropped. Subtracting totals from each other would let a reset cancel out the traffic of other routes
- **The cost of nettop**: one run of `nettop -m route` uses 0.08–0.4 CPU seconds (depending on the number of routes and the load).
  So that an app watching the CPU does not use the CPU itself, it runs at intervals of 5 seconds or more, and only while internet / LAN is displayed.
  Turning the display off and on again still leaves 5 seconds since the previous run
- **Identifying browsers**: by the `.app` bundle name in the executable path, not by the process name. Electron apps
  carry the same Chromium helpers, and judging by name would count an editor's helpers as Chrome.
  The executable path is the one the kernel recorded, read from `KERN_PROCARGS2`, not `argv[0]`
  (`argv[0]` is just a string passed by the parent and can be spoofed). The browser itself is told apart from its helpers by not living
  under `Frameworks/` (`chrome_crashpad_handler` has no `--type=`, so
  the arguments alone cannot distinguish it from the browser itself)
- **Attributing the crashpad handler**: Crashpad double-forks to place the handler directly under launchd, so
  walking up the parents never reaches the browser. Judging orphans by the ancestor walk alone would
  **always show one false orphan line for every running browser**. The handler is attributed by `--database=<dir>/Crashpad`, but that is not enough:
  a Chrome given `--user-data-dir` still writes crashes to the default directory, so
  it fails to match in exactly the original use case of telling disposable profiles apart. In that case the
  installation it was launched from (the `.app` bundle) decides. When several browsers are running from the same installation,
  the handler's owner cannot be determined, so it is put in no instance
  (rather than guessing one of them)
- **Detecting orphaned helpers** (the extra points in `scan` and `clean-orphans`): not limited to Chrome; every app is judged by the same rule.
  A helper is a process that is "an executable in `Contents/MacOS` of a nested `.app` inside the `Contents` of an outer `.app`, with a non-empty `--type=`".
  The path is the resolved one from `proc_pidpath` (so that a launch path containing symlinks or `.` does not change whether it is inside the nested bundle).
  The app's own executable and tools in `Resources` are never helpers, even with `--type=` in their arguments. `--type=` is the mark shared by Chromium and
  Electron; login items in nested bundles and crashpad handlers do not carry it (these are
  reparented under launchd while the app keeps running, so judging by the nested bundle alone would give false positives).
  If walking up the parents reaches launchd (or a parent not in the list) with nothing but helpers on the way, it is an orphan. If it meets even one process
  that is not a helper, it is considered connected, whichever app that process belongs to. The parent's path is not matched against the bundle
  because the kernel keeps the path exactly as it was passed to exec (an app started through a symlink or a relative path
  looks like a different bundle from the helper's absolute path; a parent whose arguments could not be read has an empty path). macOS always reparents a process whose parent died
  to launchd, so the helpers of a crashed second instance (such as Playwright's Chrome)
  are orphans even if the same app is running separately. If the walk is cut off by a loop or by going over 32 levels, the process is
  not an orphan. `clean-*` kills everything it detects, so anything uncertain is left alone. Known limitation: if an app
  deliberately keeps a nested helper (with `--type=`) running directly under launchd while the app is running,
  it is misjudged as an orphan (none was found in live scans of Chrome / VS Code / Orca / 1Password). `--type` is read the same way Chromium reads it
  (whitespace around each argument is trimmed before reading, the last occurrence wins, `-type` is the same, nothing after `--` is read). Executables outside a bundle are excluded (any CLI might take `--type=`).
  The crashpad handler goes into the orphan lines of `ChromeInspector` but is excluded here. `clean-chrome`
  narrows the cleanup to orphans of the browsers that `killdeer chrome` handles. The clean commands parse their arguments strictly; an unknown argument or a
  repeated `--app` stops with the usage text (because a typo that drops the filter would target every app)
- **The default profile**: when `--profile-directory` is absent, do not assume `Default`. Chromium
  reopens the last used profile, so `profile.last_used` in `Local State` is read
  (some browsers do not write this key, and only then does it fall back to `Default`)
- **The Claude in Chrome ID**: the key `bridgeDeviceId` in the `chrome.storage.local` of the extension (`fcoeoabgfenejglbffodgkkbkcdhcgfn`)
  is read directly from the LevelDB in `<profile>/Local Extension Settings/<extension ID>/`.
  The browser holds the LOCK, so a LevelDB library cannot be used, and to avoid adding a dependency the log / table / Snappy formats are
  read by our own code (`LevelDB.swift`). The MANIFEST is not read; the entry with the highest sequence number across all files is taken.
  Right after a compaction that drops deleted keys, an old value may be visible until the replaced old table is removed,
  but the next reread fixes it. The CRCs of log and table are verified, rejecting the tail of a log being written and corrupted values. Files are
  read one at a time with a size limit, keeping only the entries needed. When the file list cannot be read, that is distinguished from "not there" and the previous value is kept.
  The expected failures are corruption, a write in progress and replacement by compaction, and none of them can lead to a trap, a hang or unbounded allocation
  (limits per file, per block and per table, and non-blocking opens).
  There is still room for hostile files made by someone who can write to the profile to slow it down (a huge number of files, for example).
  That person can already do anything as this user, so that much is not defended against. All input is assumed to be broken and range-checked, with no path that traps. When it cannot be read,
  that line is simply not shown. It is not reread unless the file list (names, sizes, modification times) changes,
  and even that check happens once every 30 seconds. If a file disappears during a compaction and cannot be read, the previous ID is kept and it is reread on the next cycle
- **Identifying agents**: by the executable path the kernel recorded, not by the process name. The Claude Code
  installer makes `claude` a symbolic link to a file named after the version number, so the process name
  looks like `2.1.331` and cannot be found by name (the executable path still holds the link name `claude`). In the npm version
  node / bun is the executable, so it is identified by the script path in the arguments. Matching is case-sensitive:
  the desktop apps themselves are `Claude` / `Codex` and are not sessions. Claude Code builds its search tools into the same executable
  and switches between them by `argv[0]` (the shell's `grep` / `find` launch the same file under the names `ugrep` / `rg` / `bfs`), so
  a process whose `argv[0]` is neither `claude` nor the executable's file name is not counted as an agent and is shown as a process of that name
- **Grouping agents**: an agent process with no agent among its ancestors becomes a root, and all of its descendants
  are grouped under it. Nested agents (`codex exec` started from Claude Code) are included in the outer session — their load
  was caused by the outer session. Each process's owner is decided once from its parent's result, so there is no depth limit.
  A process that moved directly under launchd through a double fork cannot be traced to its parent, so it is put in no session
- **Agent display names**: for node / python etc., the script name is added only when the next argument looks like a file path.
  The word after `node -e` / `python -c` is the program text itself, which may contain tokens, so it is not shown in the menu
- **What launched an agent**: walks up the parents from the root, skipping shells and `login`, and shows the outermost name
  (a terminal or editor rather than a shell). Terminals start the shell through `login` (owned by root), but
  other users' processes cannot be read with `proc_pidinfo` and are not in the snapshot. Only that gap is filled with `sysctl KERN_PROC_PID`
  (which returns the pid / ppid / name even for other users' processes)
- **Detecting orphaned helpers**: `--remote-debugging-port` is on the browser process; a renderer alone does not show it. A renderer can also be under heavy load while its parent is alive. Being orphaned is kept as a "strong bonus factor" only
- **Process management**: processes are listed with AppKit's NSWorkspace or a Swift equivalent of sysinfo. Kill is `kill(pid, SIGTERM)` → grace period → `kill(pid, SIGKILL)`
- **Temperature sensors**: sensor names depend on the model. Those containing `tdie` are the SoC die temperatures, and their maximum is shown.
  On models without `tdie`, the highest value of any kind is shown, so an SSD or battery temperature may appear.
  Some sensors return invalid values (-1.9 etc.), which are rejected by range. Each sensor costs one round trip
  (about 44 ms for 39 sensors, about 14 ms for 16 die sensors), so the set to read is narrowed down at launch
- **CPU use**: cumulative tick deltas of `host_statistics(HOST_CPU_LOAD_INFO)`. A public API
- **Memory and swap**: `host_statistics64(HOST_VM_INFO64)` and `sysctl vm.swapusage`. Public APIs, no permission needed
- **Reference implementations**: exelban/Stats (Swift) or lablup/all-smi (Rust, IOReport+SMC, sudoless)
- **No macsmc crate** — last updated 2020-07, before Apple Silicon was released
- **License notices**: `LICENSE` (MIT) and `THIRD-PARTY-NOTICES.txt` are embedded in the binary through the generated
  `Sources/KilldeerCore/Licenses.swift`, and shown by `killdeer --license` and
  Third-Party Licenses… in the menu. **When adding or upgrading a dependency, or changing `LICENSE`,
  rerun `scripts/generate-third-party-notices.sh` and commit both files**
  (the release.yml test job detects staleness with `--check`, and a test checks that the embedded text matches the files).
  There are no dependencies at present, so it writes the boilerplate "no bundled libraries". The script stops if there is a package dependency or
  a binary target (judged with `swift package dump-package`; in an environment without swift, a string search of
  `Package.swift` stands in), so when adding a dependency, extend it to read
  the pins in `Package.resolved` and `.build/checkouts/*/LICENSE*`

## How we proceed
1. First build a small CLI that only "detects orphaned Chrome and kills them all at once", and measure how often it hits
2. Once its value is confirmed, put that detection logic into a SwiftUI MenuBarExtra
3. Fan speed is not done
