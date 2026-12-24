use crate::error::{EclipseError, Result};
use crate::identity::{fingerprint_from_der, DeviceIdentity};
use crate::storage::LocalStore;
use quinn::{ClientConfig, Endpoint, ServerConfig, TransportConfig};
use rustls::client::danger::{HandshakeSignatureValid, ServerCertVerified, ServerCertVerifier};
use rustls::crypto::{verify_tls12_signature, verify_tls13_signature, CryptoProvider};
use rustls::pki_types::{CertificateDer, ServerName, UnixTime};
use rustls::server::danger::{ClientCertVerified, ClientCertVerifier};
use rustls::{DigitallySignedStruct, DistinguishedName, SignatureScheme};
use std::net::SocketAddr;
use std::sync::Arc;
use std::time::Duration;

pub const ALPN_ECLIPSE: &[u8] = b"eclipse/1";

/// Trust policy for peer X.509 certificates over QUIC/TLS 1.3.
#[derive(Clone, Debug)]
pub enum TrustPolicy {
    /// Pairing mode: accept any valid self-signed peer certificate so the user can
    /// verify the derived 6-digit pairing code out-of-band before persisting trust.
    Pairing,
    /// Strict mode: only accept peers whose SHA-256 certificate fingerprint is
    /// stored in `LocalStore` and not revoked.
    PairedOnly(LocalStore),
}

/// Extract the peer's SHA-256 certificate fingerprint from an established QUIC connection.
pub fn peer_fingerprint(conn: &quinn::Connection) -> Option<String> {
    let identity = conn.peer_identity()?;
    let certs = identity.downcast::<Vec<CertificateDer<'static>>>().ok()?;
    certs.first().map(|c| fingerprint_from_der(c.as_ref()))
}

#[allow(deprecated)]
fn ring_provider() -> Arc<CryptoProvider> {
    Arc::new(rustls::crypto::ring::default_provider())
}

fn default_transport_config() -> Arc<TransportConfig> {
    let mut cfg = TransportConfig::default();
    cfg.max_idle_timeout(Some(
        Duration::from_millis(15_000)
            .try_into()
            .expect("valid idle timeout"),
    ));
    cfg.keep_alive_interval(Some(Duration::from_millis(4_000)));
    Arc::new(cfg)
}

/// Build a QUIC server endpoint bound to `bind_addr`.
pub fn create_server_endpoint(
    bind_addr: SocketAddr,
    identity: &DeviceIdentity,
    trust: TrustPolicy,
) -> Result<Endpoint> {
    let provider = ring_provider();
    let client_verifier = Arc::new(EclipsePeerVerifier {
        trust,
        provider: provider.clone(),
    });

    let mut tls_config = rustls::ServerConfig::builder_with_provider(provider)
        .with_protocol_versions(&[&rustls::version::TLS13])
        .map_err(|e| EclipseError::Transport(format!("TLS1.3 server config error: {e}")))?
        .with_client_cert_verifier(client_verifier)
        .with_single_cert(vec![identity.rustls_cert()], identity.rustls_key())
        .map_err(|e| EclipseError::Transport(format!("Server cert error: {e}")))?;

    tls_config.alpn_protocols = vec![ALPN_ECLIPSE.to_vec()];

    let quic_tls = quinn::crypto::rustls::QuicServerConfig::try_from(tls_config)
        .map_err(|e| EclipseError::Transport(format!("Quinn server config error: {e}")))?;

    let mut server_config = ServerConfig::with_crypto(Arc::new(quic_tls));
    server_config.transport_config(default_transport_config());

    if bind_addr.is_ipv6() {
        let sock = socket2::Socket::new(
            socket2::Domain::IPV6,
            socket2::Type::DGRAM,
            Some(socket2::Protocol::UDP),
        )
        .map_err(|e| EclipseError::Transport(format!("Failed to create IPv6 UDP socket: {e}")))?;
        let _ = sock.set_only_v6(false);
        sock.set_nonblocking(true)
            .map_err(|e| EclipseError::Transport(format!("Failed to set nonblocking: {e}")))?;
        sock.bind(&bind_addr.into())
            .map_err(|e| EclipseError::Transport(format!("Failed to bind dual-stack QUIC server: {e}")))?;
        let std_sock: std::net::UdpSocket = sock.into();
        Endpoint::new(
            quinn::EndpointConfig::default(),
            Some(server_config),
            std_sock,
            Arc::new(quinn::TokioRuntime),
        )
        .map_err(|e| EclipseError::Transport(format!("Failed to create dual-stack QUIC server: {e}")))
    } else {
        Endpoint::server(server_config, bind_addr)
            .map_err(|e| EclipseError::Transport(format!("Failed to bind QUIC server: {e}")))
    }
}

/// Build a QUIC client endpoint bound to `bind_addr` (use `0.0.0.0:0` for ephemeral port).
pub fn create_client_endpoint(
    bind_addr: SocketAddr,
    identity: &DeviceIdentity,
    trust: TrustPolicy,
) -> Result<Endpoint> {
    let provider = ring_provider();
    let server_verifier = Arc::new(EclipsePeerVerifier {
        trust,
        provider: provider.clone(),
    });

    let mut tls_config = rustls::ClientConfig::builder_with_provider(provider)
        .with_protocol_versions(&[&rustls::version::TLS13])
        .map_err(|e| EclipseError::Transport(format!("TLS1.3 client config error: {e}")))?
        .dangerous()
        .with_custom_certificate_verifier(server_verifier)
        .with_client_auth_cert(vec![identity.rustls_cert()], identity.rustls_key())
        .map_err(|e| EclipseError::Transport(format!("Client cert error: {e}")))?;

    tls_config.alpn_protocols = vec![ALPN_ECLIPSE.to_vec()];

    let quic_tls = quinn::crypto::rustls::QuicClientConfig::try_from(tls_config)
        .map_err(|e| EclipseError::Transport(format!("Quinn client config error: {e}")))?;

    let mut client_config = ClientConfig::new(Arc::new(quic_tls));
    client_config.transport_config(default_transport_config());

    let mut endpoint = Endpoint::client(bind_addr)
        .map_err(|e| EclipseError::Transport(format!("Failed to create QUIC client: {e}")))?;
    endpoint.set_default_client_config(client_config);
    Ok(endpoint)
}

#[derive(Debug)]
struct EclipsePeerVerifier {
    trust: TrustPolicy,
    provider: Arc<CryptoProvider>,
}

impl EclipsePeerVerifier {
    fn check_fingerprint(&self, cert: &CertificateDer<'_>) -> std::result::Result<(), rustls::Error> {
        let fp = fingerprint_from_der(cert.as_ref());
        match &self.trust {
            TrustPolicy::Pairing => Ok(()),
            TrustPolicy::PairedOnly(store) => match store.is_fingerprint_trusted(&fp) {
                Ok(true) => Ok(()),
                Ok(false) => Err(rustls::Error::General(format!(
                    "Untrusted or revoked peer fingerprint: {fp}"
                ))),
                Err(e) => Err(rustls::Error::General(format!(
                    "Store lookup failed: {e}"
                ))),
            },
        }
    }
}

impl ServerCertVerifier for EclipsePeerVerifier {
    fn verify_server_cert(
        &self,
        end_entity: &CertificateDer<'_>,
        _intermediates: &[CertificateDer<'_>],
        _server_name: &ServerName<'_>,
        _ocsp_response: &[u8],
        _now: UnixTime,
    ) -> std::result::Result<ServerCertVerified, rustls::Error> {
        self.check_fingerprint(end_entity)?;
        Ok(ServerCertVerified::assertion())
    }

    fn verify_tls12_signature(
        &self,
        message: &[u8],
        cert: &CertificateDer<'_>,
        dss: &DigitallySignedStruct,
    ) -> std::result::Result<HandshakeSignatureValid, rustls::Error> {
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
    ) -> std::result::Result<HandshakeSignatureValid, rustls::Error> {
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

impl ClientCertVerifier for EclipsePeerVerifier {
    fn root_hint_subjects(&self) -> &[DistinguishedName] {
        &[]
    }

    fn verify_client_cert(
        &self,
        end_entity: &CertificateDer<'_>,
        _intermediates: &[CertificateDer<'_>],
        _now: UnixTime,
    ) -> std::result::Result<ClientCertVerified, rustls::Error> {
        self.check_fingerprint(end_entity)?;
        Ok(ClientCertVerified::assertion())
    }

    fn verify_tls12_signature(
        &self,
        message: &[u8],
        cert: &CertificateDer<'_>,
        dss: &DigitallySignedStruct,
    ) -> std::result::Result<HandshakeSignatureValid, rustls::Error> {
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
    ) -> std::result::Result<HandshakeSignatureValid, rustls::Error> {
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
