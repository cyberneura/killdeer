# Killdeer

Killdeer finds CPU-heavy processes and helper processes left behind by Chrome and Electron apps on macOS 14+, and doubles as a general load monitor: the menu bar shows how busy the CPU is and which processes are keeping it busy. It ships as a menu bar app and a command-line tool over the same `KilldeerCore` Swift package library.

Website: https://www.cyberneura.com/app/killdeer

![A runaway process is found, selected in the dashboard and terminated, and the menu bar bird turns from red to white](docs/images/demo.gif)

## What it can do

**[See every feature with screenshots →](docs/features.md)**

- **The load in the menu bar.** A bird with a meter by default, or one of nine pictures (ring gauge, core bars,
  moon, weather, coffee cup, history graph...) showing CPU, temperature, memory, swap, load or network.
- **Red when something runs away.** A process holding the CPU, the whole CPU stuck at full load, or thermal
  throttling turns the item red and sends a notification.
- **One panel for the whole machine.** Charts of every figure, and a list of all processes with sort, search and a
  tree view. ⌘⌥⇧K opens it in its own window.
- **Safe termination.** Quit first, force after three seconds, and never a PID that has been given to a new process.
- **Ask an AI agent.** Load Advice asks Claude Code, Codex or OpenCode what is making the Mac busy.
- **AI agent sessions and browsers.** See which Claude Code or Codex session started what, and which Chrome your
  automation is driving (profile, debugging port, Claude in Chrome ID).
- **Command line.** `killdeer top`, `scan`, `kill`, `chrome`, `agents`, `clean-orphans` and `clean-chrome`.
- **Updates from the menu.** **Check for Updates…** finds, downloads and installs a new version when you ask; it
  never checks on its own.

## Installation

```sh
brew install --cask cyberneura/tap/killdeer
```

That installs both halves: `Killdeer.app` in `/Applications` and `killdeer` on your `PATH`. The cli is a symlink into the app bundle, so the two can never be different versions of each other.

Or build from source (see below).

## Menu bar app

Open Killdeer from Spotlight or Launchpad. It has no Dock icon; click the menu bar item to open the dark-themed System Monitor panel anchored below the icon. Click outside the panel to dismiss it. Press **⌘⌥⇧K** anywhere to open the same dashboard in a window of its own, centred on the screen under the pointer, and press it again to close it; **Open Dashboard Window** in the secondary-click menu does the same. The window is there for when a menu bar manager has hidden the item, which would take a popover off screen with it. Secondary-click the item for numeric system readings, the last scan’s top processes, **Settings**, and **About Killdeer**. Cached process actions are available for 30 seconds after a scan. The item turns red when something is running away. By default that item is the bird with a small upright meter beside it that fills with the system's CPU use, in steps of ten percent, so the load is visible without opening the menu.

**Check for Updates…** in the secondary-click menu asks GitHub for the latest release and, if it is newer, offers to download and install it and restart Killdeer. Killdeer never checks by itself. Homebrew users can keep using `brew upgrade --cask killdeer` instead.

⌘Q in a Killdeer window does not quit at once: it asks **Quit Killdeer?**, and **Quit** or a second ⌘Q quits. **Quit** in the secondary-click menu quits without asking.

The item also turns red when the whole machine is in trouble rather than one process: when the CPU has stayed at 95% or more for thirty seconds, and when macOS reports a thermal state of serious or critical, which is where it starts holding performance back to shed heat. The panel shows which condition triggered it (`⚠ CPU stuck at full load`, `⚠ Thermal throttling`), and a notification is posted once when either begins. The CPU warning clears when the load falls below 85%.

Killdeer reads these figures, the **parameters**: the CPU use, the chip temperature, the memory in use, the swap in use, the one-minute load average, the busiest core, and the bytes received and sent on the network, through the internet and on the local network (LAN). Memory is what Activity Monitor calls Memory Used (app memory, wired and compressed, without the file cache) as a share of the installed RAM. Swap is drawn against the size of the RAM rather than against the swap files' current size: macOS grows those files as they fill, so a share of their size sits near the top whenever there is any swap and drops just as things get worse. The load average is drawn against the number of cores, so a load of 8 fills an 8-core Mac's meter. The network figures are drawn on a logarithmic scale from 1 KB/s to 1 GB/s. A menu bar picture has room for one or two of them, or for up to four in the history graph, so **Settings…** holds an order for them, and each style shows as many as it has places for, starting from the top. Below the styles, **Settings…** also lists each part of the chosen picture with a menu of figures: choosing one swaps it with the figure that was there. The order starts as CPU, temperature, memory, swap, load average, busiest core, then the network figures.

**Network** counts every interface except loopback, tunnels (VPNs), bridges and virtual machine interfaces, which would count the same bytes twice. macOS cuts these counters to 32 bits for apps that are not part of it, so they wrap every 4 GiB; one wrap between two polls is undone, but more than 2 GiB through one interface between two polls (about 1.7 Gbit/s at the default ten-second interval) is undercounted. **Internet** and **LAN** come from the per-route counters that only `nettop -m route` reports: the default routes and other routes through a gateway are the internet, and the routes straight onto the link, the interface's own subnets, are the local network, on the same interfaces. Running `nettop` costs a tenth of a second of CPU or more, so Killdeer runs it at most every five seconds, and only while an Internet or LAN chart is on screen or the menu bar picture shows one of those figures. Between two runs the last figures stand.

**Menu Bar Style** in **Settings** swaps the picture for another:

| Style | Shows |
|---|---|
| Bird and gauge | The first parameter, as a gauge that fills from the bottom |
| Ring gauge | The first parameter on the outer ring and the second on the inner one; both fill clockwise from seven o'clock round to five, like a speedometer |
| Flapping bird | The first parameter, as how fast the bird beats its wing; it sits still at zero |
| Core bars | One upright bar per core, so a single core pegged by one process stands out from an evenly busy machine. Always the CPU |
| Core heatmap | One tile per core, darker the busier, and a thin meter at the right-hand edge for the first parameter that is not the CPU or the busiest core |
| Moon phase | The first parameter: a new moon at the bottom of the scale, full at the top |
| Weather | The first parameter, from sun through cloud and rain to thunder |
| Coffee cup | The first parameter fills the cup, which spills over at the top of the scale; the second sets how much it steams |
| History graph | The last thirty readings (five minutes at the default interval) of the first two, three or four parameters, newest at the right, one row each; the row count is in **Settings…** and starts at four |

The two per-core styles are pictures of the cores, which only the CPU has, so the order does not change what their bars and tiles show. The history graph keeps its readings whatever style is chosen, so switching to it shows the minutes already gone; a reading that was not taken leaves a gap. With two rows a row has seven steps; with three or four it has ten or eight, in half points, which a display with one pixel to the point shows a little soft. Temperatures are drawn on a scale from 30 to 100 °C. On a Mac with no readable sensor the temperature is passed over: the next parameter in the order takes its place in the picture, and the dashboard shows that the sensor is unavailable. Apart from the cores and the history, every figure is quantised to ten steps, and every style turns red for a runaway. The two per-core styles average neighbouring cores in groups on a machine with more than sixteen, so the item never runs to half the menu bar. The style, the order and the row count are kept across launches.

Putting memory first makes for a quiet picture: macOS keeps memory 60 to 85% full on a healthy Mac, so the weather stays at rain and the bird never rests.

The dashboard charts CPU utilization, the use of each core as a heatmap, the load average, temperature, memory utilization, swap used in GiB, and the network, internet and LAN rates in and out over the last 30 samples. **Dashboard Graphs** in **Settings** turns each chart on or off. The Chrome Instances and AI Agents tables show aggregate CPU and resident memory. Click a column header in All Processes to sort by name, PID, CPU, resident memory or resident memory as a percentage of physical RAM. Search by process name, PID, or executable path. **Flat** shows a sortable list and **Tree** groups processes under their parents, with sortable siblings and collapsible branches. In Tree mode, search keeps matching rows and their ancestors visible. The table includes the processes of every user except `kernel_task`. Hover over a name for its executable path and user. **Terminate** is unavailable for another user's process. Each table pauses its display updates while the pointer is over it and shows the latest sample when the pointer leaves. Process scanning and runaway-process alerts run while the panel is open. System readings, graph history, and CPU saturation and thermal warnings continue in the background. Select a row and use **Terminate** to confirm termination. Use **Details** in a Chrome or AI agent row to inspect its session and terminate eligible processes. Chrome rows also show any Claude in Chrome device IDs and let you copy them.

The temperature is the hottest of the SoC die sensors, or, on a machine that exposes none, the hottest sensor it does offer — which may be the SSD or the battery rather than the chip. It comes from the HID sensors macOS publishes without any special permission; that is not a public interface, so hardware offering nothing readable drops the temperature and leaves the other figures in place.

**Start at Login** in the secondary-click menu registers the app with macOS through `SMAppService`. The registration belongs to the system rather than to Killdeer, so it can also be revoked in System Settings > General > Login Items; Killdeer reads the state back from macOS and follows it.

### AI Agent

**AI Agent** opens the right-hand chat pane at about one-third of the dashboard width. Drag the divider to adjust it. Use **Load Advice** at the top of the conversation to ask what is driving the load, then follow up in the three-line composer. The first question and subsequent turns include current readings, process counts, the total CPU of all processes, and the name, PID, user, CPU, resident memory and executable path of the busiest processes, system daemons included. Command-line arguments are left out, since they can carry tokens. While the panel is open, Killdeer refreshes the session's private temporary load file at each monitoring sample. Claude Code and OpenCode can revisit that file. Codex receives the latest available snapshot with each message.

The pane uses the Beckwell AI Chat Git submodule. Claude Code is the default. Codex and OpenCode are also available. Install a current version of the selected CLI and sign in separately. OpenCode uses an isolated configuration for this pane and keeps its usual sign-in data. **Settings** opens a separate window to change the agent, its executable path and model, the monitoring interval, the dashboard shortcut and charts, and the menu bar icon style. Agent changes apply to new chats. Monitoring changes take effect immediately. The `--interval` flag and `KILLDEER_INTERVAL` environment variable can override the saved interval at launch.

**Keyboard Shortcut** in **Settings** turns the dashboard shortcut on or off and changes it. Click the ⌃ ⌥ ⇧ ⌘ buttons to turn each modifier on or off, then click the key field and press the last key; Escape, or moving to another window, cancels. A shortcut needs Control, Option or Command, since one with Shift alone would take a character away from typing in every app. The shortcut is registered with `RegisterEventHotKey` and needs no Accessibility permission.

## Build

```sh
swift build -c release          # bare executables in .build/release
scripts/make-app.sh             # dist/Killdeer.app, universal, unsigned
scripts/make-dmg.sh             # dist/Killdeer_<version>_universal.dmg
scripts/local-deploy.sh         # signed and notarized, into /Applications
```

`make-app.sh` is what produces a fully working app: `SMAppService` and notifications both need a real bundle, and `swift run killdeer-app` only approximates one. `LSUIElement` is the part that does survive a bare executable, through the `Info.plist` linked into it (see `Package.swift`). `make-app.sh` and `make-dmg.sh` take `--sign "Developer ID Application: ..."`; the release workflow passes it.

`local-deploy.sh` is for running this checkout as the everyday app on a Mac that holds the Developer ID certificate and a `notarytool` keychain profile: it builds with `make-app.sh --sign`, notarizes and staples the app, and puts it in `/Applications` in place of the copy there (`DEST_DIR` chooses another directory). The previous copy is moved aside and the new one renamed into its place; if that cannot be done, the previous copy is moved back. A running Killdeer is not stopped; quit it and open it again. If that copy came from Homebrew, Homebrew still records the version it installed, and its next upgrade replaces the local build.

`scripts/make-icon.sh` re-renders `packaging/AppIcon.png` from `packaging/AppIcon.svg` and needs `librsvg`. Run it when the icon changes, then run `scripts/generate-macos-icons.sh` (macOS with Xcode) to rebuild `packaging/icons/`, and commit the results. See `resources/app-icons/README.md`.

Killdeer uses Apple system frameworks, Sparkle (a Swift package, embedded in the app by `make-app.sh`), and bundles the Beckwell AI Chat engine. Swift builds require no JavaScript tooling. To refresh the embedded engine, initialize or update `vendor/beckwell-ai-chat` with Git, then run `scripts/update-beckwell-engine.sh` with Node.js and npm.

## Releasing

`VERSION` decides releases: on every push to main the workflow asks whether the version in that file is already published, and builds, signs, notarizes and publishes it if it is not. So a push that leaves an unpublished version in place still releases it, and re-pushing a published one does nothing. `scripts/release.sh [patch|minor|major]` picks the next number, pushes it and follows the run.

Each release also carries `appcast.xml`, the Sparkle feed that **Check for Updates…** reads from `releases/latest/download/appcast.xml`. The workflow signs the stapled dmg with the EdDSA key in the `SPARKLE_ED_PRIVATE_KEY` secret (`scripts/make-appcast.sh`) and checks that signature against the `SUPublicEDKey` of the app inside the dmg before it uploads anything.

## Usage

```sh
# Show detected runaway processes (80% CPU threshold, one-second sample)
killdeer scan

# Show all sampled processes
killdeer scan --all

# Show the busiest processes, whatever they are (top 5 by default)
killdeer top
killdeer top --limit 10

# Customize CPU threshold and sampling interval
killdeer scan --cpu 50 --interval 2

# Kill explicitly selected processes
killdeer kill 1234 5678

# Find helpers cut off from their application, show them, and ask before cleaning
killdeer clean-orphans

# Only one application's helpers (the name is matched in part, ignoring case)
killdeer clean-orphans --app "visual studio code"

# Only the browsers `killdeer chrome` lists, without asking
killdeer clean-chrome --yes

# List running Chromium-family browsers, one line per instance
killdeer chrome

# Add a row per helper process
killdeer chrome --all

# Check that each debugging port actually answers
killdeer chrome --probe

# Machine-readable, with every field always present
killdeer chrome --json

# Take down the instance a PID belongs to
killdeer chrome kill 43420

# List running Claude Code and Codex sessions, with what each has started
killdeer agents

# Add a row per process
killdeer agents --all
```

`chrome` answers "which browser is my automation actually driving". For each
running instance it reports the profile display name and signed-in account, the
user-data-dir, whether it is headless, its debugging port, the automation
switches it was started with, and the program that launched it. Helpers are
folded into the browser they descend from; helpers whose browser is gone are
listed separately as orphaned, with an unknown profile.

A browser told to choose its own port with `--remote-debugging-port=0` is
reported with the port it settled on, read back from `DevToolsActivePort`.
`--probe` goes one step further and asks the endpoint for its version, which is
the difference between a port that was requested and one that is listening.

A port is only reported as a browser's once that browser is found holding it.
The switch is a request: the bind can fail, and something else can be there,
including an Electron app started with its own debugging port, which this
command does not list. Probes go to the socket the browser holds, address family
included, because with another process on `127.0.0.1:9222` a browser still binds
`[::1]:9222` and asking by port number alone reaches the wrong one.

Two browsers both holding the same port are marked as contesting it, and neither
is probed. They end up one per address family, so which one a client reaches
depends on how that client resolves localhost. Naming either as the one
answering would be the guess this command exists to avoid.

Identification is by the `.app` bundle in the path the kernel recorded as
executed, not `argv[0]`, which is only what the parent chose to pass. Electron
apps ship the same Chromium helpers, so matching on process name would list a
code editor as a browser.

A browser started without `--profile-directory` is reported against the profile
it used last, read from `Local State`. One browser process can hold several
profiles open at once; only that one is named.

Each profile with the Claude in Chrome extension is listed with the ID the
extension gave it (`claude ID`, and `claudeInChromeDevices` in `--json`). Claude
Code shows this ID when more than one browser is connected and it asks which
one to use; an ID that no running instance here lists most likely belongs to
another machine (or to a browser whose storage could not be read, or that was
started with a relative `--user-data-dir`). In the menu, choosing an ID copies it. The ID is read from the
extension's own storage (a LevelDB the browser keeps under
`<profile>/Local Extension Settings/`), which is not a published interface:
when it cannot be read, the line is left out and nothing else changes. Every
profile with an ID is listed, whether or not it has a window open, because
nothing on disk says which profiles the running browser has loaded.

The crash handler is placed by the `--database` directory it writes to, falling
back to the installation it was launched from. Crashpad double-forks it onto
launchd, so its parent link says nothing about which browser it serves, and
going by the parent alone would show a stray helper beside every healthy
browser. One handler serves a whole installation, so when several browsers are
running out of the same one it is reported under none of them rather than under
a guess.

`agents` answers "which of my agent sessions is the machine working for". Every
Claude Code or Codex process that was not started by another agent is a
session, and everything under it is counted with it: MCP servers, the shell
commands it runs, a build, a browser it launched, and an agent it started in
turn (`codex exec` from a Claude Code session is part of that session). For
each one it reports the directory the agent works in, which is the project the
session is about (for Codex, the one given with `-C` when there is one), the
app it was started from (the terminal or editor, not the
shell in between), whether it is headless or a server, and the CPU and memory
of the whole group. The menu's **AI Agents** submenu holds a line per session
such as `Claude Code — killdeer — 3 processes — 25.3% CPU — 412 MB`, and under
it the processes, busiest first, each with a kill behind a second press.

An agent is identified by the file the kernel recorded as executed: `claude`,
`codex`, or node or bun running either package's script. The process name is
no use for this, because Claude Code's installer links `claude` to a file
named after its version and the process is reported under that name. That
same file is also Claude Code's search tools, started under another name
(`ugrep`, `rg`, `bfs`); those are listed as processes of the session under
that name. The desktop apps are not listed as sessions; a session one of them
runs is.

A process that has detached from its session, by double-forking onto launchd,
has no parent link back to it and is counted with none. Like the rest of
Killdeer, the list holds what the current user may read, which leaves out
other users' sessions.

Termination is deliberately two-stage: `SIGTERM`, a three-second grace period, then `SIGKILL` if the process remains alive. Killdeer checks the process start time before each signal stage so a recycled PID is never targeted.

## Detection model

CPU usage is the CPU time a process used between two snapshots about a second apart, divided by the time between its two readings. `PROC_PIDTASKINFO` gives the CPU time of the user's own processes, in Mach ticks that Killdeer converts to nanoseconds. macOS refuses it for other users' processes, such as root daemons and `WindowServer`, so for those Killdeer reads `/bin/ps`, which is setuid root. `ps` reports CPU time in hundredths of a second and does not say when within its run it read each process, so their CPU figure moves in steps of about 1% and is approximate, more so on a heavily loaded machine where `ps` starts slowly. Each snapshot costs a run of `ps`, about a tenth of a second of CPU. Reaching the configured threshold contributes 50 points. An orphaned helper contributes 40 points; active CPU use adds another 20. A helper is the executable of a bundle nested inside an application's bundle that carries a `--type=` switch, as every Chromium and Electron helper does (`Foo.app/…/Foo Helper.app/Contents/MacOS/Foo Helper`). The path is read with symlinks resolved, and an application's own executable is never a helper, whatever its arguments. It is orphaned when nothing but helpers stands between it and launchd, or between it and a parent Killdeer cannot list, such as another user's process: macOS hands a process whose parent has died to launchd, so the helpers of a crashed app end up there even while another copy of that app runs. Any process that is not a helper keeps it connected. A walk up the parents that has to give up, on a loop or a chain over 32 deep, does not count as an orphan. Login items and crash handlers also live in nested bundles and run under launchd while their application is open, but they carry no `--type=`, so they are never called orphans. A score of 50 or greater is reported by `scan`.

`top` and the menu's **Top Processes** list skip this scoring: they rank by CPU alone, so they show a busy machine's culprits before any of them counts as a runaway. Both include other users' processes, but runaway detection does not: Killdeer could not terminate them, and their CPU figure is approximate. The same goes for the user's own setuid tools, such as a running `sudo`, which Killdeer also reads through `ps`; those it can terminate. It offers to terminate only processes it is allowed to signal: those of the same user. macOS refuses a few of the user's own system agents as well; terminating one of those reports the failure. Chrome instances, orphaned helpers and AI agent sessions are found among the user's own processes only, because another user's come without their command line; a process of another user that a session started, such as a command run through `sudo`, still counts towards that session. `kernel_task` does not appear anywhere, because nothing reports its CPU time to an app without privileges; its load still shows in the overall CPU figure and the meter.

Orphan status alone is intentionally below the runaway threshold to avoid false alarms, but `clean-orphans` lists and cleans every orphaned helper because that command is an explicit user action.

## License

Killdeer is released under the [MIT License](LICENSE).

## Third-party licenses

[THIRD-PARTY-NOTICES.txt](THIRD-PARTY-NOTICES.txt) lists the open source libraries Killdeer bundles: [Sparkle](https://github.com/sparkle-project/Sparkle) (MIT, with the licenses of the code it includes), which ships as `Sparkle.framework` inside the app, and the Beckwell AI Chat engine. Everything else Killdeer links is an Apple system framework, part of macOS.

The same text, preceded by Killdeer's own license, is compiled into both executables. Read it with `killdeer --license`, or from **Third-Party Licenses…** in the menu bar app's menu.

The file is generated, together with `Sources/KilldeerCore/Licenses.swift` which embeds it. After adding a dependency or changing `LICENSE`, run

```sh
scripts/generate-third-party-notices.sh
```

and commit both files. The release workflow runs it with `--check` and fails if either is stale. Sparkle's license text is kept in `vendor-licenses/Sparkle@<version>/LICENSE`; after changing the Sparkle version in `Package.swift`, copy the new release's `LICENSE` there (from `.build/artifacts/sparkle/Sparkle/LICENSE`) and remove the old directory.
