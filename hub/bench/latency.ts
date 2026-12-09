// Measures input-channel round trip: sender -> hub -> echo peer -> hub -> sender, with 13-byte PROBE frames.
// Without HUB_URL it starts an in-process hub, which bounds the relay cost alone. With HUB_URL,
// MAC_TOKEN, PHONE_TOKEN and PHONE_ID (default bench-phone) it measures a running hub, e.g. one across Tailscale.
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { ConfigStore } from "../src/config";
import { startHub } from "../src/hub";

const count = Number(process.argv[2] ?? 2000);
const intervalMs = Number(process.argv[3] ?? 2);
const external = process.env.HUB_URL;
const dir = external ? undefined : mkdtempSync(join(tmpdir(), "lite-bridge-bench-"));
const store = dir ? ConfigStore.inDataDir(dir) : undefined;
const macToken = process.env.MAC_TOKEN ?? store!.issueToken("mac", "mac", undefined, false);
const phoneToken = process.env.PHONE_TOKEN ?? store!.issueToken("phone", "android", undefined, false);
const hub = store ? startHub({ hostname: "127.0.0.1", port: 0, store, log: () => {} }) : undefined;
const hubUrl = external ?? `ws://127.0.0.1:${hub!.port}/v1/ws`;

const connect = (token: string) =>
  new Promise<WebSocket>((resolve, reject) => {
    const ws = new WebSocket(hubUrl, { headers: { Authorization: `Bearer ${token}` } } as never);
    ws.binaryType = "arraybuffer";
    ws.onopen = () => resolve(ws);
    ws.onerror = reject;
  });

const mac = await connect(macToken);
const phone = await connect(phoneToken);
phone.onmessage = (e) => typeof e.data !== "string" && phone.send(e.data);

const sentAt = new Map<number, number>();
const rtts: number[] = [];
const done = new Promise<void>((resolve) => {
  mac.onmessage = (e) => {
    if (typeof e.data === "string") return;
    const seq = new DataView(e.data as ArrayBuffer).getUint32(1);
    rtts.push(performance.now() - sentAt.get(seq)!);
    if (rtts.length === count) resolve();
  };
});
const phoneId = process.env.PHONE_ID ?? (external ? "bench-phone" : "phone");
mac.send(JSON.stringify({ type: "CONTROL_MODE", active: true, target: phoneId }));
await Bun.sleep(200);
for (let seq = 0; seq < count; seq++) {
  const frame = new DataView(new ArrayBuffer(13));
  frame.setUint8(0, 0x7f);
  frame.setUint32(1, seq);
  frame.setBigUint64(5, BigInt(Date.now()));
  sentAt.set(seq, performance.now());
  mac.send(frame.buffer);
  if (intervalMs) await Bun.sleep(intervalMs);
}
await done;
rtts.sort((a, b) => a - b);
const pct = (p: number) => rtts[Math.min(rtts.length - 1, Math.floor((p / 100) * rtts.length))]!.toFixed(3);
console.log(`${external ?? "in-process hub"} probes=${count} interval=${intervalMs}ms round trip (ms): p50=${pct(50)} p90=${pct(90)} p99=${pct(99)} max=${pct(100)}`);
mac.close();
phone.close();
hub?.stop();
if (dir) rmSync(dir, { recursive: true, force: true });
