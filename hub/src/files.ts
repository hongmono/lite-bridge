import { createHash } from "node:crypto";
import { mkdirSync, readdirSync, renameSync, rmSync, statSync } from "node:fs";
import { join } from "node:path";

const FILE_ID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;

/**
 * Clipboard files in transit. A sender uploads, then announces the file with CLIP_FILE_OFFER;
 * every receiver downloads it, so files stay until they expire instead of going on first read.
 */
export class FileStore {
  static readonly MAX_BYTES = 50 * 1024 * 1024;
  static readonly TTL_MS = 10 * 60 * 1000;
  private readonly sweeper: ReturnType<typeof setInterval>;

  constructor(private readonly dir: string) {
    mkdirSync(dir, { recursive: true, mode: 0o700 });
    this.sweep();
    this.sweeper = setInterval(() => this.sweep(), 60_000);
  }

  async upload(id: string, request: Request): Promise<Response> {
    if (!FILE_ID.test(id)) return new Response("invalid file id", { status: 400 });
    const declared = Number(request.headers.get("content-length") ?? 0);
    if (declared > FileStore.MAX_BYTES) return new Response("file too large", { status: 413 });
    if (!request.body) return new Response("empty body", { status: 400 });

    const partial = join(this.dir, `${id}.part`);
    const writer = Bun.file(partial).writer();
    const hash = createHash("sha256");
    let size = 0;
    try {
      for await (const chunk of request.body) {
        size += chunk.byteLength;
        if (size > FileStore.MAX_BYTES) throw new RangeError("file too large");
        hash.update(chunk);
        writer.write(chunk);
      }
      await writer.end();
    } catch (error) {
      await Promise.resolve(writer.end()).catch(() => {});
      rmSync(partial, { force: true });
      if (error instanceof RangeError) return new Response("file too large", { status: 413 });
      throw error;
    }
    renameSync(partial, join(this.dir, id));
    return Response.json({ ok: true, size, sha256: hash.digest("hex") });
  }

  download(id: string): Response {
    if (!FILE_ID.test(id)) return new Response("invalid file id", { status: 400 });
    const file = Bun.file(join(this.dir, id));
    if (!existsAndFresh(join(this.dir, id))) return new Response("not found", { status: 404 });
    return new Response(file, { headers: { "content-type": "application/octet-stream", "cache-control": "no-store" } });
  }

  has(id: string) {
    return FILE_ID.test(id) && existsAndFresh(join(this.dir, id));
  }

  sweep(now = Date.now()) {
    for (const name of readdirSync(this.dir)) {
      const path = join(this.dir, name);
      if (!existsAndFresh(path, now)) rmSync(path, { force: true });
    }
  }

  close() {
    clearInterval(this.sweeper);
  }
}

function existsAndFresh(path: string, now = Date.now()) {
  try {
    return now - statSync(path).mtimeMs < FileStore.TTL_MS;
  } catch {
    return false;
  }
}
