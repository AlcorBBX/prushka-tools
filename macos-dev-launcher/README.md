# Prushka L

Part of [`prushka-tools`](../README.md) — the shared tooling tree that usually sits at `prushka/tools`.

Local macOS control center for a [Prushka](https://github.com/AlcorBBX) checkout: start/stop web, desktop, mobile, API and stems workers, manage bundled demo songs, stage nested-repo changes, draft commit messages via Cursor `agent` or Claude Code `claude`, run embedded lazygit, and tail logs — without typing the same shell commands every day.

This package is **only the launcher**. It works with **workspaces**: any project folder you add. Each workspace is probed on open, and the sidebar shows only what it supports:

| Section | Appears when the workspace has |
| --- | --- |
| Services, Logs | `scripts/registry.json` (or `.launcher/registry.json`) with `up.sh`, `down.sh`, `status.sh` next to it |
| Tools | registry `tools` |
| Checks | registry `jobs`, otherwise detected from `Package.swift` (swift build/test), `*.xcodeproj`, `package.json` scripts (pnpm/npm/yarn/bun by lockfile), `go.mod`, `Cargo.toml`, `Makefile`, `.husky/` |
| Git | a `.git` at the root and/or nested repos up to two levels deep |
| Demos | `front/apps/web/scripts/demo-admin.mjs` (Prushka only) |
| Content | `front/promo/series` (Prushka only) |
| Audio QA | `front/apps/web/src/features/audio-qa` (Prushka only) |

Switch workspaces from the sidebar header or the **Workspace** menu (⌃⌘1–9, ⇧⌘O add, ⇧⌘R rescan). Services keep running in the background when you switch; in-app tool and check runs are stopped (with a confirm). Each workspace remembers its last section and git repo. Settings → Workspaces can add, scan a parent folder for projects, rename, and remove.

### Registry layout fields (all optional)

- top level: `name`, `defaultUp` (args for **Start default**, e.g. `["dev", "all"]`), `defaultUpSummary`
- units: `group` (Services heading), `family` (units sharing it form one row with a mode picker; default: same `label`), `chip` (default: id suffix, `web-dev` → `Dev`)
- jobs: `group`, `family`, `title`, `chip`, `summary`
- tools: `shortTitle`

## Requirements

- macOS 14+
- Swift 6.1+ (Command Line Tools or Xcode)
- One or more project folders (Prushka, a Swift package, a Node app…)
- Tools you already use for that workspace (`pnpm`, and optionally `bun`, `go`, Expo, etc.)
- Optional for the **Git** section: [Cursor CLI](https://cursor.com/install) (`agent`) or [Claude Code](https://claude.com/claude-code) (`claude`, signed in) for commit-message drafts — pick one in **Settings → Commit agent**, and [`lazygit`](https://github.com/jesseduffield/lazygit) (`brew install lazygit`)

## Build

```bash
./Scripts/package-app.sh
open "dist/Prushka L.app"
```

This is an optimized build. For a faster, unoptimized one:

```bash
./Scripts/package-app.sh --debug
```

The package script builds with SwiftPM, wraps the binary as `Prushka L.app` **in place** (safe while the app is running), copies `Resources/AppIcon.icns`, and ad-hoc codesigns. **App Sandbox is off** on purpose so the app can run your repo scripts.

From a running app: **Settings → Rebuild & Relaunch** runs the same script, streams the log, opens a new instance, and quits the old one.

## Usage

1. Open **Prushka L**.
2. Add workspaces from the sidebar header or **Settings → Workspaces** (on first launch the Prushka checkout around the app is added automatically), and pick the commit agent (Cursor or Claude Code; optional binary path when it is not on your login PATH; model — empty means `haiku` for Claude Code and `auto` for Cursor). Use **Rebuild & Relaunch** there after editing the launcher sources.
3. **Services** — start/stop units, open local URLs, jump to logs.
4. **Git** — pick the root or a nested repo, stage all or selected paths, generate a scoped Conventional Commit message with the selected agent (`agent -p` or `claude -p`), commit, push (no `--force`), or open **embedded lazygit** (SwiftTerm PTY sheet).
5. **Tools** — forms for registry `tools` (one-shot scripts with args). Prushka's registry has none: demo scripts live in **Demos**.
6. **Demos** — every bundled demo with its cover: edit the catalog card (title, artist, tags), album / key / tempo, tab song id, lyric timing and track numbers; set the cover by drag and drop, ⌘V / Paste from the clipboard, or Choose…; download, fill and rebuild notes for one demo; create a new demo in one step (config, empty project, catalog entry, import, then tab import) or delete one everywhere. The list and the form scroll separately, **Save** (⌘S) stays pinned under the form, and opening another demo with unsaved edits asks whether to save or discard them. All file changes go through `front/apps/web/scripts/demo-admin.mjs`.
7. **Content** — release calendar of the promo videos in `front/promo/series`. Drag a video from the **No date yet** strip, pinned to the bottom of the window, onto a day to plan it on YouTube, TikTok, and Instagram; drag a chip to move it (the time of day is kept). Chips show the picture from the video's cover. A video dropped on a past day is saved as **Published** on that date. Click a video to set a date and status per platform, copy its title / description / caption from `publish.json`, and open the upload page. The plan is saved in `front/promo/content-plan.json`; `publish.json` is never changed.
   - The launcher does not talk to the platforms. Statuses are set by hand, and moving a video marked **Scheduled on platform** returns it to **Planned** with a reminder to change the date there too.
   - **Sync to macOS Calendar** keeps releases in a separate **Prushka** calendar, one event per video (placed at its next release, with every platform listed in the notes): planned releases remind an hour before and on time, scheduled ones on time. The sync is one-way, so change dates in the launcher, not in Calendar. Turning it off leaves existing events. macOS may ask for calendar access again after a rebuild, because the app is signed ad hoc.
8. **Logs** — tail `.run/logs/<unit>.log` for launcher-started processes.

Status also discovers processes started outside the app (terminal, agents) via ports and cmdline fingerprints from `scripts/status.sh --json`.

## Security

See [SECURITY.md](./SECURITY.md). Short version: treat this like Terminal.app for your own machine. It only runs allowlisted scripts and tools under a validated checkout, but it is not a sandboxed App Store app.

## License

[MIT](./LICENSE)
