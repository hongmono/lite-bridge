import { createHash, randomBytes } from "node:crypto";
import { existsSync, mkdirSync, readFileSync, renameSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";

export const PLATFORMS = ["mac", "windows", "android"] as const;
export type Platform = (typeof PLATFORMS)[number];
export const isPlatform = (value: unknown): value is Platform => PLATFORMS.includes(value as Platform);
const DEFAULT_LABEL: Record<Platform, string> = { mac: "Mac", windows: "PC", android: "Android" };

export type Device = {
  id: string;
  label: string;
  platform: Platform;
  tokenSha256: string;
  tokenIssuedAt: string;
};

export type HubConfig = { version: 1; devices: Device[] };

export class ConfigError extends Error {}

const DEVICE_ID = /^[A-Za-z0-9._-]{1,64}$/;
const SHA256_HEX = /^[0-9a-f]{64}$/;

export const hashToken = (token: string) => createHash("sha256").update(token).digest("hex");
export const generateToken = () => randomBytes(32).toString("base64url");

function parseDevice(raw: unknown): Device {
  if (!raw || typeof raw !== "object") throw new ConfigError("device must be an object");
  const d = raw as Record<string, unknown>;
  if (typeof d.id !== "string" || !DEVICE_ID.test(d.id)) throw new ConfigError(`invalid device id: ${String(d.id)}`);
  if (!isPlatform(d.platform)) throw new ConfigError(`${d.id}: platform must be ${PLATFORMS.join(", ")}`);
  if (typeof d.tokenSha256 !== "string" || !SHA256_HEX.test(d.tokenSha256)) throw new ConfigError(`${d.id}: invalid tokenSha256`);
  const label = typeof d.label === "string" && d.label.trim() ? d.label.trim().slice(0, 80) : d.id;
  const tokenIssuedAt = typeof d.tokenIssuedAt === "string" ? d.tokenIssuedAt : new Date(0).toISOString();
  return { id: d.id, label, platform: d.platform, tokenSha256: d.tokenSha256, tokenIssuedAt };
}

export function parseConfig(raw: unknown): HubConfig {
  if (!raw || typeof raw !== "object" || !Array.isArray((raw as { devices?: unknown }).devices)) {
    throw new ConfigError("config requires a devices array");
  }
  const devices = (raw as { devices: unknown[] }).devices.map(parseDevice);
  const ids = new Set<string>();
  const hashes = new Set<string>();
  for (const d of devices) {
    if (ids.has(d.id)) throw new ConfigError(`duplicate device id: ${d.id}`);
    if (hashes.has(d.tokenSha256)) throw new ConfigError("device tokens must be unique");
    ids.add(d.id);
    hashes.add(d.tokenSha256);
  }
  return { version: 1, devices };
}

export class ConfigStore {
  constructor(readonly path: string) {}

  static inDataDir(dataDir: string) {
    return new ConfigStore(join(dataDir, "config.json"));
  }

  load(): HubConfig {
    if (!existsSync(this.path)) return { version: 1, devices: [] };
    return parseConfig(JSON.parse(readFileSync(this.path, "utf8")));
  }

  save(config: HubConfig) {
    mkdirSync(dirname(this.path), { recursive: true, mode: 0o700 });
    const temporary = `${this.path}.${process.pid}.tmp`;
    writeFileSync(temporary, `${JSON.stringify(config, null, 2)}\n`, { mode: 0o600 });
    renameSync(temporary, this.path);
  }

  issueToken(id: string, platform: Platform, label: string | undefined, replace: boolean): string {
    if (!DEVICE_ID.test(id)) throw new ConfigError("device id must contain 1-64 letters, numbers, dots, underscores, or hyphens");
    const config = this.load();
    const existing = config.devices.find((d) => d.id === id);
    if (existing && !replace) throw new ConfigError(`device ${id} already exists; use rotate`);
    if (!existing && replace) throw new ConfigError(`device ${id} does not exist`);
    const token = generateToken();
    const device: Device = {
      id,
      label: label?.trim() || existing?.label || id,
      platform: existing?.platform ?? platform,
      tokenSha256: hashToken(token),
      tokenIssuedAt: new Date().toISOString(),
    };
    this.save({ version: 1, devices: [...config.devices.filter((d) => d.id !== id), device] });
    return token;
  }

  /** Registers a device that asked to join, deriving a readable unique id from its label. */
  enroll(label: string, platform: Platform): { device: Device; token: string } {
    const clean = label.trim().slice(0, 80) || DEFAULT_LABEL[platform];
    const base = clean.normalize("NFKD").toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-+|-+$/g, "").slice(0, 40) || platform;
    const config = this.load();
    const taken = new Set(config.devices.map((d) => d.id));
    let id = base;
    for (let n = 2; taken.has(id); n++) id = `${base}-${n}`;
    const token = generateToken();
    const device: Device = { id, label: clean, platform, tokenSha256: hashToken(token), tokenIssuedAt: new Date().toISOString() };
    this.save({ version: 1, devices: [...config.devices, device] });
    return { device, token };
  }

  rename(id: string, label: string) {
    const config = this.load();
    const clean = label.trim().slice(0, 80);
    if (!clean) throw new ConfigError("label must not be empty");
    if (!config.devices.some((d) => d.id === id)) throw new ConfigError(`device ${id} does not exist`);
    this.save({ version: 1, devices: config.devices.map((d) => (d.id === id ? { ...d, label: clean } : d)) });
  }

  remove(id: string) {
    const config = this.load();
    if (!config.devices.some((d) => d.id === id)) throw new ConfigError(`device ${id} does not exist`);
    this.save({ version: 1, devices: config.devices.filter((d) => d.id !== id) });
  }
}
