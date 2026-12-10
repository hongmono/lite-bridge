# LiteBridge protocol

LiteBridge connects Macs, Windows PCs and Android phones through a small hub. The hub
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

A device joins by sending its name and platform: `mac`, `windows` or `android`. A hub from before Windows support answers `windows` with `400`. The hub picks a device ID from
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

Each ping wakes the phone's radio, so the interval sets most of the idle
battery cost. The hub closes a socket that is silent for 360 seconds and says so
in `HELLO` (`idleTimeout`, in seconds). The Android app pings every 270 seconds
once a `HELLO` carried `idleTimeout` of at least 330, and every 60 seconds
against an older hub, which closes silent sockets after 150 seconds. The Mac and
Windows apps ping every 60 seconds.

### Screen off

The Android app closes its socket 15 seconds after the screen turns off, unless
another device is controlling it, and connects again as soon as the screen turns
on, the phone unlocks or the app opens. While its screen is off the phone shows
as offline and cannot be controlled.

A frame the phone sends while its screen is off (an OTP, a share, a copy) opens a
short socket without `pending`, sends the frame after `HELLO`, and closes it.

A lasting connection opens `/v1/ws?pending=1`. The hub then remembers that this
device wants the clipboard it misses while offline. For such a device, the hub
keeps the latest `CLIP_TEXT` or `CLIP_FILE_OFFER` sent to it (honouring `to`)
while it is offline, and sends it right after `HELLO` on its next `pending=1`
connection. It keeps one item per device, in memory, for at most 10 minutes (the
file lifetime), and drops a file offer whose file is gone. It never keeps OTP or
control frames. It drops the item when the device itself sends a clip, since that
copy is newer, and when the device is removed. A Mac, a Windows PC or an Android
build from before this change never sends `pending=1` and gets nothing kept.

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
the set of connected or registered devices changes. Older hubs leave out
`idleTimeout`. `peers` lists the other
connected devices. `devices` lists every registered device, the receiver
included, with its online state:

```json
{ "type": "HELLO", "protocol": 2, "deviceId": "macbook",
  "peers": [{ "id": "fold8", "label": "Z Fold8", "platform": "android" }],
  "devices": [{ "id": "macbook", "label": "MacBook Pro", "platform": "mac", "online": true },
              { "id": "fold8", "label": "Z Fold8", "platform": "android", "online": true }],
  "idleTimeout": 360 }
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

`CONTROL_MODE` opens or closes an input route from the sender (the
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

### Binary frames (input)

Input events are fixed-length big-endian packets. The hub never parses them. A
binary frame from a controller goes to its current target, and a binary frame
from a target goes back to its controller. Without a route the hub drops it.

| Type byte | Event | Payload | Size |
| --- | --- | --- | --- |
| `0x01` | MOUSE_MOVE | dx Int16, dy Int16 | 5 |
| `0x02` | MOUSE_BUTTON | button UInt8 (1 left, 2 right, 3 middle), action UInt8 (0 up, 1 down) | 3 |
| `0x03` | MOUSE_SCROLL | horizontal Int16 (positive right), vertical Int16 (positive up), in wheel steps | 5 |
| `0x04` | KEY_EVENT | HID usage UInt16, modifiers UInt8, action UInt8 (0 up, 1 down) | 5 |
| `0x05` | PHONE_KEY | Android `KeyEvent` keycode UInt16 | 3 |
| `0x7E` | ARRIVALS (phone to controller) | moves UInt32, gaps over 30, 60 and 100 ms UInt16 each, longest gap UInt16 (ms) | 13 |
| `0x7F` | PROBE | sender clock UInt64 (ns), 4 reserved bytes | 13 |

`KEY_EVENT` carries a USB HID keyboard usage and the HID modifier byte (bit 0
left Ctrl, 1 left Shift, 2 left Alt, 3 left Meta). Usage 0 changes only the
modifiers. The Mac maps Command to Ctrl, Option to Alt, and Control to Meta, so
Mac shortcuts such as ⌘C act as Ctrl+C on the phone. It sends Meta only together
with a key, because Android opens its app drawer when Meta is pressed and
released alone. The language key the user picks is sent as Shift+Space, Samsung
Keyboard's language switch.

`PHONE_KEY` asks the phone to press and release an Android key that a keyboard
lacks, such as Home (3), Back (4), Recents (187) or a volume key. The Shizuku
shell process injects it through the input manager instead of the virtual
keyboard. The Mac sends it for the phone shortcuts the user binds in settings.
A phone without this packet type ignores it.

The Mac sums mouse movement and sends at most one `MOUSE_MOVE` every 8 ms. A
high-rate mouse would otherwise send up to a thousand packets a second, which a
mobile network delivers in bursts and the pointer then stutters.

The phone answers a `PROBE` by sending the same 13 bytes back. The Mac puts a
session number in the 4 reserved bytes and drops replies from an earlier
session, such as one from a phone it just switched away from. The Mac measures
the round trip through the hub to report input latency. The phone then sends
`ARRIVALS`: how evenly movement has reached it since control began. Gaps over
500 ms count as the user resting the mouse and are left out. The Mac shows both
in its menu after control ends.

While controlled, the phone holds a low-latency Wi-Fi lock. Without it, Wi-Fi
power save lets the router hold packets for the phone for up to about 100 ms.

The phone turns packets into reports of a virtual USB keyboard and mouse that the
Shizuku shell process creates through `/dev/uhid`. Android treats it as real
hardware: it draws the pointer, and the phone's keyboard app composes Korean.

### UDP movement

When a route starts, the hub sends `CONTROL_MODE` with `active: true` to both
sides, carrying `udp: { "token": "<16 random bytes, base64>", "port": 18420 }`.
The token lives as long as the route. Datagrams go to the hub's port over UDP.

| Kind | Datagram after the token | Sender |
| --- | --- | --- |
| `0x10` HELLO | kind, role UInt8 (1 controller, 2 target) | both, every 1 to 5 s; the hub echoes it as the ack and learns the sender's address |
| `0x11` MOUSE_TOTAL | kind, sequence UInt32, total x Int32, total y Int32 | controller |

`MOUSE_TOTAL` carries the movement since control began, not a delta. The phone
applies only a sequence number above the last one it applied, so a lost datagram
is made up by the next one and a late one is dropped. The hub relays only
datagrams with a live token. Until the phone's hello arrives, it relays the
datagram without the token over the phone's WebSocket. The Mac sends movement
over UDP only after its own hello was echoed. Keys, buttons and scrolling stay on
the WebSocket, and the Mac sends the latest `MOUSE_TOTAL` there first so that a
click lands where the pointer is. The phone ignores whichever copy arrives
second. The Mac settings can turn UDP off.

## Clipboard echo prevention

A device that applies a remote clipboard value records its SHA-256 for 3
seconds. When its own clipboard watcher fires with a hash in that set, it does
not send the value back. The hub never relays a frame to its sender.
