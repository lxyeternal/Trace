<p align="center">
  <img src="docs/icon.png" width="128" height="128" alt="Trace icon">
</p>

<h1 align="center">Trace</h1>

<p align="center">
  A free, open-source alternative to Timing: an activity tracker for macOS that keeps everything on your Mac.
</p>

<p align="center">
  <b>English</b> · <a href="README.zh-CN.md">简体中文</a>
</p>

<p align="center">
  <a href="https://github.com/lxyeternal/Trace/releases/latest"><img src="https://img.shields.io/github/v/release/lxyeternal/Trace?label=release" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-blue" alt="macOS 14+">
  <a href="LICENSE"><img src="https://img.shields.io/github/license/lxyeternal/Trace?label=license" alt="GPL-3.0"></a>
</p>

<p align="center">
  <a href="https://github.com/lxyeternal/Trace/releases/latest">Download</a> ·
  <a href="#features">Features</a> ·
  <a href="#privacy">Privacy</a> ·
  <a href="#install">Install</a> ·
  <a href="#command-line">Command line</a> ·
  <a href="#build-from-source">Build from source</a>
</p>

![A tour of Trace: the day, the timeline, web visits, lanes and records, calendar, focus and reports](docs/tour.gif)

Trace sits in the menu bar and records which app, window, file and web page is in front of you, and for how long. There are no timers to start and nothing to fill in. Afterwards you can ask it:

| Question | Where to look |
|---|---|
| Where did my day go? | **My Day**: the total, the hours and a ribbon in the colours of your tags |
| What was I doing at 14:32, and what else was running? | **Timeline**: 24 hours, everything side by side |
| When did I read that page, and for how long? | **Timeline › List › Web pages**, or search all days |
| When did I study today? | **My Day**: click the tag under the ribbon |
| Did I do what I had planned? | **Calendar**: the plan beside what happened |
| Is it more or less than last week? | **Reports** by week, month and year |

It costs nothing, the source is here to read and change, and your records stay on your Mac unless you turn on sync. If you know [Timing](https://timingapp.com): Trace records your day in the same hands-off way, as free and open-source software.

## Features

### Your day on one page

The day's total, the hours it was made of and one ribbon from morning to evening, in the colours of your tags. Click a stretch or drag over any part of the ribbon, and the whole page is about that part: its apps in order, its tags, its files, how focused it was. Next to it: what is in front right now, the plan from your calendar beside what you did, your goals and the latest activity.

The row of tags at the top is what your time counts as. Leave it on **Automatic**, and the tag the rules arrive at is marked in the row; or click a tag, such as Study, and everything counts towards it until you click again. New tags, names and colours are changed in the same place.

![The Day page: total, hours, the ribbon, tags and where the time went](docs/screenshots/overview.png)

Click a tag under the ribbon, and a card lists when it was done: each stretch from when to when, in which apps, and for how long. **Where the time went** opens level by level, by tag, app, document and site, or project. The same page can also be read **Top to bottom**, in **Lanes** and as **Records**.

### Timeline: every moment, side by side

The **Timeline** page runs through the 24 hours from top to bottom. Its columns show what went on at the same time: the app in front, the pages and files in it, the windows on screen, sound, calls and your calendar. Point anywhere to read everything about that moment, and click an app or a page for its details. Short visits are thin lines at first; zoom in and they have room for their names.

![The 24 hours from top to bottom, with apps, pages, windows, sound, calls and calendar side by side](docs/screenshots/timeline.png)

**List** shows the same day as single stays, one line each. Under **Web pages** that is every visit: which page on which site, when it was opened, when it was left and how long it took, with visits and time per site above. **Files** does the same for files. Type in the search field and choose **All days** to find when you last had a page or a file open.

![Every visit to a web page, with its times](docs/screenshots/visits.png)

With more than one Mac, each has its own column.

### The day in lanes

One lane per tag or app, with sound and calls underneath, so you can see what happened at the same time: coding with music on, or a meeting that ran in the background. Below that, every app that was open gets a lane of its own, solid while its window was on screen and faint while it was open out of sight. Only the app in front counts towards tracked time. Trace notes which apps are playing sound or using the microphone, never what is played or said. No keyboard or mouse does not mean you are away: while you are on a call, or the app in front is playing sound, the time still counts.

![The day as parallel lanes, with sound, calls and every open app below](docs/screenshots/lanes.png)

### Every record, and every mistake put right

Switch to **Records** to read the day stay by stay. A brief glance at another app does not split a session. Select a record to see its file path or URL, how often you came back to it, and its tags. Correct its time, split it in two, merge several, give them all another tag or delete them. Every change can be undone with Command-Z.

![Records grouped into sessions, with an inspector for the selected record](docs/screenshots/records.png)

### Time away from the Mac

A meeting, a book, a walk: gaps in the day are dashed on the ribbon, and a click writes down what they were. When you come back after 10 minutes or more, Trace asks what you did, in its window and in the menu bar, with the usual answers one click away.

### Tags that apply themselves

Eight built-in tags (Development, Office, Study, Communication, Entertainment, Games, Design, Browsing) work from the first launch, based on the category each app declares to macOS and a short list of well-known apps and sites. Add your own tags, give them rules on the app, file path, URL or window title, or tag a single record by hand. A rule can have several conditions, and shows what it would have caught in the last 30 days before you save it. Tag the same thing by hand a few times and Trace offers to make it a rule. Rules are applied when reading, so changing one re-tags your whole history.

| Tags | Rules |
|---|---|
| ![Preset and custom tags](docs/screenshots/tags.png) | ![Rules and untagged activity](docs/screenshots/rules.png) |

### Projects, found for you

Trace works out which project each file belongs to from the folder it is in (a git repository, a Swift package, an Obsidian vault, or simply the folder inside Documents), so you can see time per project without setting anything up. Rename a project, merge two that belong together, or give one the sites that belong to it, such as its repository.

![Time grouped by project](docs/screenshots/projects.png)

### Focus, goals and sessions

The Focus page keeps three things together:

- **Sessions.** Press Start, pick a tag, and from then until you stop, everything you do counts as that tag, whatever the rules say. Good for a game, a study block, or anything the rules cannot guess. A session can be open-ended or timed; a timed one ends by itself and tells you. Delete a session and its records go back to their own tags.
- **Goals.** Give a tag a target for the day or the week, at least or at most so much, and follow it as a ring with a streak. If you like, Trace tells you when a goal is met and when a limit is nearly used up.
- **How focused the day was.** Time in deep work (25 minutes or more of focus work in one go), how often you switched apps each hour, and which apps pulled you away most.

![The Focus page: start a session, goals, and the day's focus](docs/screenshots/focus.png)

### Reports

A week, a month or a year at a glance: a short review in plain sentences of what changed since the period before (a week still running is compared with the same days of the last one), time per day stacked by tag, the hours you are usually active, and the projects, sites and files you spent the most time on. The year view adds a calendar with one square per day. Any period can be exported as CSV.

![Weekly report with a review, daily totals and a heat map](docs/screenshots/reports.png)

![A year with one square per day](docs/screenshots/year.png)

### Your calendar beside your day

Turn on **Show my calendar** and the **Calendar** page puts the plan beside what happened. By day, the 24 hours run from top to bottom: your events on the left, the recorded time on the right, in the colours of your tags. Week, month and year views show the same from further away, and a click on an event tells how the time during it was actually spent. The same events sit as lanes above the day in lanes, so a meeting lines up with what was in front during it.

![The Calendar page by day: the plan on the left, what happened on the right](docs/screenshots/calendar.png)

Trace reads the calendars already set up on your Mac, so iCloud, Google, Outlook or Exchange all work once the account is added in System Settings › Internet Accounts, and changes show up by themselves. You add and edit events in the Calendar app as before; Trace only reads.

### Several Macs, one picture

Sync is optional and off by default. Turn on **Sync with iCloud** in Settings and Trace keeps its records in a `Trace` folder in iCloud Drive: there is nothing to set up, and every Mac signed in to the same iCloud account that turns it on joins in. Each Mac writes its own records and reads the others'. Any other synced folder (Dropbox, a network drive) works too. Tags and rules are shared. Tabs at the top of the pages show all Macs or one of them, with the time on each. The files are plain text, so the folder doubles as a backup.

### Backups, shortcuts and scripts

Trace keeps a copy of its database every week, and can save everything to one file and restore it. Global keyboard shortcuts open Trace or start and stop a session from any app. The Shortcuts app and scripts can do the same by opening an address: `trace://start?tag=Study&minutes=25`, `trace://stop`, `trace://log`, `trace://open/reports`.

### Made for the Mac

Native SwiftUI, light and dark appearance, English, Simplified Chinese and Russian (switchable without restarting), and launch at login. The menu bar panel shows today's total, switches what your time counts as with one click, and lists the app in front with the tag it counts towards, and what else is going on: a call, sound, windows on screen and apps open out of sight. Closing the window leaves Trace recording in the menu bar.

<p align="center">
  <img src="docs/screenshots/menu.png" width="300" alt="The menu bar panel">
</p>

| Dark appearance | Simplified Chinese |
|---|---|
| ![The Day page in dark appearance](docs/screenshots/overview-dark.png) | ![The Day page in Simplified Chinese](docs/screenshots/zh/overview.png) |

## Privacy

- **Local by default.** Everything is stored in one SQLite file at `~/Library/Application Support/Trace/trace.sqlite`. Trace has no account and makes no network connections, unless you turn on the check for new versions.
- **The calendar is read-only and off by default.** When you turn it on, Trace reads the day's events to show them, stores none of them and never changes a calendar. The accounts are synced by macOS, not by Trace.
- **The check for new versions is off by default.** When you turn it on, Trace asks GitHub for the newest version number at launch. The request says nothing about you or your records, and nothing is downloaded or installed.
- **Sync only if you turn it on.** With a sync folder set, your records are also written there as readable files, and whatever syncs that folder carries them. Anyone who can open the folder can read them. Turn sync off and Trace stops writing to it.
- **No keystrokes, no screenshots.** Trace reads the name of the app in front and, through the macOS Accessibility API, the title, document path and page address of its focused window. Nothing else.
- **URLs without the sensitive part.** Query strings, fragments and credentials are removed before a URL is stored.
- **You choose what is recorded.** Window titles, file paths, web addresses, sound and calls, and the list of open apps can each be turned off, and any app can be excluded completely.
- **Your data is yours.** Export it as CSV, back it up or erase it from Settings at any time.

## Install

Requires macOS 14 or later, on Apple silicon or Intel.

1. Download the `.dmg` from the [latest release](https://github.com/lxyeternal/Trace/releases/latest).
2. Open it and drag Trace to Applications.
3. Start Trace. It asks for **Accessibility** access (System Settings › Privacy & Security › Accessibility); without it Trace still records which app is in front, but not window titles, file paths or URLs.

Releases are signed with a Developer ID certificate and notarized by Apple, so they open without a security warning.

### Updating

Replace Trace in Applications with the new version; records, tags, rules and permissions are kept. Version 1.0 changes how records are stored and saves a copy of the old database first, in `~/Library/Application Support/Trace/Backups/before-1.0.sqlite`.

## Keyboard shortcuts

| Keys | What they do |
|---|---|
| ⌘1 to ⌘7 | My Day, Timeline, Calendar, Focus, Reports, Tags, Rules |
| ⌘[ and ⌘] | The day before and after; on the Calendar page a day, week, month or year |
| ⌘T | Today |
| ⌘F | Search |
| ⌘Z and ⇧⌘Z | Undo and redo |
| ⇧⌘L | Write down time away |
| ⌃⌘S | Hide or show the sidebar |

Keys that open Trace or start and stop a session from any other app can be set in Settings.

## Command line

Trace.app contains a small tool, `trace`, that answers questions about your records in a terminal or for a script. It only reads: it cannot change or delete anything, and it works while Trace is running.

Link it into a folder on your `PATH` once:

```bash
sudo mkdir -p /usr/local/bin
```

```bash
sudo ln -sf /Applications/Trace.app/Contents/Helpers/trace /usr/local/bin/trace
```

| Command | What it prints |
|---|---|
| `trace report` | Total time, then time per tag, day, app, project, site and file. |
| `trace events` | Every record, one per line. `--csv` gives the same file as the app's export. |
| `trace sessions` | The sessions you started by hand. |
| `trace tags` | Your tags with their rules and goals. |

A command is about today unless you name a period: `yesterday`, `week`, `month`, `year`, a day such as `2026-12-03`, or `--from 2026-12-01 --to 2026-12-03`. `--tag`, `--app` and `--project` narrow a report or a list of records down. `trace help` lists everything.

```bash
trace report week
```

```bash
trace report month --project Trace --json
```

```bash
trace events yesterday --tag Study --csv > study.csv
```

Add `--json` for output meant for a program. Durations are whole seconds and times carry this Mac's time zone. The top-level `schema` number goes up only when the meaning of an existing field changes, so a script can rely on the fields it reads; new fields may appear at any time. Built-in tags are named in English, and each has a `key` (`dev`, `study`, …) that stays the same if you rename it.

```json
{
  "schema" : 1,
  "from" : "2026-12-03",
  "to" : "2026-12-03",
  "total_seconds" : 5400,
  "tags" : [{ "name" : "Development", "key" : "dev", "seconds" : 3600 }],
  "apps" : [{ "name" : "Xcode", "bundle_id" : "com.apple.dt.Xcode", "tag" : "Development", "seconds" : 3600 }],
  "projects" : [{ "name" : "Trace", "seconds" : 3600 }],
  "sites" : [{ "host" : "example.org", "seconds" : 1800 }],
  "files" : [{ "path" : "/Users/me/Trace/Store.swift", "seconds" : 3600 }],
  "days" : [{ "date" : "2026-12-03", "total_seconds" : 5400, "tags" : [] }]
}
```

## Build from source

Needs Xcode 16 or later.

```bash
git clone https://github.com/lxyeternal/Trace.git
cd Trace
scripts/bundle.sh
open build/Trace.app
```

The default build is ad-hoc signed, so macOS asks for Accessibility access again after every rebuild. To avoid that, put the name of one of your signing certificates (see `security find-identity -v -p codesigning`) in a file named `.codesign-identity` in the repository root; the file is ignored by git.

Useful commands:

| Command | What it does |
|---|---|
| `swift test` | Runs the unit tests of the core library. |
| `open -n build/Trace.app --args --demo` | Opens Trace with made-up data, without recording anything. |
| `scripts/release.sh` | Builds a universal app and packages it as a DMG and a zip. |
| `swift scripts/make-icon.swift` | Redraws the app icon. |

## How it works

| Part | Where | What it does |
|---|---|---|
| Capture | `Sources/Trace/Capture` | Reads the frontmost app from `NSWorkspace`, the focused window through the Accessibility API, idle time from `CGEventSource`, and which apps play sound or use the microphone from Core Audio, every two seconds. Every ten seconds it also notes which apps are open and whether a window of theirs is on screen, from the window list (owner and frame only, no titles or contents). |
| Storage | `Sources/TraceCore/EventStore.swift` | SQLite via [GRDB](https://github.com/groue/GRDB.swift). Consecutive identical samples extend one event, so there is one row per stay. Idle time is not stored; it appears as gaps. |
| Tagging | `Sources/TraceCore/Tagging.swift` | Rules match on app, app category, file path, URL or window title. A rule can have several conditions. Tags added or removed by hand on a single record override the rules. |
| Sync | `Sources/TraceCore/SyncEngine.swift` | Each Mac writes one file per day into its own subfolder of the sync folder and reads the other Macs' files, so two Macs never edit the same file. For tags and rules the most recent edit wins. |
| Analysis | `Sources/TraceCore/Analyzer.swift`, `Insights.swift` | Day summary, sessions, the drill-down outline, lanes, focus, projects, reports, reviews and CSV export. |
| Changes | `Sources/TraceCore/Editing.swift`, `Backup.swift` | Correcting, splitting, merging and logging records, undo and redo, backup and restore. |
| Command line | `Sources/TraceCore/CommandLineTool.swift`, `Sources/TraceCLI` | The `trace` tool. It opens the database read-only and answers with the same analysis the app uses. |
| Interface | `Sources/Trace/Views` | SwiftUI. Colours and shared controls live in `Theme.swift`. |

`TraceCore` has no user interface and is covered by unit tests; the app target adds capture and the interface on top of it.

## Adding a language

Copy `Resources/zh-Hans.lproj` to `Resources/<code>.lproj`, translate the right-hand side of each line, then add the code to `CFBundleLocalizations` in `Support/Info.plist` and to `AppLanguage` in `Sources/Trace/Localization.swift`. The English text is the key, so nothing else needs to change.

## Known limitations

- A silent video or a long read without touching the keyboard or mouse counts as away once the idle time has passed. On a call, or with sound playing in the app in front, it does not; background music counts only if you turn that on in Settings.
- Sound and calls are recognised by which app uses the speakers or the microphone. An app that keeps the microphone open without a call, such as a dictation tool, shows up as a call; exclude it in Settings.
- Private browsing windows are not detected and are recorded like any other window. Exclude the browser or turn off web addresses if that matters to you.
- Page addresses depend on what each browser exposes to the Accessibility API. Safari and Chromium-based browsers (Chrome, Edge, Arc, Brave) are covered; others may only report the window title.
- Web pages are recorded while they are the page in front. Tabs open in the background are not visits. Trace does not fetch icons from the web, so sites are shown with their first letter instead of their own icon.
- With sync on, time is not de-duplicated across Macs: if two Macs are in use at the same moment (for example over remote desktop), both count, and their sessions are shown side by side. Tags added by hand to a single record stay on the Mac where they were added.

## Contributing

Issues and pull requests are welcome. Please run `swift test` before opening a pull request, and translate new interface text into Simplified Chinese and Russian (`Resources/zh-Hans.lproj` and `Resources/ru.lproj`) as far as you can.

## License

[GPL-3.0](LICENSE). You may use, change and share Trace freely, also at work. If you distribute it or a version based on it, you must do so under the same license and make the source available.

Versions up to 0.2.1 were released under the MIT license.
