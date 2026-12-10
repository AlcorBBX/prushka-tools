#!/usr/bin/env node
// Prushka L MCP server: exposes the Prushka L launcher's local agent API to any MCP client.
//
// Transport: stdio, newline-delimited JSON-RPC 2.0. No dependencies (Node 18+).
// Discovery: the launcher writes `<workspace>/.run/launcher-agent.json` ({port, token}) for the
// active workspace. This server finds that file from the workspace list the app keeps in
// UserDefaults (`dev.prushka.launcher`), so it works from any directory. The token never leaves
// this process.

import { execFile } from "node:child_process";
import { existsSync, readFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { promisify } from "node:util";

const run = promisify(execFile);
const here = dirname(fileURLToPath(import.meta.url));

const BUNDLE_ID = process.env.PRUSHKA_L_BUNDLE_ID || "dev.prushka.launcher";
const APP_PATH = process.env.PRUSHKA_L_APP || resolve(here, "../macos-dev-launcher/dist/Prushka L.app");
const AUTO_LAUNCH = process.env.PRUSHKA_L_AUTOLAUNCH !== "0";
const SERVER_VERSION = "1.0.0";
const APPLE_EPOCH_MS = Date.UTC(2001, 0, 1);

// ---------------------------------------------------------------------------
// Workspace + endpoint discovery

async function readWorkspaces() {
  try {
    const { stdout } = await run("/usr/bin/defaults", ["export", BUNDLE_ID, "-"], { maxBuffer: 8 << 20 });
    const active = stdout.match(/<key>workspaces\.activeID<\/key>\s*<string>([^<]+)<\/string>/)?.[1] ?? null;
    const data = stdout.match(/<key>workspaces\.v1<\/key>\s*<data>([^<]+)<\/data>/)?.[1];
    const list = data ? JSON.parse(Buffer.from(data.replace(/\s+/g, ""), "base64").toString("utf8")) : [];
    return {
      activeID: active,
      workspaces: list.map((w) => ({
        id: w.id,
        name: w.name,
        path: w.path,
        active: w.id === active,
        lastOpenedAt: typeof w.lastOpenedAt === "number" ? new Date(APPLE_EPOCH_MS + w.lastOpenedAt * 1000).toISOString() : null,
      })),
    };
  } catch {
    return { activeID: null, workspaces: [] };
  }
}

function endpointCandidates(workspaces) {
  const files = [];
  if (process.env.PRUSHKA_L_ENDPOINT) files.push(process.env.PRUSHKA_L_ENDPOINT);
  const ordered = [...workspaces].sort((a, b) => Number(b.active) - Number(a.active));
  for (const w of ordered) files.push(join(w.path, ".run", "launcher-agent.json"));
  // Also walk up from the client's working directory (e.g. a checkout not yet added as a workspace).
  let dir = process.cwd();
  while (dir && dir !== "/") {
    files.push(join(dir, ".run", "launcher-agent.json"));
    dir = dirname(dir);
  }
  return [...new Set(files)];
}

async function ping(endpoint) {
  try {
    const res = await fetch(`http://127.0.0.1:${endpoint.port}/v1/jobs`, {
      headers: { Authorization: `Bearer ${endpoint.token}` },
      signal: AbortSignal.timeout(1500),
    });
    return res.status === 200;
  } catch {
    return false;
  }
}

async function findEndpoint() {
  const { workspaces } = await readWorkspaces();
  for (const file of endpointCandidates(workspaces)) {
    if (!existsSync(file)) continue;
    let parsed;
    try {
      parsed = JSON.parse(readFileSync(file, "utf8"));
    } catch {
      continue;
    }
    if (!parsed?.port || !parsed?.token) continue;
    const endpoint = { port: parsed.port, token: parsed.token, root: dirname(dirname(file)) };
    if (await ping(endpoint)) return endpoint;
  }
  return null;
}

async function appIsRunning() {
  try {
    await run("/usr/bin/pgrep", ["-x", "PrushkaDev"]);
    return true;
  } catch {
    return false;
  }
}

async function launchApp() {
  try {
    await run("/usr/bin/open", ["-g", "-b", BUNDLE_ID]);
    return;
  } catch {
    // Not registered with LaunchServices yet: fall back to the bundle path.
  }
  if (!existsSync(APP_PATH)) {
    throw new Error(`Prushka L is not installed: bundle id ${BUNDLE_ID} is unknown and ${APP_PATH} does not exist. Build it with tools/macos-dev-launcher/Scripts/package-app.sh or set PRUSHKA_L_APP.`);
  }
  await run("/usr/bin/open", ["-g", APP_PATH]);
}

async function waitForEndpoint(timeoutMs) {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    const endpoint = await findEndpoint();
    if (endpoint) return endpoint;
    await sleep(500);
  }
  return null;
}

async function ensureEndpoint({ launch = AUTO_LAUNCH } = {}) {
  const found = await findEndpoint();
  if (found) return found;
  if (!launch) {
    throw new Error("Prushka L is not running. Call prushka_open to start it.");
  }
  await launchApp();
  const endpoint = await waitForEndpoint(30_000);
  if (!endpoint) {
    throw new Error("Prushka L was opened but its agent API did not come up within 30 s. The active workspace may be missing or invalid; check the app window.");
  }
  return endpoint;
}

// ---------------------------------------------------------------------------
// HTTP calls

/** Calls the launcher; retries while it is still probing the workspace after launch (503). */
async function call(method, path, body) {
  const deadline = Date.now() + 30_000;
  for (;;) {
    const res = await callOnce(method, path, body);
    if (res.status !== 503 || Date.now() >= deadline) return res;
    await sleep(1000);
  }
}

async function callOnce(method, path, body) {
  if (!path.startsWith("/v1/")) throw new Error("path must start with /v1/");
  const endpoint = await ensureEndpoint();
  const init = {
    method,
    headers: { Authorization: `Bearer ${endpoint.token}` },
    signal: AbortSignal.timeout(60_000),
  };
  if (body !== undefined && method !== "GET") {
    init.headers["Content-Type"] = "application/json";
    init.body = JSON.stringify(body);
  }
  const res = await fetch(`http://127.0.0.1:${endpoint.port}${path}`, init);
  const text = await res.text();
  let json;
  try {
    json = text ? JSON.parse(text) : null;
  } catch {
    json = { raw: text };
  }
  return { status: res.status, body: json, root: endpoint.root };
}

async function waitJob(id, timeoutSec = 600) {
  const deadline = Date.now() + timeoutSec * 1000;
  for (;;) {
    const res = await call("GET", `/v1/jobs/${encodeURIComponent(id)}`);
    if (res.status !== 200 || res.body?.state !== "running") return res;
    if (Date.now() >= deadline) {
      return { ...res, body: { ...res.body, note: `still running after ${timeoutSec}s; poll prushka_job` } };
    }
    await sleep(1500);
  }
}

/** Runs a mutating call; when it starts a job (202) and `wait` is set, polls until it settles. */
async function act(method, path, body, { wait = true, timeout = 600 } = {}) {
  const res = await call(method, path, body);
  if (res.status === 202 && wait && res.body?.id) return waitJob(res.body.id, timeout);
  return res;
}

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const seg = (v) => encodeURIComponent(String(v));

// ---------------------------------------------------------------------------
// Tool definitions

const waitProps = {
  wait: { type: "boolean", description: "Wait for the started job to finish (default true). False returns the job id at once.", default: true },
  timeout: { type: "number", description: "Max seconds to wait (default 600).", default: 600 },
};
const idProp = (what) => ({ id: { type: "string", description: `${what} id from prushka_catalog.` } });
const obj = (properties = {}, required = []) => ({ type: "object", properties, required, additionalProperties: false });

const tools = [
  {
    name: "prushka_status",
    description: "Is Prushka L running? Shows the active workspace, all saved workspaces, and whether the agent API answers. Never launches the app.",
    inputSchema: obj(),
    handler: async () => {
      const ws = await readWorkspaces();
      const endpoint = await findEndpoint();
      return {
        running: await appIsRunning(),
        apiReachable: Boolean(endpoint),
        apiWorkspaceRoot: endpoint?.root ?? null,
        activeWorkspace: ws.workspaces.find((w) => w.active) ?? null,
        workspaces: ws.workspaces,
      };
    },
  },
  {
    name: "prushka_open",
    description: "Open (trigger) the Prushka L app and wait until its agent API is ready. Safe to call when it is already running.",
    inputSchema: obj({ focus: { type: "boolean", description: "Bring the window to the front (default false).", default: false } }),
    handler: async ({ focus = false }) => {
      const endpoint = await ensureEndpoint({ launch: true });
      if (focus) await run("/usr/bin/open", ["-b", BUNDLE_ID]).catch(() => run("/usr/bin/open", [APP_PATH]));
      const catalog = await call("GET", "/v1/catalog");
      return { ready: true, workspaceRoot: endpoint.root, catalog: catalog.body };
    },
  },
  {
    name: "prushka_catalog",
    description: "List valid ids in the active workspace: services (units), checks, tools, git repos, Audio QA suites. Start here.",
    inputSchema: obj(),
    handler: () => call("GET", "/v1/catalog"),
  },

  // Services
  { name: "prushka_services", description: "Service units with state, health, url, busy.", inputSchema: obj(), handler: () => call("GET", "/v1/services") },
  {
    name: "prushka_service_start",
    description: "Start a service unit (e.g. web-dev, api-memory, autogen-stems-dev).",
    inputSchema: obj({ ...idProp("Unit"), ...waitProps }, ["id"]),
    handler: (a) => act("POST", `/v1/services/${seg(a.id)}/start`, undefined, a),
  },
  {
    name: "prushka_service_stop",
    description: "Stop a service unit. A unit started outside the launcher (external) needs confirmed=true; ask the user first.",
    inputSchema: obj({ ...idProp("Unit"), confirmed: { type: "boolean", default: false }, ...waitProps }, ["id"]),
    handler: (a) => act("POST", `/v1/services/${seg(a.id)}/stop`, { confirmed: a.confirmed === true }, a),
  },
  {
    name: "prushka_services_start_default",
    description: "Start the workspace's default service set (registry defaultUp).",
    inputSchema: obj(waitProps),
    handler: (a) => act("POST", "/v1/services/start-default", undefined, a),
  },
  {
    name: "prushka_services_stop_all",
    description: "Stop every service, including ones the user started by hand. Requires confirmed=true; confirm with the user first.",
    inputSchema: obj({ confirmed: { type: "boolean" }, ...waitProps }, ["confirmed"]),
    handler: (a) => act("POST", "/v1/services/stop-all", { confirmed: a.confirmed === true }, a),
  },
  {
    name: "prushka_service_log",
    description: "Tail of a service unit's log.",
    inputSchema: obj(idProp("Unit"), ["id"]),
    handler: (a) => call("GET", `/v1/services/${seg(a.id)}/log`),
  },

  // Checks
  { name: "prushka_checks", description: "Quality checks (lint, typecheck, test, build, hooks…).", inputSchema: obj(), handler: () => call("GET", "/v1/checks") },
  {
    name: "prushka_check_run",
    description: "Run a check in the launcher; with wait, returns when it finishes. Read prushka_check for full output on failure.",
    inputSchema: obj({ ...idProp("Check"), ...waitProps }, ["id"]),
    handler: async (a) => {
      const res = await act("POST", `/v1/checks/${seg(a.id)}/run`, undefined, a);
      if (a.wait === false || res.status >= 400) return res;
      const state = await call("GET", `/v1/checks/${seg(a.id)}`);
      return { job: res.body, check: state.body };
    },
  },
  {
    name: "prushka_check",
    description: "A check's outcome, exit code, last line and output tail.",
    inputSchema: obj(idProp("Check"), ["id"]),
    handler: (a) => call("GET", `/v1/checks/${seg(a.id)}`),
  },
  {
    name: "prushka_check_cancel",
    description: "Cancel a running check.",
    inputSchema: obj(idProp("Check"), ["id"]),
    handler: (a) => call("POST", `/v1/checks/${seg(a.id)}/cancel`),
  },

  // Git
  { name: "prushka_git_status", description: "Selected repo, branch, entries, ahead/behind, draft commit message.", inputSchema: obj(), handler: () => call("GET", "/v1/git") },
  {
    name: "prushka_git_select",
    description: "Select a git repo (root or nested) in the launcher.",
    inputSchema: obj({ ...idProp("Git repo"), ...waitProps }, ["id"]),
    handler: (a) => act("POST", "/v1/git/select", { id: a.id }, a),
  },
  { name: "prushka_git_refresh", description: "Refresh git status.", inputSchema: obj(waitProps), handler: (a) => act("POST", "/v1/git/refresh", undefined, a) },
  {
    name: "prushka_git_stage",
    description: "Stage (or unstage) files in the selected repo: all=true or a list of paths.",
    inputSchema: obj({
      unstage: { type: "boolean", default: false },
      all: { type: "boolean", default: false },
      paths: { type: "array", items: { type: "string" } },
      ...waitProps,
    }),
    handler: (a) => act("POST", a.unstage ? "/v1/git/unstage" : "/v1/git/stage", { all: a.all === true, paths: a.paths ?? [] }, a),
  },
  {
    name: "prushka_git_message",
    description: "Set the commit message draft, or generate one with the launcher's commit agent (generate=true).",
    inputSchema: obj({ message: { type: "string" }, generate: { type: "boolean", default: false }, ...waitProps }),
    handler: (a) =>
      a.generate
        ? act("POST", "/v1/git/generate-message", undefined, a)
        : call("POST", "/v1/git/message", { message: a.message ?? "" }),
  },
  {
    name: "prushka_git_commit",
    description: "Commit staged changes with the draft (or given) message. Only when the user explicitly asked to commit; confirmed=true states that.",
    inputSchema: obj({ confirmed: { type: "boolean" }, message: { type: "string" }, ...waitProps }, ["confirmed"]),
    handler: (a) => act("POST", "/v1/git/commit", { confirmed: a.confirmed === true, ...(a.message ? { message: a.message } : {}) }, a),
  },
  {
    name: "prushka_git_push",
    description: "Plain push (never force). Only when the user explicitly asked to push; confirmed=true states that.",
    inputSchema: obj({ confirmed: { type: "boolean" }, ...waitProps }, ["confirmed"]),
    handler: (a) => act("POST", "/v1/git/push", { confirmed: a.confirmed === true }, a),
  },

  // Tools
  { name: "prushka_tools", description: "One-shot tools with their args (name, flag, type, required).", inputSchema: obj(), handler: () => call("GET", "/v1/tools") },
  {
    name: "prushka_tool_run",
    description: "Run a registry tool. String/number args go in text, booleans in flags, keyed by arg name.",
    inputSchema: obj(
      {
        ...idProp("Tool"),
        text: { type: "object", additionalProperties: { type: "string" } },
        flags: { type: "object", additionalProperties: { type: "boolean" } },
        ...waitProps,
      },
      ["id"],
    ),
    handler: async (a) => {
      const res = await act("POST", `/v1/tools/${seg(a.id)}/run`, { text: a.text ?? {}, flags: a.flags ?? {} }, a);
      if (a.wait === false || res.status >= 400) return res;
      const output = await call("GET", "/v1/tools/output");
      return { job: res.body, output: output.body };
    },
  },
  { name: "prushka_tool_output", description: "Output of the last tool run.", inputSchema: obj(), handler: () => call("GET", "/v1/tools/output") },
  { name: "prushka_tool_cancel", description: "Cancel the running tool.", inputSchema: obj(), handler: () => call("POST", "/v1/tools/cancel") },

  // Demos (bundled demo songs; same operations as the launcher's Demos section)
  {
    name: "prushka_demos",
    description:
      "List bundled demo songs with catalog card (title/artist/tags), fill config, cover, file sync state and issues[]. Pass id for one demo; that also opens it in the Demos section.",
    inputSchema: obj({ id: { type: "string", description: "Demo slug, e.g. man-in-the-box." } }),
    handler: (a) => call("GET", a.id ? `/v1/demos/${seg(a.id)}` : "/v1/demos"),
  },
  {
    name: "prushka_demo_create",
    description:
      "Create a demo: config, empty project in both asset dirs, catalog card, import. Then (import=true, default) downloads the tab and fills lyrics/arrangement. Lyric timing is source-lyrics.",
    inputSchema: obj(
      {
        id: { type: "string", description: "Lowercase slug (a-z, 0-9, dashes)." },
        songId: { type: "number", description: "Tab source song id." },
        title: { type: "string" },
        artist: { type: "string" },
        tags: { type: "array", items: { type: "string" } },
        album: { type: "string" },
        key: { type: "string", description: "e.g. 'D minor'." },
        tempo: { type: "number" },
        import: { type: "boolean", default: true, description: "Download the tab and fill right after creating." },
        ...waitProps,
      },
      ["id", "songId", "title", "artist"],
    ),
    handler: (a) => {
      const { wait, timeout, ...body } = a;
      return act("POST", "/v1/demos", body, { wait, timeout });
    },
  },
  {
    name: "prushka_demo_save",
    description:
      "Update a demo. catalog: {title, artist, tags}. config: fill-config fields to merge (e.g. songId, lyricTiming, keepLyricsDraft, indexes, meta {album, key, tempo}). Title/artist/album/key go into the project files at once; tempo and track choices apply on the next fill. Refused (409) while the user has unsaved edits in the Demos form.",
    inputSchema: obj(
      {
        id: { type: "string" },
        catalog: { type: "object" },
        config: { type: "object" },
        ...waitProps,
      },
      ["id"],
    ),
    handler: (a) => {
      const body = {};
      if (a.catalog) body.catalog = a.catalog;
      if (a.config) body.config = a.config;
      return act("POST", `/v1/demos/${seg(a.id)}/save`, body, a);
    },
  },
  {
    name: "prushka_demo_cover",
    description: "Set a demo's cover from an image file (absolute path): square crop, 144/320/512/640 px WebP. Warns when the source is under 640 px.",
    inputSchema: obj({ id: { type: "string" }, file: { type: "string", description: "Absolute path to png/jpg/webp/heic/tiff/gif/bmp." }, ...waitProps }, ["id", "file"]),
    handler: (a) => act("POST", `/v1/demos/${seg(a.id)}/cover`, { file: a.file }, a),
  },
  {
    name: "prushka_demo_import",
    description:
      "Tab import step for a demo: fetch (download tab to cache; force re-downloads), fill (rebuild lyrics/arrangement from the saved config; download=true fetches first), notes (rebuild karaoke notes from Lead Vocals), mirror (copy the web asset to packages/demo-songs). Returns the step log.",
    inputSchema: obj(
      {
        id: { type: "string" },
        step: { type: "string", enum: ["fetch", "fill", "notes", "mirror"] },
        force: { type: "boolean", description: "fetch only." },
        download: { type: "boolean", description: "fill only." },
        ...waitProps,
      },
      ["id", "step"],
    ),
    handler: (a) => {
      const body = a.step === "fetch" ? { force: a.force ?? false } : a.step === "fill" ? { download: a.download ?? false } : {};
      return act("POST", `/v1/demos/${seg(a.id)}/${a.step}`, body, a);
    },
  },
  {
    name: "prushka_demo_tracks",
    description:
      "A demo's tracks (lanes): without changes lists them (id, kind, name, muted, hidden, volume 0-1, pan -1..1, instrument and allowed instruments, removable). With changes edits them: [{id, name?, muted?, hidden?, volume?, pan?, instrument?, removed?}]. Edits go into both project copies and the fill config, so later fills keep them. Base lanes (audio, lyrics, notes, chords) cannot be removed.",
    inputSchema: obj(
      {
        id: { type: "string", description: "Demo slug." },
        changes: {
          type: "array",
          items: {
            type: "object",
            properties: {
              id: { type: "string", description: "Track id from the listing." },
              name: { type: "string" },
              muted: { type: "boolean" },
              hidden: { type: "boolean" },
              volume: { type: "number", minimum: 0, maximum: 1 },
              pan: { type: "number", minimum: -1, maximum: 1 },
              instrument: { type: "string", description: "One of the track's instruments[].id." },
              removed: { type: "boolean" },
            },
            required: ["id"],
          },
        },
        ...waitProps,
      },
      ["id"],
    ),
    handler: (a) =>
      a.changes?.length
        ? act("POST", `/v1/demos/${seg(a.id)}/tracks`, { tracks: a.changes }, a)
        : call("GET", `/v1/demos/${seg(a.id)}/tracks`),
  },
  {
    name: "prushka_demo_delete",
    description: "Delete a demo from the catalog, both asset dirs, imports, fill config and covers. Irreversible outside git; only on the user's explicit request. Requires confirmed=true.",
    inputSchema: obj({ id: { type: "string" }, confirmed: { type: "boolean" }, ...waitProps }, ["id", "confirmed"]),
    handler: (a) => act("POST", `/v1/demos/${seg(a.id)}/delete`, { confirmed: a.confirmed === true }, a),
  },

  // Logs + jobs
  {
    name: "prushka_logs",
    description: "Launcher-started process logs: list, or one unit's log when id is given.",
    inputSchema: obj({ id: { type: "string" } }),
    handler: (a) => call("GET", a.id ? `/v1/logs/${seg(a.id)}` : "/v1/logs"),
  },
  {
    name: "prushka_job",
    description: "Get a job by id (optionally wait for it), or list recent jobs when id is omitted.",
    inputSchema: obj({ id: { type: "string" }, wait: { type: "boolean", default: false }, timeout: { type: "number", default: 600 } }),
    handler: (a) => (!a.id ? call("GET", "/v1/jobs") : a.wait ? waitJob(a.id, a.timeout) : call("GET", `/v1/jobs/${seg(a.id)}`)),
  },
  {
    name: "prushka_control",
    description: "Hold (active=true) or release (active=false) the 'agent is using the app' banner for a multi-step session.",
    inputSchema: obj({ active: { type: "boolean" } }, ["active"]),
    handler: (a) => call("POST", "/v1/control", { active: a.active }),
  },
  {
    name: "prushka_request",
    description: "Raw call to any /v1/ endpoint not covered above (e.g. Audio QA: GET /v1/audio-qa/scenarios, POST /v1/audio-qa/run {scope,suite,mode}, GET /v1/audio-qa/runs/latest?view=digest).",
    inputSchema: obj(
      {
        method: { type: "string", enum: ["GET", "POST"] },
        path: { type: "string", description: "Must start with /v1/." },
        body: { type: "object" },
        ...waitProps,
      },
      ["method", "path"],
    ),
    handler: (a) => (a.method === "GET" ? call("GET", a.path) : act("POST", a.path, a.body, a)),
  },
];

const byName = new Map(tools.map((t) => [t.name, t]));

// ---------------------------------------------------------------------------
// MCP / JSON-RPC over stdio

function send(message) {
  process.stdout.write(JSON.stringify(message) + "\n");
}

function toResult(value) {
  const isHttp = value && typeof value === "object" && "status" in value && "body" in value;
  const failed = isHttp && value.status >= 400;
  const payload = isHttp ? { httpStatus: value.status, ...(value.body && typeof value.body === "object" ? value.body : { body: value.body }) } : value;
  return { content: [{ type: "text", text: JSON.stringify(payload, null, 2) }], isError: failed };
}

async function handle(msg) {
  const { id, method, params } = msg;
  const isRequest = id !== undefined && id !== null;
  try {
    switch (method) {
      case "initialize":
        return send({
          jsonrpc: "2.0",
          id,
          result: {
            protocolVersion: params?.protocolVersion ?? "2025-06-18",
            capabilities: { tools: {} },
            serverInfo: { name: "prushka-l", version: SERVER_VERSION },
            instructions:
              "Drives the Prushka L macOS launcher (services, checks, git, tools, logs, Audio QA) of its active workspace. " +
              "Call prushka_catalog first for valid ids. Calls open the app if it is not running. " +
              "Never commit, push, stop-all, or stop external units unless the user asked for it.",
          },
        });
      case "ping":
        return isRequest && send({ jsonrpc: "2.0", id, result: {} });
      case "tools/list":
        return send({
          jsonrpc: "2.0",
          id,
          result: { tools: tools.map(({ name, description, inputSchema }) => ({ name, description, inputSchema })) },
        });
      case "tools/call": {
        const tool = byName.get(params?.name);
        if (!tool) return send({ jsonrpc: "2.0", id, error: { code: -32602, message: `Unknown tool: ${params?.name}` } });
        try {
          const value = await tool.handler(params?.arguments ?? {});
          return send({ jsonrpc: "2.0", id, result: toResult(value) });
        } catch (error) {
          return send({ jsonrpc: "2.0", id, result: { content: [{ type: "text", text: String(error?.message ?? error) }], isError: true } });
        }
      }
      default:
        if (isRequest) send({ jsonrpc: "2.0", id, error: { code: -32601, message: `Method not found: ${method}` } });
    }
  } catch (error) {
    if (isRequest) send({ jsonrpc: "2.0", id, error: { code: -32603, message: String(error?.message ?? error) } });
  }
}

let buffer = "";
process.stdin.setEncoding("utf8");
process.stdin.on("data", (chunk) => {
  buffer += chunk;
  let newline;
  while ((newline = buffer.indexOf("\n")) >= 0) {
    const line = buffer.slice(0, newline).trim();
    buffer = buffer.slice(newline + 1);
    if (!line) continue;
    let msg;
    try {
      msg = JSON.parse(line);
    } catch {
      send({ jsonrpc: "2.0", id: null, error: { code: -32700, message: "Parse error" } });
      continue;
    }
    for (const m of Array.isArray(msg) ? msg : [msg]) handle(m);
  }
});
process.stdin.on("end", () => process.exit(0));
