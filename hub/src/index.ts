// Marquee Hub: sets up Marquee on the Apple TV and phones from the Mac that runs the servers.
//
// It reads Radarr's and Sonarr's API keys from their config files and the Plex token from Plex's
// preferences, so there's nothing to type. A device finds the hub with Bonjour, asks to pair, and
// waits; once it's approved on the admin page it fetches everything it needs to set itself up.
//
// Two listeners:
//   admin   127.0.0.1:8796, published on the tailnet by Pantry. The page where you choose
//           request defaults, paste a Tailscale key and approve devices.
//   devices 0.0.0.0:8797, on the home network. Only pairing and, for approved devices, config.

import { existsSync, mkdirSync, readFileSync, renameSync, writeFileSync } from "node:fs";
import { createHash } from "node:crypto";
import { homedir, hostname } from "node:os";
import { join } from "node:path";
import * as tailnet from "./tailnet.ts";

const ADMIN_HOST = process.env.HUB_ADMIN_HOST ?? "127.0.0.1";
const ADMIN_PORT = Number(process.env.HUB_ADMIN_PORT ?? 8796);
const DEVICE_HOST = process.env.HUB_DEVICE_HOST ?? "0.0.0.0";
const DEVICE_PORT = Number(process.env.HUB_DEVICE_PORT ?? 8797);
const ADMIN_URL = process.env.HUB_ADMIN_URL ?? `http://127.0.0.1:${ADMIN_PORT}`;
const DATA = process.env.HUB_DATA ?? "data";
const NAME = process.env.HUB_NAME ?? hostname().replace(/\.local$/, "");
const STATE_FILE = join(DATA, "hub.json");

// ── State ────────────────────────────────────────────────────────────────────────────────────────

type Kind = "radarr" | "sonarr";

type Device = {
  id: string;
  name: string;
  kind: string;
  tokenHash: string;
  status: "pending" | "approved" | "denied";
  created: string;
  lastSeen?: string;
  /** The Tailscale node name a phone joins as, so removing the device can remove the node. */
  tailnetHost?: string;
  lastMinted?: string;
};

type State = {
  defaults: Partial<Record<Kind, { profile?: number; folder?: string }>>;
  devices: Device[];
};

function load(): State {
  if (!existsSync(STATE_FILE)) return { defaults: {}, devices: [] };
  const { tailscaleKey: _pasted, ...saved } = JSON.parse(readFileSync(STATE_FILE, "utf8"));
  return { defaults: {}, devices: [], ...saved };
}

let state = load();

function save() {
  mkdirSync(DATA, { recursive: true });
  writeFileSync(`${STATE_FILE}.tmp`, JSON.stringify(state, null, 2), { mode: 0o600 });
  renameSync(`${STATE_FILE}.tmp`, STATE_FILE);
}

const hash = (token: string) => createHash("sha256").update(token).digest("hex");

/** How the admin page refers to a device: ids come from devices and needn't be unique. */
const ref = (device: Device) => device.tokenHash.slice(0, 16);

// ── What's on this Mac ───────────────────────────────────────────────────────────────────────────

function run(command: string[]): string | null {
  const program = Bun.which(command[0]!);
  if (!program) return null;
  const result = Bun.spawnSync([program, ...command.slice(1)], { stdout: "pipe", stderr: "ignore" });
  const out = result.stdout.toString().trim();
  return result.exitCode === 0 && out ? out : null;
}

/** The Mac's address on the home network, looked up each time in case DHCP moves it. */
function lanAddress(): string | null {
  for (const nic of ["en0", "en1", "en2"]) {
    const ip = run(["ipconfig", "getifaddr", nic]);
    if (ip) return ip;
  }
  return null;
}

function tailnetAddress(): string | null {
  return run(["tailscale", "ip", "-4"])?.split("\n")[0] ?? null;
}

type Arr = {
  kind: Kind;
  title: string;
  port: number;
  urlBase: string;
  apiKey: string;
  version?: string;
  profiles: { id: number; name: string }[];
  folders: string[];
  problem?: string;
};

const ARR_DEFAULT_PORT: Record<Kind, number> = { radarr: 7878, sonarr: 8989 };

function xmlValue(xml: string, tag: string): string | undefined {
  return xml.match(new RegExp(`<${tag}>([^<]*)</${tag}>`))?.[1];
}

/** Reads Radarr or Sonarr's own config file for its port and API key, then asks it for its options. */
async function arr(kind: Kind): Promise<Arr | null> {
  const title = kind === "radarr" ? "Radarr" : "Sonarr";
  const file = join(homedir(), ".config", title, "config.xml");
  if (!existsSync(file)) return null;

  const xml = readFileSync(file, "utf8");
  const found: Arr = {
    kind,
    title,
    port: Number(xmlValue(xml, "Port") ?? ARR_DEFAULT_PORT[kind]),
    urlBase: (xmlValue(xml, "UrlBase") ?? "").replace(/\/$/, ""),
    apiKey: xmlValue(xml, "ApiKey") ?? "",
    profiles: [],
    folders: [],
  };

  const base = `http://127.0.0.1:${found.port}${found.urlBase}/api/v3`;
  const get = async (path: string) => {
    const response = await fetch(base + path, { headers: { "X-Api-Key": found.apiKey }, signal: AbortSignal.timeout(5000) });
    if (!response.ok) throw new Error(`${path}: HTTP ${response.status}`);
    return response.json() as Promise<any>;
  };

  try {
    const [status, profiles, folders] = await Promise.all([get("/system/status"), get("/qualityprofile"), get("/rootfolder")]);
    found.version = status.version;
    found.profiles = profiles.map((p: any) => ({ id: p.id, name: p.name }));
    found.folders = folders.map((f: any) => String(f.path).replace(/\/$/, ""));
  } catch (error) {
    found.problem = `${title} didn't answer: ${error instanceof Error ? error.message : error}`;
  }

  return found;
}

type PlexServer = { token: string; server: string; name?: string };

/** Plex Media Server keeps the signed-in account's token and its own identifier in its preferences. */
function plex(): PlexServer | null {
  const read = (key: string) => run(["defaults", "read", "com.plexapp.plexmediaserver", key]);
  const token = read("PlexOnlineToken");
  const server = read("MachineIdentifier");
  if (!token || !server) return null;
  return { token, server, name: read("FriendlyName") ?? undefined };
}

// ── What a device gets ───────────────────────────────────────────────────────────────────────────

/** A fresh key for a phone that hasn't joined yet, at most one every ten minutes. */
async function tailscaleKey(device: Device, wanted: boolean): Promise<string | null> {
  if (!wanted || !tailnet.isConfigured || !device.tailnetHost) return null;
  if (device.lastMinted && Date.now() - Date.parse(device.lastMinted) < 10 * 60_000) return null;

  try {
    const key = await tailnet.mintKey(`${device.kind} ${device.name}`);
    device.lastMinted = new Date().toISOString();
    save();
    return key;
  } catch (error) {
    console.error(`Couldn't mint a Tailscale key: ${error instanceof Error ? error.message : error}`);
    return null;
  }
}

async function deviceConfig(device: Device, wantsTailnet: boolean) {
  const lan = lanAddress();
  const tailnet = tailnetAddress();

  const server = async (kind: Kind) => {
    const found = await arr(kind);
    if (!found?.apiKey) return null;

    const chosen = state.defaults[kind] ?? {};
    const address = (host: string | null) => (host ? `http://${host}:${found.port}${found.urlBase}` : "");

    return {
      // home network first; the tailnet address is the fallback away from home
      url: address(lan ?? tailnet),
      alternateURL: lan ? address(tailnet) : "",
      apiKey: found.apiKey,
      qualityProfile: found.profiles.find((p) => p.id === chosen.profile)?.id ?? found.profiles[0]?.id ?? null,
      rootFolder: found.folders.find((f) => f === chosen.folder) ?? found.folders[0] ?? null,
    };
  };

  const plexServer = plex();

  return {
    hub: { name: NAME, admin: ADMIN_URL },
    radarr: await server("radarr"),
    sonarr: await server("sonarr"),
    plex: plexServer ? { token: plexServer.token, server: plexServer.server } : null,
    tailscale: await tailscaleKey(device, wantsTailnet).then((authKey) => (authKey ? { authKey } : null)),
  };
}

// ── Devices: the home network side ───────────────────────────────────────────────────────────────

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json", "Cache-Control": "no-store" } });

function bearer(request: Request): string | null {
  const header = request.headers.get("Authorization") ?? "";
  return header.startsWith("Bearer ") ? header.slice(7).trim() : null;
}

const clean = (value: unknown, max: number) => String(value ?? "").replace(/[\u0000-\u001f]/g, "").trim().slice(0, max);

async function devices(request: Request): Promise<Response> {
  const url = new URL(request.url);

  if (url.pathname === "/hub" && request.method === "GET") {
    return json({ name: NAME, admin: ADMIN_URL });
  }

  // A device asks to be set up. It picks its own secret token, which only works once approved.
  if (url.pathname === "/pair" && request.method === "POST") {
    let body: any;
    try {
      body = await request.json();
    } catch {
      return json({ error: "Expected JSON" }, 400);
    }

    const id = clean(body.id, 64);
    const token = String(body.token ?? "");
    if (!id || token.length < 32) return json({ error: "id and a token of 32+ characters are required" }, 400);

    const tokenHash = hash(token);
    const existing = state.devices.find((d) => d.id === id);

    if (existing && existing.tokenHash === tokenHash) return json({ status: existing.status });

    // a reinstalled device asks again with a new token; its old request goes, but an approved
    // entry stays until removed on the admin page, so nobody can bump it back to pending
    state.devices = state.devices.filter((d) => d.id !== id || d.status === "approved");

    // nobody gets to flood the admin page
    const pending = state.devices.filter((d) => d.status === "pending");
    if (pending.length >= 10) state.devices = state.devices.filter((d) => d !== pending[0]);

    state.devices.push({
      id,
      name: clean(body.name, 60) || "Unnamed device",
      kind: clean(body.kind, 30) || "Device",
      tokenHash,
      status: "pending",
      created: new Date().toISOString(),
      tailnetHost: tailnet.tailnetHost(body.tailnetHost) ?? undefined,
    });
    save();

    console.log(`Pairing request from ${clean(body.name, 60)} (${clean(body.kind, 30)})`);
    return json({ status: "pending", admin: ADMIN_URL }, 202);
  }

  if (url.pathname === "/config" && request.method === "GET") {
    const token = bearer(request);
    const device = token ? state.devices.find((d) => d.tokenHash === hash(token)) : undefined;

    if (!device) return json({ status: "unknown" }, 401);
    if (device.status !== "approved") return json({ status: device.status, admin: ADMIN_URL }, 403);

    device.lastSeen = new Date().toISOString();
    save();

    // phones that haven't joined Tailscale yet ask for a key, naming the node they'll be
    const host = tailnet.tailnetHost(url.searchParams.get("host"));
    if (host && !device.tailnetHost) device.tailnetHost = host;

    return json(await deviceConfig(device, url.searchParams.get("tailscale") === "join"));
  }

  return json({ error: "Not found" }, 404);
}

// ── Admin page: loopback, published on the tailnet ───────────────────────────────────────────────

const escape = (value: unknown) =>
  String(value ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]!);

const ago = (iso?: string) => {
  if (!iso) return "never";
  const minutes = Math.round((Date.now() - Date.parse(iso)) / 60000);
  if (minutes < 1) return "just now";
  if (minutes < 60) return `${minutes} min ago`;
  if (minutes < 60 * 24) return `${Math.round(minutes / 60)} h ago`;
  return `${Math.round(minutes / 60 / 24)} days ago`;
};

async function page(): Promise<string> {
  const [radarr, sonarr] = await Promise.all([arr("radarr"), arr("sonarr")]);
  const plexServer = plex();
  const lan = lanAddress();
  const pending = state.devices.filter((d) => d.status === "pending");
  const approved = state.devices.filter((d) => d.status === "approved");

  const serverCard = (found: Arr | null, kind: Kind) => {
    const title = kind === "radarr" ? "Movies · Radarr" : "TV shows · Sonarr";
    if (!found) return `<section><h2>${title}</h2><p class="bad">Not found on this Mac (no ~/.config/${kind === "radarr" ? "Radarr" : "Sonarr"}/config.xml).</p></section>`;
    if (found.problem) return `<section><h2>${title}</h2><p class="bad">${escape(found.problem)}</p></section>`;

    const chosen = state.defaults[kind] ?? {};
    const profiles = found.profiles
      .map((p) => `<option value="${p.id}" ${p.id === chosen.profile ? "selected" : ""}>${escape(p.name)}</option>`)
      .join("");
    const folders = found.folders
      .map((f) => `<option value="${escape(f)}" ${f === chosen.folder ? "selected" : ""}>${escape(f)}</option>`)
      .join("");

    return `<section>
      <h2>${title}</h2>
      <p class="good">Found ${escape(found.title)} ${escape(found.version)} on port ${found.port}.</p>
      <label>Quality to ask for <select name="${kind}Profile">${profiles}</select></label>
      <label>Save to <select name="${kind}Folder">${folders}</select></label>
    </section>`;
  };

  const deviceRow = (d: Device, actions: string) => `<li>
      <div><strong>${escape(d.name)}</strong> <span class="muted">${escape(d.kind)} · ${d.status === "pending" ? `asked ${ago(d.created)}` : `last seen ${ago(d.lastSeen)}`}</span></div>
      <div class="actions">${actions}</div>
    </li>`;

  const button = (d: Device, action: string, label: string, style = "") =>
    `<form method="post" action="/devices/${ref(d)}/${action}"><button class="${style}">${label}</button></form>`;

  return `<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>Marquee Hub</title>
<style>
  :root { color-scheme: dark; --gold: #ffc73d; }
  body { font: 16px/1.45 -apple-system, system-ui, sans-serif; background: #111; color: #eee; margin: 0; }
  main { max-width: 640px; margin: 0 auto; padding: 32px 20px 80px; }
  h1 { font-size: 28px; margin: 0 0 4px; } h1 span { color: var(--gold); }
  h2 { font-size: 15px; text-transform: uppercase; letter-spacing: .06em; color: #999; margin: 0 0 10px; }
  section { background: #1c1c1e; border-radius: 14px; padding: 18px; margin: 18px 0; }
  section.attention { outline: 2px solid var(--gold); }
  label { display: block; margin: 10px 0; color: #bbb; font-size: 14px; }
  select, input { display: block; width: 100%; box-sizing: border-box; margin-top: 4px; padding: 9px 10px; border-radius: 9px;
    border: 1px solid #333; background: #111; color: #eee; font: inherit; }
  button { font: inherit; padding: 8px 14px; border-radius: 9px; border: 0; background: #333; color: #eee; cursor: pointer; }
  button.primary { background: var(--gold); color: #000; font-weight: 600; }
  button.danger { background: transparent; color: #ff6b6b; }
  ul { list-style: none; padding: 0; margin: 0; } li { display: flex; justify-content: space-between; align-items: center; gap: 12px; padding: 10px 0; border-top: 1px solid #2a2a2a; }
  li:first-child { border-top: 0; } .actions { display: flex; gap: 6px; } form { margin: 0; }
  .muted { color: #888; font-size: 14px; } .good { color: #7ddc8a; } .bad { color: #ffab5e; }
  .save { position: sticky; bottom: 16px; text-align: right; }
</style></head>
<body><main>
  <h1><span>Marquee</span> Hub</h1>
  <p class="muted">On ${escape(NAME)}${lan ? `, at ${escape(lan)}:${DEVICE_PORT} on the home network` : ""}. Open Marquee on an Apple TV or iPhone on the same Wi-Fi and it will show up here.</p>

  ${pending.length ? `<section class="attention"><h2>Waiting for you</h2><ul>${pending
    .map((d) => deviceRow(d, button(d, "approve", "Approve", "primary") + button(d, "deny", "Deny")))
    .join("")}</ul></section>` : ""}

  <section><h2>Set up</h2>${approved.length ? `<ul>${approved
    .map((d) => deviceRow(d, button(d, "remove", "Remove", "danger")))
    .join("")}</ul>` : `<p class="muted">No devices yet.</p>`}</section>

  <form method="post" action="/settings">
    ${serverCard(radarr, "radarr")}
    ${serverCard(sonarr, "sonarr")}

    <section><h2>Watching · Plex</h2>${plexServer
      ? `<p class="good">Found ${escape(plexServer.name ?? "Plex Media Server")}, signed in. Devices link to it automatically.</p>`
      : `<p class="bad">Plex Media Server isn't signed in on this Mac, so devices will need to link Plex themselves.</p>`}</section>

    <section><h2>Away from home · Tailscale</h2>${tailnet.isConfigured
      ? `<p class="good">Phones get their own single-use key when they're set up, and join your tailnet as ${escape(tailnet.TAG)} without the Tailscale app.</p>`
      : `<p class="muted">Optional, for iPhones and iPads. Like Lunchbox: create ${escape(tailnet.TAG)}, an OAuth client that owns it with the
          <code>auth_keys</code> and <code>devices:core</code> scopes, and put TS_OAUTH_CLIENT_ID and TS_OAUTH_CLIENT_SECRET in the hub's .env.</p>`}
    </section>

    <div class="save"><button class="primary">Save</button></div>
  </form>
</main>
<script>
  // show new pairing requests as they arrive
  const seen = ${JSON.stringify(pending.map(ref).join(","))};
  setInterval(async () => {
    try { if ((await (await fetch("/pending")).text()) !== seen) location.reload(); } catch {}
  }, 3000);
</script>
</body></html>`;
}

const redirect = () => new Response(null, { status: 303, headers: { Location: "/" } });

async function admin(request: Request): Promise<Response> {
  const url = new URL(request.url);

  // forms on other sites can't approve devices on your behalf
  if (request.method === "POST") {
    const origin = request.headers.get("Origin");
    const host = request.headers.get("X-Forwarded-Host") ?? request.headers.get("Host");
    if (origin && origin !== "null" && new URL(origin).host !== host) return new Response("Forbidden", { status: 403 });
  }

  if (url.pathname === "/healthz") return new Response("ok");

  if (url.pathname === "/pending") {
    return new Response(state.devices.filter((d) => d.status === "pending").map(ref).join(","));
  }

  if (url.pathname === "/" && request.method === "GET") {
    return new Response(await page(), { headers: { "Content-Type": "text/html; charset=utf-8", "Cache-Control": "no-store" } });
  }

  const action = url.pathname.match(/^\/devices\/([0-9a-f]{16})\/(approve|deny|remove)$/);
  if (action && request.method === "POST") {
    const device = state.devices.find((d) => ref(d) === action[1]);

    if (device) {
      if (action[2] === "remove") {
        state.devices = state.devices.filter((d) => d !== device);

        if (device.tailnetHost && tailnet.isConfigured) {
          tailnet.removeNode(device.tailnetHost).catch((error) => console.error(`Couldn't remove ${device.tailnetHost} from Tailscale: ${error}`));
        }
      }
      else device.status = action[2] === "approve" ? "approved" : "denied";
      save();
      console.log(`${action[2]} ${device.name} (${device.kind})`);
    }

    return redirect();
  }

  if (url.pathname === "/settings" && request.method === "POST") {
    const form = await request.formData();

    for (const kind of ["radarr", "sonarr"] as const) {
      const profile = Number(form.get(`${kind}Profile`));
      const folder = form.get(`${kind}Folder`);
      if (form.has(`${kind}Profile`)) {
        state.defaults[kind] = { profile: Number.isFinite(profile) ? profile : undefined, folder: folder ? String(folder) : undefined };
      }
    }

    save();
    return redirect();
  }

  return new Response("Not found", { status: 404 });
}

// ── Bonjour ──────────────────────────────────────────────────────────────────────────────────────

// Announced with the system's dns-sd, so the hub needs no Bonjour library. The TXT record carries
// the address to use, so devices needn't resolve the service themselves.
let announcement: ReturnType<typeof Bun.spawn> | null = null;
let announced: string | null = null;

function announce() {
  const lan = lanAddress();
  const txt = `url=http://${lan}:${DEVICE_PORT}`;
  if (!lan || (txt === announced && announcement && announcement.exitCode === null)) return;

  announcement?.kill();
  announcement = Bun.spawn(
    ["/usr/bin/dns-sd", "-R", `Marquee Hub on ${NAME}`, "_marquee._tcp", "local", String(DEVICE_PORT), txt, `name=${NAME}`],
    { stdout: "ignore", stderr: "inherit" },
  );
  announced = txt;
  console.log(`Announcing _marquee._tcp with ${txt}`);
}

// ── Start ────────────────────────────────────────────────────────────────────────────────────────

Bun.serve({ hostname: ADMIN_HOST, port: ADMIN_PORT, fetch: admin });
Bun.serve({ hostname: DEVICE_HOST, port: DEVICE_PORT, fetch: devices });
console.log(`Marquee Hub: admin on ${ADMIN_HOST}:${ADMIN_PORT}, devices on ${DEVICE_HOST}:${DEVICE_PORT}`);

announce();
setInterval(announce, 60_000);

for (const signal of ["SIGTERM", "SIGINT"] as const) {
  process.on(signal, () => {
    announcement?.kill();
    process.exit(0);
  });
}
