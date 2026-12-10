use base64::Engine;
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};
use std::time::Duration;
use tokio::net::UdpSocket;
use tokio::task::JoinHandle;

/// Sends mouse movement to the hub as UDP datagrams during one control session, so a late packet
/// on a mobile network does not hold up the ones behind it as it does on the WebSocket.
/// Datagram: token (16 bytes), kind, body. Movement goes out only after the hub echoed a hello.
pub struct UdpMoves {
    socket: Arc<UdpSocket>,
    token: Vec<u8>,
    ready: Arc<AtomicBool>,
    task: JoinHandle<()>,
}

impl UdpMoves {
    pub async fn open(host: &str, port: u16, token_base64: &str) -> Option<UdpMoves> {
        let token = base64::engine::general_purpose::STANDARD
            .decode(token_base64)
            .ok()
            .filter(|t| t.len() == 16)?;
        let target = tokio::net::lookup_host((host, port)).await.ok()?.next()?;
        let bind = if target.is_ipv6() {
            "[::]:0"
        } else {
            "0.0.0.0:0"
        };
        let socket = Arc::new(UdpSocket::bind(bind).await.ok()?);
        socket.connect(target).await.ok()?;
        let ready = Arc::new(AtomicBool::new(false));
        let hello = [token.as_slice(), &[0x10, 1]].concat();
        let task = tokio::spawn({
            let (socket, ready) = (socket.clone(), ready.clone());
            async move {
                let mut buffer = [0u8; 64];
                let mut next_hello = tokio::time::Instant::now();
                loop {
                    tokio::select! {
                        _ = tokio::time::sleep_until(next_hello) => {
                            let _ = socket.send(&hello).await;
                            // Once the path is known, a hello every few seconds keeps it open through NAT.
                            let every = if ready.load(Ordering::Relaxed) { 5 } else { 1 };
                            next_hello = tokio::time::Instant::now() + Duration::from_secs(every);
                        }
                        received = socket.recv(&mut buffer) => {
                            if let Ok(n) = received
                                && buffer[..n] == hello[..] { ready.store(true, Ordering::Relaxed); }
                        }
                    }
                }
            }
        });
        Some(UdpMoves {
            socket,
            token,
            ready,
            task,
        })
    }

    pub fn ready(&self) -> bool {
        self.ready.load(Ordering::Relaxed)
    }

    /// `packet` is a mouse-total input packet; the datagram is the token followed by it.
    pub fn send(&self, packet: &[u8]) {
        let _ = self
            .socket
            .try_send(&[self.token.as_slice(), packet].concat());
    }
}

impl Drop for UdpMoves {
    fn drop(&mut self) {
        self.task.abort();
    }
}
