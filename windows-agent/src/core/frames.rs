use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use sha2::{Digest, Sha256};

/// The hub protocol this client speaks; HELLO carries the hub's.
pub const PROTOCOL_VERSION: i64 = 2;
pub const MAX_TEXT_BYTES: usize = 256 * 1024;
pub const MAX_FILE_BYTES: u64 = 50 * 1024 * 1024;

#[derive(Clone, Debug, PartialEq, Eq, Deserialize)]
pub struct Peer {
    pub id: String,
    pub label: String,
    pub platform: String,
}

/// A device registered on the hub, as the settings window lists it.
#[derive(Clone, Debug, PartialEq, Eq, Deserialize)]
pub struct DeviceInfo {
    pub id: String,
    pub label: String,
    pub platform: String,
    pub online: bool,
}

impl DeviceInfo {
    pub fn is_phone(&self) -> bool {
        self.platform == "android"
    }
}

#[derive(Clone, Debug, PartialEq, Eq, Deserialize)]
pub struct ClipText {
    pub id: String,
    pub sha256: String,
    pub text: String,
    pub ts: i64,
    pub from: Option<String>,
}

impl ClipText {
    pub fn new(text: String) -> Self {
        ClipText {
            id: new_id(),
            sha256: sha256_hex(text.as_bytes()),
            text,
            ts: now_ms(),
            from: None,
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct OtpDetected {
    pub code: String,
    pub source_app: Option<String>,
    pub ts: i64,
    pub from: Option<String>,
}

#[derive(Clone, Debug, PartialEq, Eq, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct FileOffer {
    pub id: String,
    pub sha256: String,
    pub filename: String,
    pub mime_type: String,
    pub size: u64,
    pub ts: i64,
    pub from: Option<String>,
}

impl FileOffer {
    /// The peer chose the name, so keep only a last path component Windows can create.
    pub fn safe_filename(&self) -> String {
        super::names::safe_filename(&self.filename, &self.id)
    }
}

/// The hub's UDP relay for one control session: its port and the session's random token (base64).
#[derive(Clone, Debug, PartialEq, Eq, Deserialize)]
pub struct UdpOffer {
    pub token: String,
    pub port: u16,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Inbound {
    Hello {
        protocol: i64,
        device_id: String,
        peers: Vec<Peer>,
        devices: Vec<DeviceInfo>,
    },
    DeviceJoined(Peer),
    ClipText(ClipText),
    Otp(OtpDetected),
    FileOffer(FileOffer),
    /// Control of `target` by the device `from` began or ended; `reason` says why it ended.
    ControlMode {
        active: bool,
        target: String,
        from: String,
        reason: Option<String>,
        udp: Option<UdpOffer>,
    },
}

impl Inbound {
    /// None for frames this client does not handle or that fail validation.
    pub fn parse(text: &str) -> Option<Inbound> {
        let value: Value = serde_json::from_str(text).ok()?;
        let take = |v: Value| -> Option<_> { Some(v) };
        match value.get("type")?.as_str()? {
            "HELLO" => {
                #[derive(Deserialize)]
                #[serde(rename_all = "camelCase")]
                struct Hello {
                    protocol: Option<i64>,
                    device_id: String,
                    peers: Vec<Peer>,
                    devices: Option<Vec<DeviceInfo>>,
                }
                let h: Hello = serde_json::from_value(take(value)?).ok()?;
                Some(Inbound::Hello {
                    protocol: h.protocol.unwrap_or(1),
                    device_id: h.device_id,
                    peers: h.peers,
                    devices: h.devices.unwrap_or_default(),
                })
            }
            "DEVICE_JOINED" => {
                #[derive(Deserialize)]
                struct Joined {
                    device: Peer,
                }
                serde_json::from_value::<Joined>(value)
                    .ok()
                    .map(|j| Inbound::DeviceJoined(j.device))
            }
            "CLIP_TEXT" => {
                let clip: ClipText = serde_json::from_value(value).ok()?;
                (clip.text.len() <= MAX_TEXT_BYTES).then_some(Inbound::ClipText(clip))
            }
            "CLIP_FILE_OFFER" => {
                let offer: FileOffer = serde_json::from_value(value).ok()?;
                (is_uuid(&offer.id) && offer.size <= MAX_FILE_BYTES)
                    .then_some(Inbound::FileOffer(offer))
            }
            "CONTROL_MODE" => {
                #[derive(Deserialize)]
                struct Control {
                    active: bool,
                    target: String,
                    from: String,
                    reason: Option<String>,
                    udp: Option<UdpOffer>,
                }
                let c: Control = serde_json::from_value(value).ok()?;
                Some(Inbound::ControlMode {
                    active: c.active,
                    target: c.target,
                    from: c.from,
                    reason: c.reason,
                    udp: c.udp,
                })
            }
            "OTP_DETECTED" => {
                let otp: OtpDetected = serde_json::from_value(value).ok()?;
                let digits = otp.code.len();
                ((4..=8).contains(&digits) && otp.code.bytes().all(|b| b.is_ascii_digit()))
                    .then_some(Inbound::Otp(otp))
            }
            _ => None,
        }
    }
}

/// Text frames this device sends.
#[derive(Clone, Debug, PartialEq, Eq, Serialize)]
pub enum Outbound {
    ClipText(ClipTextOut),
    FileOffer(FileOfferOut),
    Rename { label: String },
    Remove { id: String },
    Control { active: bool, target: String },
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize)]
pub struct ClipTextOut {
    pub id: String,
    pub sha256: String,
    pub text: String,
    pub ts: i64,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize)]
pub struct FileOfferOut {
    pub id: String,
    pub sha256: String,
    pub filename: String,
    pub mime_type: String,
    pub size: u64,
    pub ts: i64,
}

impl Outbound {
    pub fn clip_text(text: String) -> (Outbound, String) {
        let clip = ClipText::new(text);
        let hash = clip.sha256.clone();
        (
            Outbound::ClipText(ClipTextOut {
                id: clip.id,
                sha256: clip.sha256,
                text: clip.text,
                ts: clip.ts,
            }),
            hash,
        )
    }

    pub fn to_json(&self) -> String {
        let value = match self {
            Outbound::ClipText(c) => {
                json!({"type": "CLIP_TEXT", "id": c.id, "sha256": c.sha256, "text": c.text, "ts": c.ts})
            }
            Outbound::FileOffer(f) => json!({
                "type": "CLIP_FILE_OFFER", "id": f.id, "sha256": f.sha256, "filename": f.filename,
                "mimeType": f.mime_type, "size": f.size, "ts": f.ts,
            }),
            Outbound::Rename { label } => json!({"type": "DEVICE_RENAME", "label": label}),
            Outbound::Remove { id } => json!({"type": "DEVICE_REMOVE", "id": id}),
            Outbound::Control { active, target } => {
                json!({"type": "CONTROL_MODE", "active": active, "target": target})
            }
        };
        value.to_string()
    }
}

pub fn sha256_hex(bytes: &[u8]) -> String {
    hex(&Sha256::digest(bytes))
}

pub fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

pub fn new_id() -> String {
    uuid::Uuid::new_v4().to_string()
}

pub fn now_ms() -> i64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_millis() as i64)
        .unwrap_or(0)
}

fn is_uuid(id: &str) -> bool {
    let groups: Vec<&str> = id.split('-').collect();
    groups.len() == 5
        && groups
            .iter()
            .zip([8, 4, 4, 4, 12])
            .all(|(g, n)| g.len() == n && g.bytes().all(|b| matches!(b, b'0'..=b'9' | b'a'..=b'f')))
}

/// The phone that starting control drives: the chosen one while it is online, otherwise the first
/// phone online, so a single phone needs no choosing.
pub fn control_target<'a>(
    devices: &'a [DeviceInfo],
    preferred: Option<&str>,
) -> Option<&'a DeviceInfo> {
    let mut phones = devices.iter().filter(|d| d.is_phone() && d.online);
    let first = phones.clone().next();
    phones.find(|d| Some(d.id.as_str()) == preferred).or(first)
}

/// The online phone after `current`, wrapping around; None when no other phone is online.
pub fn next_control_target<'a>(current: &str, devices: &'a [DeviceInfo]) -> Option<&'a DeviceInfo> {
    let phones: Vec<&DeviceInfo> = devices
        .iter()
        .filter(|d| d.is_phone() && (d.online || d.id == current))
        .collect();
    let Some(index) = phones.iter().position(|d| d.id == current) else {
        return phones.into_iter().find(|d| d.online);
    };
    phones[index + 1..]
        .iter()
        .chain(phones[..index].iter())
        .find(|d| d.online)
        .copied()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_hello_with_devices() {
        let frame = Inbound::parse(
            r#"{"type":"HELLO","protocol":2,"deviceId":"pc","peers":[{"id":"fold","label":"Fold","platform":"android"}],"devices":[{"id":"fold","label":"Fold","platform":"android","online":true}],"idleTimeout":360}"#,
        );
        let Some(Inbound::Hello {
            protocol,
            device_id,
            peers,
            devices,
        }) = frame
        else {
            panic!("{frame:?}")
        };
        assert_eq!(
            (protocol, device_id.as_str(), peers.len(), devices[0].online),
            (2, "pc", 1, true)
        );
    }

    #[test]
    fn rejects_bad_otp_and_file_ids() {
        assert!(Inbound::parse(r#"{"type":"OTP_DETECTED","code":"12a456","ts":1}"#).is_none());
        assert!(
            Inbound::parse(r#"{"type":"OTP_DETECTED","code":"482910","ts":1,"from":"fold"}"#)
                .is_some()
        );
        let offer = |id: &str| {
            format!(
                r#"{{"type":"CLIP_FILE_OFFER","id":"{id}","sha256":"x","filename":"a.pdf","mimeType":"application/pdf","size":3,"ts":1}}"#
            )
        };
        assert!(Inbound::parse(&offer("../../etc")).is_none());
        assert!(Inbound::parse(&offer("550e8400-e29b-41d4-a716-446655440000")).is_some());
    }

    #[test]
    fn outbound_frames_use_wire_names() {
        let (frame, hash) = Outbound::clip_text("hi".into());
        let value: Value = serde_json::from_str(&frame.to_json()).unwrap();
        assert_eq!(value["type"], "CLIP_TEXT");
        assert_eq!(value["sha256"], hash);
        let control: Value = serde_json::from_str(
            &Outbound::Control {
                active: true,
                target: "fold".into(),
            }
            .to_json(),
        )
        .unwrap();
        assert_eq!(
            control,
            json!({"type":"CONTROL_MODE","active":true,"target":"fold"})
        );
    }

    fn device(id: &str, platform: &str, online: bool) -> DeviceInfo {
        DeviceInfo {
            id: id.into(),
            label: id.into(),
            platform: platform.into(),
            online,
        }
    }

    #[test]
    fn picks_and_cycles_phones() {
        let devices = vec![
            device("mac", "mac", true),
            device("a", "android", false),
            device("b", "android", true),
            device("c", "android", true),
        ];
        assert_eq!(control_target(&devices, Some("c")).unwrap().id, "c");
        assert_eq!(control_target(&devices, Some("a")).unwrap().id, "b");
        assert_eq!(next_control_target("c", &devices).unwrap().id, "b");
        assert_eq!(next_control_target("b", &devices).unwrap().id, "c");
        assert!(next_control_target("b", &devices[..3]).is_none());
    }
}
