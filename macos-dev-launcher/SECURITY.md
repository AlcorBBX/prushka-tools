# Security

Prushka L is a **local developer tool**, not a multi-tenant or App Store product.

## Trust model

- The app runs **without App Sandbox**.
- It executes `/bin/bash` against allowlisted scripts (`up.sh`, `down.sh`, `status.sh`) and allowlisted tool binaries (`pnpm`, `node`, …) inside a checkout you select.
- Stop may terminate processes on known ports, including ones not started by the launcher, after confirmation when the status source is external.

If you do not trust the checkout (or its `scripts/`), do not point the launcher at it.

## Guardrails already in the app

- Repo root must contain several markers (`scripts/registry.json`, `up`/`down`/`status.sh`, `front/package.json`).
- Script paths must stay under `scripts/`; arguments are allowlisted.
- Tool ids, command tokens, and form values are validated (no shell metacharacters; relative `cwd` without `..`).
- **Open** only accepts `http(s)://localhost` or `127.0.0.1`.
- **Content** opens three fixed upload pages (YouTube Studio, TikTok Studio, Instagram) and makes no network requests. It writes only `front/promo/content-plan.json`. Calendar sync is off until you turn it on and grant access; it changes only events marked with this plan's id.
- Log reads are limited to `.run/logs`.
- Destructive stops ask for confirmation where it matters (stop all / external).
- **Git** is limited to nested repos `front` / `tools` / `scripts` that contain `.git`. Only allowlisted `git` argv (`status`, `add`, `restore --staged`, `diff --cached`, `log`, `commit -F` with a sanitized message file, plain `push` without `--force`). Path args are relative and escape-checked.
- **Commit message** generation calls the agent chosen in Settings. Cursor: `agent -p --trust --mode ask` (read-only; `--trust` only skips the workspace prompt in headless mode). Claude Code: `claude -p --model haiku --tools "" --strict-mcp-config --no-session-persistence` (no tools, no MCP servers, nothing saved). `--force` / `--yolo` / permission bypasses are not used. A custom binary path from Settings must be an absolute path to an executable file.
- **lazygit** runs in-process via SwiftTerm (`LocalProcessTerminalView` PTY) for the selected nested repo only; the binary must already be on the login PATH.
- **Self-rebuild** runs only `tools/macos-dev-launcher/Scripts/package-app.sh` under the selected checkout (in-place `.app` update), then opens a new instance and quits.

## Not included

- Notarization / Developer ID distribution
- Hardened Runtime as a shipping requirement
- Network services or remote control
- Secrets storage (none are shipped in this repo)

## Reporting

If you find a way for the launcher to run arbitrary shell or leave the selected checkout without deliberate misuse of a malicious repo, open an issue on this repository.
