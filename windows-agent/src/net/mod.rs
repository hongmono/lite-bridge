//! Talking to the hub: TLS pinning, enrollment, the WebSocket, file transfers and UDP movement.
pub mod http;
pub mod hub;
pub mod tls;
pub mod udp;

use crate::core::address::HubAddress;
use serde::{Deserialize, Serialize};

/// Everything needed to reach this device's hub. Written once at enrollment.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct HubLink {
    pub address: HubAddress,
    pub fingerprint: String,
    #[serde(rename = "deviceID")]
    pub device_id: String,
    pub token: String,
}
