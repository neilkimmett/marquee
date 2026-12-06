// Tailscale keys for phones, from Pantry's tailnet service on this Mac. Pantry holds the Tailscale
// OAuth client and mints a single-use, preauthorized key per device, tagged so the tailnet policy
// can limit it to the servers' ports. Tagged devices don't expire. Removing a device on the hub's
// page removes its node too.
//
// Nothing to configure here: pantry.toml has a [tailnet] section, so Pantry starts the hub with
// PANTRY_TAILNET_URL and PANTRY_TAILNET_TOKEN. The token only works for Marquee's tag and its
// `marquee-…` node names. On the Mac: `pantry tailnet` shows the state, `pantry tailnet check
// marquee` proves a key can be minted.

const URL_ = (process.env.PANTRY_TAILNET_URL ?? "").replace(/\/$/, "");
const TOKEN = process.env.PANTRY_TAILNET_TOKEN ?? "";

/** Matches [tailnet] in pantry.toml; shown on the hub's page. */
export const TAG = "tag:marquee-app";
export const isConfigured = Boolean(URL_ && TOKEN);

/** The only node names the hub will ask for or remove: what Marquee picks for itself. */
export const tailnetHost = (value: unknown): string | null =>
  typeof value === "string" && /^marquee-[a-z0-9]{8,32}$/.test(value) ? value : null;

async function send(path: string, method: string, body?: unknown): Promise<Response> {
  const response = await fetch(URL_ + path, {
    method,
    headers: { Authorization: `Bearer ${TOKEN}`, "Content-Type": "application/json" },
    ...(body === undefined ? {} : { body: JSON.stringify(body) }),
    redirect: "error",
    signal: AbortSignal.timeout(15_000),
  });
  if (!response.ok) {
    const detail = ((await response.json().catch(() => ({}))) as { message?: string }).message;
    throw new Error(`Pantry tailnet ${method} ${path}: HTTP ${response.status}${detail ? `, ${detail}` : ""}`);
  }
  return response;
}

/** A single-use key, good for ten minutes: long enough for the phone to join right away. */
export async function mintKey(device: string): Promise<string> {
  const response = await send("/v1/keys", "POST", { description: device, expirySeconds: 600 });
  const data = (await response.json()) as { key?: string };
  if (!data.key) throw new Error("Pantry returned no key");
  return data.key;
}

/** Removes the node a device joined as. Pantry only removes it if it carries Marquee's tag. */
export async function removeNode(host: string): Promise<void> {
  if (!tailnetHost(host)) return;
  await send("/v1/nodes/remove", "POST", { hosts: [host] });
}
