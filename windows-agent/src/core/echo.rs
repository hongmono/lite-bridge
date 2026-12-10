use std::collections::HashMap;
use std::time::{Duration, Instant};

/// Remembers hashes of clipboard values that came from another device, so the local clipboard
/// watcher does not send them straight back.
#[derive(Default)]
pub struct EchoGuard {
    received: HashMap<String, Instant>,
}

const WINDOW: Duration = Duration::from_secs(3);

impl EchoGuard {
    pub fn note_received(&mut self, hash: &str, now: Instant) {
        self.received
            .retain(|_, at| now.duration_since(*at) < WINDOW);
        self.received.insert(hash.to_string(), now);
    }

    pub fn is_echo(&mut self, hash: &str, now: Instant) -> bool {
        self.received
            .retain(|_, at| now.duration_since(*at) < WINDOW);
        self.received.contains_key(hash)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn forgets_after_three_seconds() {
        let mut guard = EchoGuard::default();
        let t = Instant::now();
        guard.note_received("h", t);
        assert!(guard.is_echo("h", t + Duration::from_secs(2)));
        assert!(!guard.is_echo("h", t + Duration::from_secs(4)));
    }
}
