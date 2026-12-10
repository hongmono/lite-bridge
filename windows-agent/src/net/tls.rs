use crate::core::frames::sha256_hex;
use rustls::client::danger::{HandshakeSignatureValid, ServerCertVerified, ServerCertVerifier};
use rustls::crypto::{CryptoProvider, verify_tls12_signature, verify_tls13_signature};
use rustls::pki_types::{CertificateDer, ServerName, UnixTime};
use rustls::{ClientConfig, DigitallySignedStruct, SignatureScheme};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};

/// aws-lc-rs, rustls's post-quantum default, needs CMake and NASM to cross-build for Windows.
#[allow(deprecated)]
pub fn provider() -> CryptoProvider {
    rustls::crypto::ring::default_provider()
}

/// Trusts exactly one certificate: the hub's self-signed leaf, named by the SHA-256 of its DER
/// bytes. With no pin yet (during enrollment) it accepts what it sees and remembers it: trust on
/// first use. Host names are not checked, so one pin covers a Tailscale IP and a MagicDNS name.
#[derive(Debug)]
pub struct Pin {
    pinned: Option<String>,
    seen: Mutex<Option<String>>,
    rejected: AtomicBool,
    provider: Arc<CryptoProvider>,
}

impl Pin {
    pub fn new(pinned: Option<String>) -> Arc<Pin> {
        Arc::new(Pin {
            pinned,
            seen: Mutex::new(None),
            rejected: AtomicBool::new(false),
            provider: Arc::new(provider()),
        })
    }

    /// The fingerprint of the last certificate the hub presented.
    pub fn seen(&self) -> Option<String> {
        self.seen.lock().unwrap().clone()
    }

    /// The hub presented a certificate other than the pinned one.
    pub fn rejected(&self) -> bool {
        self.rejected.load(Ordering::SeqCst)
    }

    pub fn client_config(self: &Arc<Self>) -> ClientConfig {
        ClientConfig::builder_with_provider(self.provider.clone())
            .with_safe_default_protocol_versions()
            .expect("ring supports the default TLS versions")
            .dangerous()
            .with_custom_certificate_verifier(self.clone())
            .with_no_client_auth()
    }
}

impl ServerCertVerifier for Pin {
    fn verify_server_cert(
        &self,
        end_entity: &CertificateDer<'_>,
        _intermediates: &[CertificateDer<'_>],
        _server_name: &ServerName<'_>,
        _ocsp: &[u8],
        _now: UnixTime,
    ) -> Result<ServerCertVerified, rustls::Error> {
        let fingerprint = sha256_hex(end_entity.as_ref());
        *self.seen.lock().unwrap() = Some(fingerprint.clone());
        match &self.pinned {
            Some(pinned) if *pinned != fingerprint => {
                self.rejected.store(true, Ordering::SeqCst);
                Err(rustls::Error::General(
                    "hub certificate does not match the pinned fingerprint".into(),
                ))
            }
            _ => Ok(ServerCertVerified::assertion()),
        }
    }

    fn verify_tls12_signature(
        &self,
        message: &[u8],
        cert: &CertificateDer<'_>,
        dss: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, rustls::Error> {
        verify_tls12_signature(
            message,
            cert,
            dss,
            &self.provider.signature_verification_algorithms,
        )
    }

    fn verify_tls13_signature(
        &self,
        message: &[u8],
        cert: &CertificateDer<'_>,
        dss: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, rustls::Error> {
        verify_tls13_signature(
            message,
            cert,
            dss,
            &self.provider.signature_verification_algorithms,
        )
    }

    fn supported_verify_schemes(&self) -> Vec<SignatureScheme> {
        self.provider
            .signature_verification_algorithms
            .supported_schemes()
    }
}
