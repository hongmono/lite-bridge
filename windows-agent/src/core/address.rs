use serde::{Deserialize, Deserializer, Serialize, Serializer};

/// What the user types (`100.x.y.z`, `host:18420`, `https://host`, a Tailscale name) turned into
/// the hub's host and port. The hub always speaks TLS; a typed `http`/`ws` scheme is upgraded.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct HubAddress {
    pub host: String,
    pub port: u16,
}

impl HubAddress {
    pub const DEFAULT_PORT: u16 = 18420;

    pub fn parse(text: &str) -> Option<HubAddress> {
        let text = text.trim();
        let rest = match text.split_once("://") {
            Some((scheme, rest))
                if ["http", "https", "ws", "wss"]
                    .contains(&scheme.to_ascii_lowercase().as_str()) =>
            {
                rest
            }
            Some(_) => return None,
            None => text,
        };
        let authority = rest.split(['/', '?', '#']).next()?;
        let authority = authority.rsplit('@').next()?;
        let (host, port) = if let Some(v6) = authority.strip_prefix('[') {
            let (host, after) = v6.split_once(']')?;
            (host.to_string(), after.strip_prefix(':'))
        } else {
            match authority.rsplit_once(':') {
                Some((host, port)) if !host.contains(':') => (host.to_string(), Some(port)),
                _ => (authority.to_string(), None),
            }
        };
        if host.is_empty() || host.contains(char::is_whitespace) {
            return None;
        }
        let port = match port {
            Some(p) => p.parse().ok().filter(|&p| p != 0)?,
            None => Self::DEFAULT_PORT,
        };
        Some(HubAddress {
            host: host.to_ascii_lowercase(),
            port,
        })
    }

    fn authority(&self) -> String {
        if self.host.contains(':') {
            format!("[{}]:{}", self.host, self.port)
        } else {
            format!("{}:{}", self.host, self.port)
        }
    }

    pub fn url(&self, path: &str) -> String {
        format!(
            "https://{}/{}",
            self.authority(),
            path.trim_start_matches('/')
        )
    }

    pub fn web_socket(&self) -> String {
        format!("wss://{}/v1/ws", self.authority())
    }

    /// `host:port` for display and storage.
    pub fn display(&self) -> String {
        self.authority()
    }
}

impl Serialize for HubAddress {
    fn serialize<S: Serializer>(&self, s: S) -> Result<S::Ok, S::Error> {
        s.serialize_str(&self.display())
    }
}

impl<'de> Deserialize<'de> for HubAddress {
    fn deserialize<D: Deserializer<'de>>(d: D) -> Result<Self, D::Error> {
        let text = String::deserialize(d)?;
        HubAddress::parse(&text)
            .ok_or_else(|| serde::de::Error::custom(format!("bad hub address {text}")))
    }
}

#[cfg(test)]
mod tests {
    use super::HubAddress;

    #[test]
    fn parses_what_users_type() {
        let a = HubAddress::parse(" 100.1.2.3 ").unwrap();
        assert_eq!(a.url("v1/enroll"), "https://100.1.2.3:18420/v1/enroll");
        assert_eq!(a.web_socket(), "wss://100.1.2.3:18420/v1/ws");
        assert_eq!(
            HubAddress::parse("http://Hub.tailnet.ts.net:9000/x")
                .unwrap()
                .display(),
            "hub.tailnet.ts.net:9000"
        );
        assert_eq!(
            HubAddress::parse("[fd7a::1]:18421").unwrap().url("health"),
            "https://[fd7a::1]:18421/health"
        );
        assert!(HubAddress::parse("").is_none());
        assert!(HubAddress::parse("ftp://x").is_none());
        assert!(HubAddress::parse("host:abc").is_none());
    }
}
