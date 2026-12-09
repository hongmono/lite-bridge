# LiteBridge protocol

LiteBridge connects one Mac and one Android phone through a small hub. The hub
runs anywhere both devices can reach: the Mac itself, a home server, or a VM on
the tailnet. Both apps are clients of the hub. The hub never parses clipboard
contents or input events. It authenticates devices and relays frames.

```
Mac app ──WSS──┐
               ├── hub (:18420, TLS) ── config.json (device token hashes), tls.crt, tls.key
Android app ───┘
```

The protocol version is `2`. The hub reports it in `/health`, in the enrollment
reply and in `HELLO`. A client that sees another version stops and asks the user
to update. Version 1 (plain HTTP, tokens issued by hand) is not compatible.

## TLS

The hub serves HTTPS and WSS only. On first start it creates a self-signed
ECDSA P-256 certificate in its data directory and prints its fingerprint, the
SHA-256 of the certificate's DER bytes. Clients pin that fingerprint when they
enroll (trust on first use) and refuse any other certificate afterwards. They do
not check the host name, so the same pin works for a Tailscale IP and a MagicDNS
name. TLS protects the link between a device and the hub. The hub itself sees
every frame in plaintext, so run it on a machine you trust.

## Enrollment and authentication

A device joins by sending its name and platform. The hub picks a device ID from
the name, issues a random token, and stores only the token's SHA-256 in
`config.json`. The user never sees the token.

```http
POST /v1/enroll
{"label": "Galaxy Z Fold8", "platform": "android"}

200 {"protocol": 2, "deviceId": "galaxy-z-fold8", "label": "Galaxy Z Fold8", "token": "…"}
```

Enrollment is open by default. Every connected device receives `DEVICE_JOINED`
and shows a notification, so a device the user does not recognize is visible
right away. Set `LITEBRIDGE_ENROLLMENT=closed` to refuse enrollment (`403`) and
add devices only with the CLI.

Every other request carries `Authorization: Bearer <device token>`. A removed or
rotated token is rejected (`401`), and the hub closes that device's open socket
with code `4401`. Clients treat both as final: they stop reconnecting and do not
enroll again by themselves.

The CLI still manages devices directly:

```sh
lite-bridge-hub device add macbook --platform mac --label "MacBook Pro"
lite-bridge-hub device rotate macbook
lite-bridge-hub device remove macbook
lite-bridge-hub device list
```

The CLI edits `config.json`. A running hub checks the file every second and
reloads it when it changes.

## HTTP endpoints

| Method | Path | Auth | Purpose |
| --- | --- | --- | --- |
| GET | `/health` | none | `{"ok":true,"protocol":2}` |
| POST | `/v1/enroll` | none | Register a device and get its token (see above) |
| GET | `/v1/ws` | device | WebSocket upgrade |
| POST | `/v1/files/{id}` | device | Upload a clipboard file (raw body, at most 50 MiB) |
| GET | `/v1/files/{id}` | device | Download a clipboard file |

`{id}` is a lowercase UUID. The upload answers `{"ok":true,"size":…,"sha256":"…"}`.
Files stay on the hub for 10 minutes so every device can download them, then
the hub deletes them.

## WebSocket

One socket per device. A second connection from the same device replaces the
first, and the hub closes the old one with code `4000`.

Clients send a WebSocket ping every 60 seconds. The design draft used 10
seconds, but each ping wakes the phone's radio, so the interval sets most of the
idle battery cost. The hub closes a socket that is silent for 150 seconds.

Clients reconnect with exponential backoff: 1, 2, 4, 8,
then 15 seconds.

### Text frames (JSON)

Each frame is a JSON object with a `type`. The hub accepts only the types below
and drops anything else. It adds `from` (the sender's device ID). A frame
without `to` goes to every other connected device. A frame with `to` (a device
ID or an array of IDs) goes only to those devices, and the hub strips `to`.

```json
{ "type": "OTP_DETECTED", "code": "482910", "ts": 1733700010000, "to": ["macbook"] }
```

`HELLO` comes from the hub only, right after the connection opens and whenever
the set of connected or registered devices changes. `peers` lists the other
connected devices. `devices` lists every registered device, the receiver
included, with its online state:

```json
{ "type": "HELLO", "protocol": 2, "deviceId": "macbook",
  "peers": [{ "id": "fold8", "label": "Z Fold8", "platform": "android" }],
  "devices": [{ "id": "macbook", "label": "MacBook Pro", "platform": "mac", "online": true },
              { "id": "fold8", "label": "Z Fold8", "platform": "android", "online": true }] }
```

`DEVICE_JOINED` comes from the hub when a new device enrolls:

```json
{ "type": "DEVICE_JOINED", "device": { "id": "tab-s9", "label": "Tab S9", "platform": "android" } }
```

Any device can manage the hub's device list. The hub applies these frames and
does not relay them. A new `HELLO` reflects the change.

```json
{ "type": "DEVICE_RENAME", "label": "Work Mac" }
{ "type": "DEVICE_REMOVE", "id": "fold8" }
```

`DEVICE_RENAME` renames the sender. `DEVICE_REMOVE` revokes any device,
including the sender.

`CLIP_TEXT` carries copied text. Text is limited to 256 KiB of UTF-8.

```json
{ "type": "CLIP_TEXT", "id": "550e8400-e29b-41d4-a716-446655440000", "sha256": "e3b0c442…", "text": "copied text", "ts": 1733700000000 }
```

`OTP_DETECTED` carries a verification code the phone extracted from a
notification. The Mac copies the code, shows a banner, and clears the clipboard
after 60 seconds if it still holds the code.

```json
{ "type": "OTP_DETECTED", "code": "482910", "sourceApp": "com.samsung.android.messaging", "ts": 1733700010000 }
```

`CLIP_FILE_OFFER` announces a file the sender already uploaded to
`/v1/files/{id}`. `filename` comes from another device: receivers must strip any
path from it before saving.

```json
{ "type": "CLIP_FILE_OFFER", "id": "660e8400-…", "sha256": "9f86d081…", "filename": "architecture.pdf", "mimeType": "application/pdf", "size": 2457600, "ts": 1733700005000 }
```

`CONTROL_MODE` (Phase 3) opens or closes an input route from the sender (the
controller) to one `target` device. The hub keeps at most one controller per
target: a new controller takes the target over, and the previous one receives
`active: false` with `reason: "taken_over"`. When either side disconnects, the
hub ends the route and tells the other side (`controller_disconnected` or
`target_disconnected`). Asking for a device that is not connected returns
`active: false` with `reason: "target_unavailable"` to the sender.

```json
{ "type": "CONTROL_MODE", "active": true, "target": "fold8" }
```

The target receives the same frame with `from` set to the controller.

### Binary frames (input, Phase 3)

Input events are fixed-length big-endian packets. The hub never parses them. A
binary frame from a controller goes to its current target, and a binary frame
from a target goes back to its controller. Without a route the hub drops it.

| Type byte | Event | Payload | Size |
| --- | --- | --- | --- |
| `0x01` | MOUSE_MOVE | dx Int16, dy Int16 | 5 |
| `0x02` | MOUSE_BUTTON | button UInt8 (1 left, 2 right, 3 middle), action UInt8 (0 up, 1 down) | 3 |
| `0x03` | MOUSE_SCROLL | vx Int16, vy Int16 | 5 |
| `0x04` | KEY_EVENT | HID usage UInt16, modifiers UInt8, action UInt8 | 5 |
| `0x7F` | PROBE | sequence UInt32, sender clock UInt64 (ms) | 13 |

The phone answers a `PROBE` by sending the same 13 bytes back. The Mac measures
the round trip through the hub to report input latency.

## Clipboard echo prevention

A device that applies a remote clipboard value records its SHA-256 for 3
seconds. When its own clipboard watcher fires with a hash in that set, it does
not send the value back. The hub never relays a frame to its sender.
