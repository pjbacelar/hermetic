<p align="center">
  <img src="docs/media/logo.png" alt="Hermetic app icon" width="128" height="128">
</p>

<h1 align="center">Hermetic</h1>

<p align="center">
  A keyboard-and-mouse window manager for macOS, for people with a giant monitor and way too many windows.
</p>

<p align="center">
  <a href="#requirements"><img src="https://img.shields.io/badge/macOS-14%2B-000000?logo=apple&logoColor=white" alt="macOS 14+"></a>
  <a href="#requirements"><img src="https://img.shields.io/badge/Apple_silicon-arm64-555555?logo=apple&logoColor=white" alt="Apple silicon"></a>
  <a href="app/Hermetic.swift"><img src="https://img.shields.io/badge/SwiftUI-settings_app-F05138?logo=swift&logoColor=white" alt="SwiftUI"></a>
  <a href="hammerspoon/init.lua"><img src="https://img.shields.io/badge/Lua-engine-2C2D72?logo=lua&logoColor=white" alt="Lua"></a>
  <a href="https://www.hammerspoon.org"><img src="https://img.shields.io/badge/built_on-Hammerspoon-F7A41D" alt="Built on Hammerspoon"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-3DA639" alt="MIT license"></a>
  <a href="https://github.com/pjbacelar/hermetic/pulls"><img src="https://img.shields.io/badge/PRs-welcome-8A2BE2" alt="PRs welcome"></a>
</p>

![Layouts: one shortcut puts Slack, Chrome and every Terminal in its place](docs/media/layouts.gif)

I built Hermetic to fix my own problem. I work on a 49" ultrawide (5120 x 1440) with Slack, a browser and a pile of terminals open all day, and nothing I tried tiled them the way I wanted. Rectangle was close. Tiling managers that rearrange everything for you drove me nuts. So I wrote my own, on top of [Hammerspoon](https://www.hammerspoon.org).

**It's tuned for my setup, so make it yours.** Hermetic is one Lua file (the engine) and one SwiftUI file (the settings app). Point your AI at this repo and ask it to change how something works (different grid, different shortcuts, a layout for your apps, a feature I never needed). That's kind of the point. Think of it as a good head start, not a finished product.

**▶ Watch the 2 minute walkthrough** (narrated, every feature, sound on)

https://github.com/user-attachments/assets/5b43b01e-897a-4f07-b9a1-412b364669b0

## Thank you, Hammerspoon

Hermetic only exists because of [Hammerspoon](https://github.com/Hammerspoon/hammerspoon) and the people who've built and maintained it for a decade. Hotkeys, window control, canvases, web views, screen capture: all of that is theirs. Hermetic is a config and a settings app sitting on their shoulders. If this is useful to you, go star [their repo](https://github.com/Hammerspoon/hammerspoon) and say thanks.

## What it does

Each monitor gets a grid (4 x 2 to start, editable per monitor; I run 8 x 2 on my ultrawide). Everything snaps to it. Every shortcut is ⌃⌥⌘ plus a key.

### Layouts, one shortcut each
Hermetic doesn't ship any layouts, you make your own (see [Save your own layouts](#save-your-own-layouts)). A few that work well:

- **Chat, browser, terminals:** chat app on the left quarter, browser in the middle half, every terminal stacked on the right.
- **Wall of agents:** one terminal per column, two rows, so eight agents fit on an 8 x 2 grid.
- **Editor and preview:** editor wide on the left, docs on top right, the running app below it.
- **Meeting:** call window on the left half, notes on the right half, everything else minimized.

Layouts only arrange windows that are already open, they never launch anything.

![Terminal grid layout and back](docs/media/terminal-grid.gif)

### Move and resize on the grid
Arrows move a window one column at a time (past the edge, it hops to the next row). ↑ and ↓ make it taller or pick a row. `.` and `,` make it wider or narrower.

![Moving a window across the grid](docs/media/move.gif)

![Taller, row, wider and narrower](docs/media/resize.gif)

### Make room for wide windows
Some windows can't get as narrow as a column. Hermetic notices (it asks for a size and looks at what macOS actually gave the window), widens that column just enough, and splits what's left evenly between the other columns. Four columns are 25% each; if a window in column 3 needs 30%, column 3 gets 30% and the other three get 70% / 3. When that window closes or minimizes, the columns even out again. On by default, switch it off in Windows > Columns.

### Centre, cycle width
⌃⌥⌘ Space centres the window at half width. Every press grows it a column on each side up to full width, then shrinks it down to a quarter and back.

![Centre and cycle width](docs/media/centre.gif)

### New window in the first empty cell
⌃⌥⌘N opens a new window straight into the first free cell, external monitors first. Pick what it opens: a browser window (at a URL, if you like), a new note, a new email, a terminal (running a command, if you like), or a new window of any other app.

![New windows filling empty cells](docs/media/new-window.gif)

### Drag to swap
Hold ⌃⌥⌘ and drag one window onto another. A live preview follows the pointer, the target gets an outline, and the two windows swap places and sizes.

![Drag a window onto another to swap them](docs/media/drag-to-swap.gif)

### Save your own layouts
Like how things look? ⌃⌥⌘= saves the windows on this screen as a new layout, with its own shortcut (the next free ⌃⌥⌘ digit).

![Save the current windows as a layout](docs/media/save-layout.gif)

### Back up and move your settings
Windows > Settings File exports everything you set (shortcuts, layouts, grids, look and feel) as one JSON file, and imports it back on another Mac. Share a layout with a friend the same way.

### Screenshot or record one window
⌃⌥⌘S and ⌃⌥⌘R outline the window under the pointer. Click to grab a picture of just that window (saved where macOS saves screenshots, and copied to the clipboard) or to record just that window. Press ⌃⌥⌘R again to stop; the movie lands in `~/Movies/Hermetic` and opens in QuickTime Player.

![Screenshot a window](docs/media/screenshot.gif)

![Record a window](docs/media/record.gif)

### Menu bar and settings app
The menu bar menu has your layouts, recording, screenshots and settings. It turns into a warning icon (and sends a notification) if Accessibility or Screen Recording is missing. The settings app has Grid (columns, rows and padding per monitor), Windows (every shortcut, editable), Saved Layouts, Permissions and Updates.

<p>
  <img src="docs/media/menu.gif" alt="Menu bar menu" width="48%">
  <img src="docs/media/settings.gif" alt="Settings app" width="48%">
</p>

### Welcome tour
The first time you open Hermetic, a short tour walks you through it by doing: allow the permissions, pick what ⌃⌥⌘N opens, open a window, move it around the grid, save a layout. Each step ticks off when you've done it. Replay it from the ⋯ menu > Welcome Tour….

If Hermetic saves you time, you can buy me a coffee:

[![ko-fi](https://ko-fi.com/img/githubbutton_sm.svg)](https://ko-fi.com/J1D52BDXH5)

## Requirements

- macOS 14 or later, Apple silicon or Intel
- To build from source: Xcode Command Line Tools (`xcode-select --install`). Full Xcode is not needed.
- Hammerspoon needs **Accessibility** (to move windows and run shortcuts) and **Screen Recording** (for the drag preview, screenshots and recording)

## Install

### Download

1. Get `Hermetic-<version>.zip` from [Releases](https://github.com/pjbacelar/hermetic/releases/latest), unzip it and move Hermetic.app to Applications.
2. Open it. The app isn't notarized by Apple (it's a free side project), so the first time macOS says it can't verify it. Go to System Settings > Privacy & Security, scroll down and click **Open Anyway**. Or, in Terminal:
   ```sh
   xattr -dr com.apple.quarantine /Applications/Hermetic.app
   ```
3. Grant Hammerspoon **Accessibility** and **Screen Recording** (the Permissions page walks you through it).

The app checks GitHub Releases for new versions (Updates page) and links to the download.

### From source

```sh
git clone https://github.com/pjbacelar/hermetic.git
cd hermetic
./install.sh
```

What `install.sh` does:

1. Builds Hermetic.app with Hammerspoon bundled inside (copied from `/Applications/Hammerspoon.app` if you have it, otherwise downloaded from Hammerspoon's GitHub releases).
2. Symlinks `hammerspoon/init.lua` and `hammerspoon/hermetic` into `~/.hammerspoon`. If you already have real files there, they're moved to `*.backup-YYYYMMDD-HHMMSS` first.
3. Turns on macOS drag-to-edge tiling (`com.apple.WindowManager` defaults).
4. Installs the app to `/Applications/Hermetic.app` (skipped with a message if `swiftc` isn't available).
5. Opens Hermetic, which starts the bundled engine.

Then grant Hammerspoon **Accessibility** and **Screen Recording** in System Settings > Privacy & Security. The Permissions page in the app shows what's missing and has buttons that open the right panes. macOS may also ask once to let Hammerspoon control Terminal (New Window uses it) and to record the screen directly.

Hermetic.app bundles its own copy of Hammerspoon, so there's nothing else to install. When it opens, it copies the engine to `~/Library/Application Support/Hermetic/Hammerspoon.app` (macOS won't honour Screen Recording for an app nested inside another app) and starts it.

## Default shortcuts

All of them can be changed or turned off in the app.

| Shortcut | Action | What it does |
|---|---|---|
| ⌃⌥⌘ ↑ | Taller / top row | One row grows to both rows. From both rows, keeps the top row. |
| ⌃⌥⌘ ↓ | Taller / bottom row | One row grows to both rows. From both rows, keeps the bottom row. |
| ⌃⌥⌘ ← | Move left | One column left. Past the edge, a half-height window moves up a row. |
| ⌃⌥⌘ → | Move right | One column right. Past the edge, a half-height window drops a row. |
| ⌃⌥⌘ . | Wider | One column wider, keeping the left edge. |
| ⌃⌥⌘ , | Narrower | One column narrower, keeping the left edge. |
| ⌃⌥⌘ Space | Centre, cycle width | Centred, full height. Starts at half, each press adds a column per side up to full, then shrinks to a quarter and back. |
| ⌃⌥⌘ N | New Window | Opens a new window (an app or a command, set in Windows) in the first empty cell, external monitor first. |
| ⌃⌥⌘ = | Save as layout | Saves the windows on this screen as a new layout. Name it, pick displays and a shortcut. |
| ⌃⌥⌘ R | Record a window | Hover to outline a window, click to record just it. Press again to stop. Esc cancels picking. |
| ⌃⌥⌘ S | Screenshot a window | Hover to outline a window, click to save a picture of just it and copy it to the clipboard. |
| ⌃⌥⌘ + drag | Swap windows | Drag a window onto another to swap position and size. |

Layouts get the next free ⌃⌥⌘ digit when you save them.

## Make it yours

Some things you might want to change, and where they live (or just ask your AI to do it):

- **Grid per monitor:** settings app > Grid. Unset monitors get 4 x 2 (`gridFor` in `hammerspoon/init.lua`).
- **Layouts:** settings app > Saved Layouts, or ⌃⌥⌘=. Each layout has variations per display, each a list of app slots on a grid. They live in your settings, so Export carries them to another Mac.
- **Shortcuts:** settings app > Windows. Stored in `hs.settings` under `hermetic.v1`.
- **New behaviour:** add an entry to the `ACTIONS` table in `init.lua` (id, name, key, fn) and it shows up in the settings app with an editable shortcut.

## How it works

```
Hermetic.app (SwiftUI)  --- hs CLI --->  Hammerspoon + init.lua (the engine)
                        <-- JSON ------
```

- **The engine** is `hammerspoon/init.lua`. It binds the hotkeys, does the grid math, applies layouts, runs drag-to-swap and recording, and draws the menu bar menu.
- **Settings** are stored with `hs.settings` under the key `hermetic.v1`. Anything you haven't changed falls back to the `DEFAULTS` table at the top of `init.lua`.
- **The native app** talks to the engine through Hammerspoon's `hs` command line tool (the copy inside the bundled Hammerspoon, falling back to `/opt/homebrew/bin/hs`):
  - read: `hs -c 'return Hermetic.stateJSON()'` returns the current state (actions, layouts, screens, settings, permissions) as JSON
  - write: `hs -c "return Hermetic.msg64('<base64 JSON>')"` sends a message like `setKey`, `layoutSet`, `monitor` or `setting`
- **Web panel fallback.** If `/Applications/Hermetic.app` isn't installed, "Open Settings" shows an older web settings panel (`hammerspoon/hermetic/ui.html`) inside Hammerspoon instead.
- **Save layout popup** (`hammerspoon/hermetic/save-layout.html`) is a small Hammerspoon web view for naming a new layout, picking displays and recording its shortcut.
- You can also open settings with `open hammerspoon://hermetic`, or by clicking Hammerspoon in the Dock.

## Development

The symlinks mean you edit the files in this repo directly.

Engine changes: edit `hammerspoon/init.lua` (or the HTML files), then reload Hammerspoon with `hs -c 'hs.reload()'` or Reload in the menu bar menu.

App changes: edit `app/Hermetic.swift`, then rebuild:

```sh
app/build.sh            # builds app/build/Hermetic.app
app/build.sh install    # builds, quits the running app and installs to /Applications
app/build.sh zip        # builds app/build/Hermetic-<version>.zip for a GitHub release
```

The build uses `swiftc` from the Command Line Tools, makes a universal binary (Apple silicon and Intel) and ad-hoc signs the bundle. No Xcode project.

```
hermetic/
├── install.sh                 # one-shot installer
├── hammerspoon/
│   ├── init.lua               # the engine (symlinked to ~/.hammerspoon/init.lua)
│   └── hermetic/              # symlinked to ~/.hammerspoon/hermetic
│       ├── ui.html            # web settings panel (fallback)
│       └── save-layout.html   # "Save layout" popup
├── app/
│   ├── Hermetic.swift         # native SwiftUI settings app
│   ├── Notifier.swift         # tiny helper that posts notifications as Hermetic
│   ├── AppIcon.icns
│   └── build.sh               # builds Hermetic.app with the Command Line Tools
└── docs/media/                # the GIFs and walkthrough above
```

## Status and limitations

- Personal project. It works on my machines, expect rough edges elsewhere. Issues and PRs welcome, but honestly, forking it and bending it to your setup is the intended use.
- The app isn't notarized, so macOS asks once before opening it (see [Install](#install)).
- Updates checks GitHub Releases and links to the download. It doesn't install updates by itself.
- Layouts only arrange windows that are already open. They never launch apps or open new windows.
- The demo footage was filmed in a macOS VM with a fake team, fake terminals and a throwaway Slack workspace. No real work was harmed.

## Credits

- [Hammerspoon](https://www.hammerspoon.org) (MIT license) is the engine underneath everything here. Its licence and credits ship inside the app (`app/Licenses`).

## License

[MIT](LICENSE)
