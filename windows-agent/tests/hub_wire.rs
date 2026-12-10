//! Drives the client against the real Bun hub from ../hub. Needs `bun` on PATH.

use litebridge::core::address::HubAddress;
use litebridge::core::frames::{FileOffer, Inbound, Outbound, sha256_hex};
use litebridge::net::HubLink;
use litebridge::net::http::{self, PreparedFile};
use litebridge::net::hub::{self, HubCommand, HubEvent, HubHandle, HubState, Stop};
use litebridge::net::tls::Pin;
use std::path::PathBuf;
use std::process::{Child, Command, Stdio};
use std::time::Duration;
use tokio::sync::mpsc::{UnboundedReceiver, unbounded_channel};
use tokio::time::timeout;

struct Hub {
    child: Child,
    address: HubAddress,
    _dir: TempDir,
}

impl Drop for Hub {
    fn drop(&mut self) {
        let _ = self.child.kill();
        let _ = self.child.wait();
    }
}

struct TempDir(PathBuf);

impl Drop for TempDir {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}

fn temp_dir(tag: &str) -> TempDir {
    let path = std::env::temp_dir().join(format!("litebridge-{tag}-{}", uuid::Uuid::new_v4()));
    std::fs::create_dir_all(&path).unwrap();
    TempDir(path)
}

async fn start_hub() -> Hub {
    let dir = temp_dir("hub");
    let port = std::net::TcpListener::bind("127.0.0.1:0")
        .unwrap()
        .local_addr()
        .unwrap()
        .port();
    let main = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../hub/src/main.ts");
    let child = Command::new("bun")
        .arg(main)
        .arg("serve")
        .env("LITEBRIDGE_PORT", port.to_string())
        .env("LITEBRIDGE_DATA_DIR", &dir.0)
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
        .expect("bun must be installed to run the hub");
    let hub = Hub {
        child,
        address: HubAddress::parse(&format!("127.0.0.1:{port}")).unwrap(),
        _dir: dir,
    };
    for _ in 0..100 {
        if tokio::net::TcpStream::connect(("127.0.0.1", port))
            .await
            .is_ok()
        {
            return hub;
        }
        tokio::time::sleep(Duration::from_millis(100)).await;
    }
    panic!("hub did not start");
}

struct Client {
    handle: HubHandle,
    events: UnboundedReceiver<HubEvent>,
}

impl Client {
    fn start(link: &HubLink) -> Client {
        let (tx, events) = unbounded_channel();
        let handle = hub::spawn(tx);
        handle.send(HubCommand::Configure(Some(link.clone())));
        Client { handle, events }
    }

    async fn until<T>(&mut self, mut pick: impl FnMut(&HubEvent) -> Option<T>) -> T {
        timeout(Duration::from_secs(10), async {
            loop {
                let event = self.events.recv().await.expect("client ended");
                if let Some(value) = pick(&event) {
                    return value;
                }
            }
        })
        .await
        .expect("timed out waiting for hub event")
    }

    async fn connected(&mut self) {
        self.until(|e| matches!(e, HubEvent::State(HubState::Connected { .. })).then_some(()))
            .await
    }

    async fn stopped(&mut self) -> Stop {
        self.until(|e| match e {
            HubEvent::State(HubState::Stopped(stop)) => Some(*stop),
            _ => None,
        })
        .await
    }
}

#[tokio::test]
async fn enrolls_as_windows_and_relays_clipboard_text() {
    let hub = start_hub().await;
    let pc = http::enroll(&hub.address, "Desk PC").await.unwrap();
    let other = http::enroll(&hub.address, "Laptop").await.unwrap();
    assert_eq!(pc.device_id, "desk-pc");
    assert_eq!(pc.fingerprint.len(), 64);
    assert_eq!(
        pc.fingerprint, other.fingerprint,
        "both pinned the same hub certificate"
    );

    let mut a = Client::start(&pc);
    let mut b = Client::start(&other);
    a.connected().await;
    b.connected().await;
    let devices = a
        .until(|e| match e {
            HubEvent::Frame(Inbound::Hello { devices, .. })
                if devices.iter().all(|d| d.online) && devices.len() == 2 =>
            {
                Some(devices.clone())
            }
            _ => None,
        })
        .await;
    assert!(devices.iter().all(|d| d.platform == "windows"));

    let (frame, hash) = Outbound::clip_text("안녕 from Windows".into());
    a.handle.text(frame.to_json());
    let clip = b
        .until(|e| match e {
            HubEvent::Frame(Inbound::ClipText(c)) => Some(c.clone()),
            _ => None,
        })
        .await;
    assert_eq!(
        (
            clip.text.as_str(),
            clip.sha256.as_str(),
            clip.from.as_deref()
        ),
        ("안녕 from Windows", hash.as_str(), Some("desk-pc"))
    );
}

#[tokio::test]
async fn uploads_and_downloads_a_file_with_its_hash_checked() {
    let hub = start_hub().await;
    let pc = http::enroll(&hub.address, "PC").await.unwrap();
    let dir = temp_dir("files");
    let source = dir.0.join("보고서.pdf");
    std::fs::write(&source, b"%PDF-1.4 hello").unwrap();
    let file = PreparedFile::describe(&source).unwrap();
    assert_eq!(file.mime_type, "application/pdf");

    let client = http::hub_client(&Pin::new(Some(pc.fingerprint.clone())));
    let id = litebridge::core::frames::new_id();
    http::upload(&client, &pc, &id, &file).await.unwrap();
    let offer = FileOffer {
        id: id.clone(),
        sha256: file.sha256.clone(),
        filename: "../../보고서.pdf".into(),
        mime_type: file.mime_type.clone(),
        size: file.size,
        ts: 0,
        from: None,
    };
    let saved = http::download(&client, &pc, &offer, &dir.0.join("in"))
        .await
        .unwrap();
    assert_eq!(saved, dir.0.join("in").join("보고서.pdf"));
    assert_eq!(std::fs::read(&saved).unwrap(), b"%PDF-1.4 hello");
    let again = http::download(&client, &pc, &offer, &dir.0.join("in"))
        .await
        .unwrap();
    assert_eq!(
        again,
        dir.0.join("in").join("보고서 2.pdf"),
        "an existing file is kept"
    );

    let tampered = FileOffer {
        sha256: sha256_hex(b"other"),
        ..offer
    };
    assert!(
        http::download(&client, &pc, &tampered, &dir.0.join("bad"))
            .await
            .is_err()
    );
}

#[tokio::test]
async fn a_wrong_certificate_stops_the_client() {
    let hub = start_hub().await;
    let mut pc = http::enroll(&hub.address, "PC").await.unwrap();
    pc.fingerprint = "0".repeat(64);
    let mut client = Client::start(&pc);
    assert_eq!(client.stopped().await, Stop::WrongCertificate);
}

#[tokio::test]
async fn a_removed_device_stops_instead_of_retrying() {
    let hub = start_hub().await;
    let pc = http::enroll(&hub.address, "PC").await.unwrap();
    let other = http::enroll(&hub.address, "Other").await.unwrap();
    let mut a = Client::start(&pc);
    let mut b = Client::start(&other);
    a.connected().await;
    b.connected().await;
    b.handle
        .text_flushed(
            Outbound::Remove {
                id: pc.device_id.clone(),
            }
            .to_json(),
        )
        .await;
    assert_eq!(a.stopped().await, Stop::Removed, "close code 4401");

    let mut again = Client::start(&pc);
    assert_eq!(
        again.stopped().await,
        Stop::Removed,
        "HTTP 401 on reconnect"
    );
}

#[tokio::test]
async fn an_unreachable_hub_waits_and_retries() {
    let port = std::net::TcpListener::bind("127.0.0.1:0")
        .unwrap()
        .local_addr()
        .unwrap()
        .port();
    let link = HubLink {
        address: HubAddress::parse(&format!("127.0.0.1:{port}")).unwrap(),
        fingerprint: "0".repeat(64),
        device_id: "pc".into(),
        token: "t".into(),
    };
    let mut client = Client::start(&link);
    client
        .until(|e| matches!(e, HubEvent::State(HubState::Waiting { .. })).then_some(()))
        .await;
    client
        .until(|e| matches!(e, HubEvent::State(HubState::Connecting)).then_some(()))
        .await;
}

/// The hub closes sockets silent for 150 s; the client's 60 s ping must count as traffic.
#[tokio::test]
#[ignore = "takes three minutes; run with --ignored"]
async fn an_idle_connection_survives_the_hub_timeout() {
    let hub = start_hub().await;
    let pc = http::enroll(&hub.address, "PC").await.unwrap();
    let mut client = Client::start(&pc);
    client.connected().await;
    let watch = async {
        while let Some(event) = client.events.recv().await {
            assert!(
                !matches!(event, HubEvent::State(HubState::Waiting { .. })),
                "socket dropped while idle: {event:?}"
            );
        }
    };
    assert!(
        timeout(Duration::from_secs(170), watch).await.is_err(),
        "client ended"
    );
}
