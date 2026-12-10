use super::HubLink;
use super::tls::Pin;
use crate::core::address::HubAddress;
use crate::core::frames::{FileOffer, MAX_FILE_BYTES, PROTOCOL_VERSION, hex};
use sha2::{Digest, Sha256};
use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::time::Duration;

/// An HTTP client that trusts only the hub's pinned certificate.
pub fn hub_client(pin: &Arc<Pin>) -> reqwest::Client {
    reqwest::Client::builder()
        .tls_backend_preconfigured(pin.client_config())
        .connect_timeout(Duration::from_secs(15))
        .build()
        .expect("hub HTTP client")
}

#[derive(Debug)]
pub enum EnrollError {
    Closed,
    /// The hub answered 400: one from before Windows support rejects the "windows" platform.
    HubTooOld,
    Outdated(i64),
    Http(u16),
    Unreachable(String),
}

impl std::fmt::Display for EnrollError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            EnrollError::Closed => write!(
                f,
                "허브가 새 기기 등록을 막아 두었습니다 (LITEBRIDGE_ENROLLMENT=closed)."
            ),
            EnrollError::HubTooOld => write!(
                f,
                "허브가 Windows 기기를 모릅니다. 허브를 최신 버전으로 다시 빌드하세요."
            ),
            EnrollError::Outdated(hub) => write!(
                f,
                "허브 버전(프로토콜 {hub})이 앱({PROTOCOL_VERSION})과 다릅니다. 둘 다 최신으로 업데이트하세요."
            ),
            EnrollError::Http(status) => write!(f, "허브가 등록을 거절했습니다 (HTTP {status})."),
            EnrollError::Unreachable(reason) => write!(
                f,
                "허브에 연결하지 못했습니다. Tailscale이 켜져 있고 주소가 맞는지 확인하세요.\n{reason}"
            ),
        }
    }
}

/// Asks the hub for a device token. The hub picks the device id and the token; the user never sees either.
pub async fn enroll(address: &HubAddress, label: &str) -> Result<HubLink, EnrollError> {
    #[derive(serde::Deserialize)]
    #[serde(rename_all = "camelCase")]
    struct Reply {
        protocol: i64,
        device_id: String,
        token: String,
    }
    let pin = Pin::new(None);
    let response = hub_client(&pin)
        .post(address.url("v1/enroll"))
        .json(&serde_json::json!({"label": label, "platform": "windows"}))
        .timeout(Duration::from_secs(15))
        .send()
        .await
        .map_err(|e| EnrollError::Unreachable(error_chain(&e)))?;
    match response.status().as_u16() {
        200 => {}
        400 => return Err(EnrollError::HubTooOld),
        403 => return Err(EnrollError::Closed),
        404 => return Err(EnrollError::Outdated(1)),
        status => return Err(EnrollError::Http(status)),
    }
    let reply: Reply = response
        .json()
        .await
        .map_err(|e| EnrollError::Unreachable(e.to_string()))?;
    if reply.protocol != PROTOCOL_VERSION {
        return Err(EnrollError::Outdated(reply.protocol));
    }
    let fingerprint = pin
        .seen()
        .ok_or_else(|| EnrollError::Unreachable("TLS 인증서를 받지 못했습니다".into()))?;
    Ok(HubLink {
        address: address.clone(),
        fingerprint,
        device_id: reply.device_id,
        token: reply.token,
    })
}

/// A file ready to upload, already on disk.
#[derive(Clone, Debug)]
pub struct PreparedFile {
    pub path: PathBuf,
    pub filename: String,
    pub mime_type: String,
    pub size: u64,
    pub sha256: String,
}

impl PreparedFile {
    pub fn describe(path: &Path) -> Result<PreparedFile, String> {
        let size = std::fs::metadata(path).map_err(|e| e.to_string())?.len();
        if size > MAX_FILE_BYTES {
            return Err(format!(
                "50MB를 넘는 파일은 보내지 않습니다 ({:.1}MB)",
                size as f64 / 1_048_576.0
            ));
        }
        Ok(PreparedFile {
            path: path.to_path_buf(),
            filename: path
                .file_name()
                .map(|n| n.to_string_lossy().into_owned())
                .unwrap_or_else(|| "file".into()),
            mime_type: mime_for(path).to_string(),
            size,
            sha256: sha256_file(path).map_err(|e| e.to_string())?,
        })
    }
}

pub fn sha256_file(path: &Path) -> std::io::Result<String> {
    use std::io::Read;
    let mut file = std::fs::File::open(path)?;
    let mut hasher = Sha256::new();
    let mut buffer = vec![0u8; 1 << 20];
    loop {
        let n = file.read(&mut buffer)?;
        if n == 0 {
            break;
        }
        hasher.update(&buffer[..n]);
    }
    Ok(hex(&hasher.finalize()))
}

pub fn mime_for(path: &Path) -> &'static str {
    let ext = path
        .extension()
        .map(|e| e.to_string_lossy().to_ascii_lowercase())
        .unwrap_or_default();
    match ext.as_str() {
        "png" => "image/png",
        "jpg" | "jpeg" => "image/jpeg",
        "gif" => "image/gif",
        "webp" => "image/webp",
        "heic" => "image/heic",
        "bmp" => "image/bmp",
        "pdf" => "application/pdf",
        "zip" => "application/zip",
        "txt" => "text/plain",
        "mp4" => "video/mp4",
        "mov" => "video/quicktime",
        _ => "application/octet-stream",
    }
}

pub async fn upload(
    client: &reqwest::Client,
    link: &HubLink,
    id: &str,
    file: &PreparedFile,
) -> Result<(), String> {
    let body = tokio::fs::read(&file.path)
        .await
        .map_err(|e| e.to_string())?;
    let response = client
        .post(link.address.url(&format!("v1/files/{id}")))
        .bearer_auth(&link.token)
        .body(body)
        .send()
        .await
        .map_err(|e| error_chain(&e))?;
    match response.status().as_u16() {
        200 => Ok(()),
        status => Err(format!("허브 응답 {status}")),
    }
}

/// Downloads into `folder` under the sanitized name and checks the hash.
pub async fn download(
    client: &reqwest::Client,
    link: &HubLink,
    offer: &FileOffer,
    folder: &Path,
) -> Result<PathBuf, String> {
    let response = client
        .get(link.address.url(&format!("v1/files/{}", offer.id)))
        .bearer_auth(&link.token)
        .send()
        .await
        .map_err(|e| error_chain(&e))?;
    if response.status().as_u16() != 200 {
        return Err(format!("허브 응답 {}", response.status().as_u16()));
    }
    let bytes = response.bytes().await.map_err(|e| error_chain(&e))?;
    if bytes.len() as u64 > MAX_FILE_BYTES || hex(&Sha256::digest(&bytes)) != offer.sha256 {
        return Err("받은 파일의 해시가 맞지 않습니다".into());
    }
    tokio::fs::create_dir_all(folder)
        .await
        .map_err(|e| e.to_string())?;
    let path = free_name(folder, &offer.safe_filename());
    tokio::fs::write(&path, &bytes)
        .await
        .map_err(|e| e.to_string())?;
    Ok(path)
}

/// A name already taken in `folder` gets " 2", " 3" and so on.
pub fn free_name(folder: &Path, name: &str) -> PathBuf {
    let candidate = folder.join(name);
    if !candidate.exists() {
        return candidate;
    }
    let (stem, ext) = match name.rsplit_once('.') {
        Some((stem, ext)) if !stem.is_empty() => (stem, format!(".{ext}")),
        _ => (name, String::new()),
    };
    (2..)
        .map(|n| folder.join(format!("{stem} {n}{ext}")))
        .find(|p| !p.exists())
        .expect("a free name")
}

/// The latest GitHub release JSON. GitHub's own certificate is checked against the system's roots.
pub async fn latest_release() -> Result<String, String> {
    let client = reqwest::Client::builder()
        .user_agent(concat!("LiteBridge-Windows/", env!("CARGO_PKG_VERSION")))
        .timeout(Duration::from_secs(30))
        .build()
        .map_err(|e| e.to_string())?;
    let response = client
        .get(crate::core::updates::LATEST_URL)
        .send()
        .await
        .map_err(|e| error_chain(&e))?;
    if !response.status().is_success() {
        return Err(format!("GitHub 응답 {}", response.status().as_u16()));
    }
    response.text().await.map_err(|e| e.to_string())
}

/// reqwest's top-level message is "error sending request"; the cause is further down.
pub fn error_chain(error: &dyn std::error::Error) -> String {
    let mut text = error.to_string();
    let mut source = error.source();
    while let Some(cause) = source {
        text = format!("{text}: {cause}");
        source = cause.source();
    }
    text
}
