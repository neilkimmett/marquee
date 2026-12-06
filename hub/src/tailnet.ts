// Mints Tailscale keys for phones, the way Lunchbox does: an OAuth client (which doesn't expire)
// creates a single-use, preauthorized key per device, tagged so the tailnet policy can limit it to
// the servers' ports. Tagged devices don't expire either. Removing a device on the hub's page
// removes its node too.
//
// Set TS_OAUTH_CLIENT_ID and TS_OAUTH_CLIENT_SECRET in the hub's .env. The client needs the
// `auth_keys` and `devices:core` scopes and must own the tag (TS_APP_TAG, default tag:marquee-app).

const API = process.env.TS_API_URL ?? "https://api.tailscale.com";
const CLIENT_ID = process.env.TS_OAUTH_CLIENT_ID ?? "";
const CLIENT_SECRET = process.env.TS_OAUTH_CLIENT_SECRET ?? "";

export const TAG = process.env.TS_APP_TAG ?? "tag:marquee-app";
export const isConfigured = Boolean(CLIENT_ID && CLIENT_SECRET);

/** The only node names the hub will mint for or remove: what Marquee picks for itself. */
export const tailnetHost = (value: unknown): string | null =>
  typeof value === "string" && /^marquee-[a-z0-9]{8,32}$/.test(value) ? value : null;

let token: { value: string; until: number } | undefined;

async function send(path: string, init: RequestInit): Promise<Response> {
  const response = await fetch(API + path, { ...init, redirect: "error", signal: AbortSignal.timeout(10_000) });
  if (!response.ok) throw new Error(`Tailscale ${init.method ?? "GET"} ${path}: HTTP ${response.status}`);
  return response;
}

async function accessToken(): Promise<string> {
  if (token && Date.now() < token.until) return token.value;

  const response = await send("/api/v2/oauth/token", {
    method: "POST",
    body: new URLSearchParams({ client_id: CLIENT_ID, client_secret: CLIENT_SECRET, grant_type: "client_credentials" }),
  });
  const data = (await response.json()) as { access_token?: string; expires_in?: number };
  if (!data.access_token || !data.expires_in) throw new Error("Tailscale returned no access token");

  // a minute's margin, so a token never expires mid-request
  token = { value: data.access_token, until: Date.now() + Math.max(0, data.expires_in * 1000 - 60_000) };
  return token.value;
}

async function api(path: string, method: string, body?: unknown): Promise<Response> {
  return send(path, {
    method,
    headers: { Authorization: `Bearer ${await accessToken()}`, "Content-Type": "application/json" },
    ...(body === undefined ? {} : { body: JSON.stringify(body) }),
  });
}

/** A single-use key, good for ten minutes: long enough for the phone to join right away. */
export async function mintKey(device: string): Promise<string> {
  const response = await api("/api/v2/tailnet/-/keys", "POST", {
    capabilities: { devices: { create: { reusable: false, ephemeral: false, preauthorized: true, tags: [TAG] } } },
    expirySeconds: 600,
    description: `marquee ${device}`.replace(/[^A-Za-z0-9 -]/g, "").slice(0, 50),
  });
  const data = (await response.json()) as { key?: string };
  if (!data.key) throw new Error("Tailscale returned no key");
  return data.key;
}

/** Removes the node a device joined as, only if it carries Marquee's tag. */
export async function removeNode(host: string): Promise<void> {
  if (!tailnetHost(host)) return;

  const response = await api("/api/v2/tailnet/-/devices", "GET");
  const { devices = [] } = (await response.json()) as { devices?: { id: string; hostname: string; tags?: string[] }[] };

  for (const device of devices) {
    if (device.hostname === host && device.tags?.includes(TAG)) {
      await api(`/api/v2/device/${encodeURIComponent(device.id)}`, "DELETE");
    }
  }
}
