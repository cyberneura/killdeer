# What Killdeer can do

Killdeer is a menu bar app and a command-line tool for macOS 14 and later. It shows how busy the Mac is, finds
processes that keep using the CPU, and lets you stop them. This page shows what you can do with it.

![A runaway process is found, selected in the dashboard and terminated, and the menu bar bird turns from red to white](images/demo.gif)

- [See the load in the menu bar](#see-the-load-in-the-menu-bar)
- [Know at once when something runs away](#know-at-once-when-something-runs-away)
- [See the whole machine in one panel](#see-the-whole-machine-in-one-panel)
- [Search every process, as a list or a tree](#search-every-process-as-a-list-or-a-tree)
- [Stop a process without hitting the wrong one](#stop-a-process-without-hitting-the-wrong-one)
- [Ask an AI agent why the Mac is busy](#ask-an-ai-agent-why-the-mac-is-busy)
- [See what each AI agent session is running](#see-what-each-ai-agent-session-is-running)
- [Find out which browser your automation is driving](#find-out-which-browser-your-automation-is-driving)
- [Clean up helpers left behind by Chrome and other apps](#clean-up-helpers-left-behind-by-chrome-and-other-apps)
- [Do the same from the terminal](#do-the-same-from-the-terminal)
- [Update from the menu](#update-from-the-menu)

## See the load in the menu bar

![Nine menu bar styles: bird and gauge, ring gauge, flapping bird, core bars, core heatmap, moon phase, weather, coffee cup and history graph](images/menu-bar-styles.png)

The menu bar item shows the load all the time, so you do not have to open anything to see it. By default it is a
bird with a small meter that fills with the CPU use. You can choose another picture in **Settings**: a ring gauge,
a bird that beats its wing faster when the Mac is busier, one bar or tile per core, the moon, the weather, a coffee
cup, or a graph of the last thirty readings.

The picture can show other figures too: the chip temperature, memory, swap, load average, the busiest core, and
network traffic (all of it, the internet only, or the local network only). You choose the order in **Settings**,
and each style shows as many figures as it has room for.

## Know at once when something runs away

![The menu bar bird is red, and the menu lists the CPU, temperature, memory and network figures and the top processes, with yes using 100% CPU first](images/menu.png)

The item turns red when a process keeps using the CPU (80% or more by default), when the whole CPU has stayed at 95%
or more for thirty seconds, or when macOS starts slowing the chip down to cool it. Killdeer also sends a notification
when one of these begins.

Click the item with the secondary button for the figures as numbers, the runaway processes, and the five busiest
processes of any kind. You can stop a process from this menu; it asks you to confirm first.

## See the whole machine in one panel

![The System Monitor panel with charts of CPU, each core, load average, temperature, memory, swap and network, tables of Chrome instances and AI agent sessions, and the list of all processes](images/dashboard.png)

Click the item to open the System Monitor panel. It has charts of the CPU, each core, the load average, temperature,
memory, swap, and network traffic, and you can turn each chart on or off. Below them, **All Processes** lists the
processes of every user.

Press ⌘⌥⇧K anywhere to open the same panel in its own window. This helps when a menu bar manager has hidden the item.

## Search every process, as a list or a tree

![Searching "Chrome" in Tree mode shows Google Chrome under launchd with its helper processes under it](images/process-tree.png)

**All Processes** lists the processes of every user, except `kernel_task`. Click a column to sort by name, PID, CPU,
memory or memory as a share of the RAM. Search by name, PID or the path of the program. **Tree** shows each process
under the one that started it, and while you search it keeps the parents of the matches, so you can see where a
process came from. Hover over a name for its path and user. The list stops moving while the pointer is over it, so
the row you want does not jump away.

## Stop a process without hitting the wrong one

![Terminate process? asks for confirmation before stopping yes, PID 96006](images/terminate.png)

Select a process and press **Terminate**. After you confirm, Killdeer asks the process to quit, waits three seconds,
and forces it to stop only if it is still running. Before each step it checks that the PID still belongs to the same
process, so a PID that macOS has given to a new process is never hit. Processes of other users cannot be terminated.

## Ask an AI agent why the Mac is busy

![The AI Agent pane next to the charts: Claude Code explains that yes is using a full core and suggests stopping it](images/ai-agent.png)

Press **AI Agent** and then **Load Advice**. Claude Code (or Codex or OpenCode) gets the current figures and the
busiest processes, and explains what is making the Mac busy and what to do about it. You can ask follow-up questions
in the same pane. Command-line arguments are not sent, because they can hold tokens. You need the CLI of the agent
installed and signed in.

## See what each AI agent session is running

![The AI Agents table lists Claude Code and Codex sessions with their working folder, PID, CPU and memory](images/sessions.png)

The **AI Agents** table lists each Claude Code or Codex session with the folder it works in. Everything a session
started (MCP servers, shell commands, builds, a browser, another agent) is counted with it, so you can see which
session is keeping the Mac busy. **Details** shows the processes of the session, and you can stop them from there.
`killdeer agents` shows the same list in the terminal.

## Find out which browser your automation is driving

The **Chrome Instances** table (the left table in the image above) lists each running Chromium-family browser with
its profile, whether it is headless, and its memory and CPU. `killdeer chrome` shows more: the signed-in account,
the user data folder, the debugging port, the automation switches it was started with, and the program that started
it. `killdeer chrome --probe` checks that each debugging port really answers.

If a profile has the Claude in Chrome extension, Killdeer shows the ID the extension gave it. Claude Code shows this
ID when it asks which browser to use, so you can tell the browsers apart. Choosing the ID in the panel copies it.

## Clean up helpers left behind by Chrome and other apps

Sometimes a helper process keeps running after its app has quit or crashed, and keeps using the CPU. This happens to
Chrome and to apps built on Electron, such as code editors. `killdeer clean-orphans` finds these helpers, shows them,
and asks before stopping them (`--yes` skips the question). `--app NAME` limits it to apps whose name contains NAME, and `killdeer
clean-chrome` to the browsers that `killdeer chrome` lists.

## Do the same from the terminal

![killdeer top lists the busiest processes, and killdeer agents lists Claude Code and Codex sessions with their folder, the app that started them and their CPU and memory](images/cli.png)

The Homebrew cask installs the `killdeer` command together with the app.

```shell
killdeer top                    # the busiest processes, whatever they are
killdeer scan --cpu 50          # runaway processes, with your own threshold
killdeer kill 1234              # stop a process, the same safe way as the app
killdeer chrome --json          # running browsers, for scripts
killdeer agents --all           # AI agent sessions and their processes
```

## Update from the menu

Choose **Check for Updates…** in the menu you get by clicking the item with the secondary button. Killdeer looks for a
newer release and, if there is one, asks before it downloads and installs it, then opens the new version. It never
checks on its own. If you installed it with Homebrew, `brew upgrade --cask killdeer` works too.

⌘Q in a Killdeer window asks before quitting; press ⌘Q again or choose **Quit** to quit. **Quit** in the menu quits
straight away.
