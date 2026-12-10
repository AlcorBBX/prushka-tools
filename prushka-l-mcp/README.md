# Prushka L MCP

Part of [`prushka-tools`](../README.md). A stdio [MCP](https://modelcontextprotocol.io) server that lets any agent (Claude Code, Cursor, Claude Desktop…) trigger and drive [Prushka L](../macos-dev-launcher/) from **any directory**: open the app, start/stop services, run checks, git, demo songs, registry tools, logs and Audio QA.

It is a thin bridge over the launcher's existing local agent API (`127.0.0.1`, bearer token). No dependencies; Node 18+.

## How it finds the app

1. `PRUSHKA_L_ENDPOINT` (explicit path to a `launcher-agent.json`), if set.
2. The workspace list Prushka L keeps in `UserDefaults` (`dev.prushka.launcher`), active workspace first: `<workspace>/.run/launcher-agent.json`.
3. Walking up from the client's working directory.

Each candidate is pinged before use, so stale files from a crashed app are skipped. The token is read inside the server and never returned to the agent.

If the app is not running, any call except `prushka_status` opens it (`open -g -b dev.prushka.launcher`, falling back to `../macos-dev-launcher/dist/Prushka L.app`) and waits up to 30 s for the API. Set `PRUSHKA_L_AUTOLAUNCH=0` to require an explicit `prushka_open`.

The API always acts on the launcher's **active workspace**; `prushka_status` shows which one that is. Switching workspaces is not exposed (do it in the app).

## Install (global)

Claude Code, user scope (all projects):

```bash
claude mcp add --scope user prushka-l -- node /absolute/path/to/tools/prushka-l-mcp/server.mjs
```

Cursor (`~/.cursor/mcp.json`) / Claude Desktop (`~/Library/Application Support/Claude/claude_desktop_config.json`):

```json
{
  "mcpServers": {
    "prushka-l": { "command": "node", "args": ["/absolute/path/to/tools/prushka-l-mcp/server.mjs"] }
  }
}
```

Use an absolute `node` path if the client does not inherit your shell `PATH`.

## Tools

| Tool | What it does |
| --- | --- |
| `prushka_status` | Running? API reachable? Active + saved workspaces. Never launches. |
| `prushka_open` | Open the app (optionally `focus`) and wait until the API is ready. |
| `prushka_catalog` | Valid ids: units, checks, tools, git repos, Audio QA suites. |
| `prushka_services`, `prushka_service_start`, `prushka_service_stop`, `prushka_services_start_default`, `prushka_services_stop_all`, `prushka_service_log` | Services. |
| `prushka_checks`, `prushka_check_run`, `prushka_check`, `prushka_check_cancel` | Quality checks. |
| `prushka_git_status`, `prushka_git_select`, `prushka_git_refresh`, `prushka_git_stage`, `prushka_git_message`, `prushka_git_commit`, `prushka_git_push` | Git (commit/push need `confirmed: true`). |
| `prushka_tools`, `prushka_tool_run`, `prushka_tool_output`, `prushka_tool_cancel` | Registry one-shot tools. |
| `prushka_demos`, `prushka_demo_create`, `prushka_demo_save`, `prushka_demo_cover`, `prushka_demo_import`, `prushka_demo_tracks`, `prushka_demo_delete` | Bundled demo songs via the Demos section: list/get, create, edit catalog card and fill config, cover from an image file, tab fetch/fill/notes/mirror, track (lane) list and edits (name, mute, hide, volume, pan, instrument, remove), delete (`confirmed`). Writes return `409` while the user has unsaved edits in the Demos form. |
| `prushka_logs`, `prushka_job`, `prushka_control` | Logs, jobs, the "agent is using the app" banner. |
| `prushka_request` | Raw `GET`/`POST` to any `/v1/` path (e.g. Audio QA). |

Mutating calls start a launcher job; by default the tool waits for it (`wait: true`, `timeout: 600`). Pass `wait: false` to get the job id and poll `prushka_job`. The launcher runs one job at a time and answers `409 busy` otherwise.

Endpoint details: `front/.claude/skills/prushka-launcher/SKILL.md` in the Prushka checkout, and [`AgentRouter.swift`](../macos-dev-launcher/Sources/PrushkaDev/Shared/AgentRouter.swift). Keep the tool list in sync when the router changes.

## Configuration

| Env | Default |
| --- | --- |
| `PRUSHKA_L_AUTOLAUNCH` | `1` (set `0` to disable auto-open) |
| `PRUSHKA_L_APP` | `../macos-dev-launcher/dist/Prushka L.app` |
| `PRUSHKA_L_BUNDLE_ID` | `dev.prushka.launcher` |
| `PRUSHKA_L_ENDPOINT` | unset |
