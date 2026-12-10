import { ConfigError, ConfigStore, isPlatform, PLATFORMS } from "./config";
import { startHub } from "./hub";
import { loadOrCreateTls } from "./tls";

const USAGE = `lite-bridge-hub

  serve                                   Start the hub (devices join from their app)
  device add <id> --platform mac|windows|android [--label <label>]
  device rotate <id>                      Issue a new token, revoking the old one
  device remove <id>
  device list

Environment:
  LITEBRIDGE_HOST      bind address (default 127.0.0.1)
  LITEBRIDGE_PORT      port (default 18420)
  LITEBRIDGE_DATA_DIR  directory holding config.json and the TLS certificate (default ./data)
  LITEBRIDGE_ENROLLMENT  "open" (default): any device that reaches the hub may join; "closed": only device add
`;

function option(args: string[], name: string) {
  const index = args.indexOf(name);
  return index >= 0 ? args[index + 1] : undefined;
}

function main(argv: string[]) {
  const dataDir = process.env.LITEBRIDGE_DATA_DIR ?? "./data";
  const store = ConfigStore.inDataDir(dataDir);
  const [command, sub, id] = argv;

  if (command === "serve") {
    const hostname = process.env.LITEBRIDGE_HOST ?? "127.0.0.1";
    const port = Number(process.env.LITEBRIDGE_PORT ?? 18420);
    const tls = loadOrCreateTls(dataDir);
    const openEnrollment = process.env.LITEBRIDGE_ENROLLMENT !== "closed";
    const hub = startHub({ hostname, port, store, tls, openEnrollment });
    const count = store.load().devices.length;
    console.log(`lite-bridge hub listening on https://${hostname}:${hub.port} with ${count} device(s); config ${store.path}`);
    console.log(`certificate fingerprint ${tls.fingerprint}`);
    console.log(openEnrollment ? "devices join by entering this hub's address in their app" : "enrollment closed: add devices with `device add`");
    return;
  }

  if (command === "device" && sub === "list") {
    for (const d of store.load().devices) console.log(`${d.id}\t${d.platform}\t${d.label}\tissued ${d.tokenIssuedAt}`);
    return;
  }

  if (command === "device" && (sub === "add" || sub === "rotate") && id) {
    const platform = option(argv, "--platform");
    if (sub === "add" && !isPlatform(platform)) throw new ConfigError(`--platform must be ${PLATFORMS.join(", ")}`);
    const token = store.issueToken(id, isPlatform(platform) ? platform : "mac", option(argv, "--label"), sub === "rotate");
    console.error(`token for ${id} (shown once, store it in the device's app):`);
    console.log(token);
    return;
  }

  if (command === "device" && sub === "remove" && id) {
    store.remove(id);
    console.log(`removed ${id}`);
    return;
  }

  console.log(USAGE);
  process.exitCode = command ? 2 : 0;
}

try {
  main(process.argv.slice(2));
} catch (error) {
  if (!(error instanceof ConfigError)) throw error;
  console.error(error.message);
  process.exit(1);
}
