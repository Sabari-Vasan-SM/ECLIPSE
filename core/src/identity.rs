use crate::error::{EclipseError, Result};
use rcgen::{CertificateParams, DistinguishedName, DnType, KeyPair};
use rustls::pki_types::{CertificateDer, PrivateKeyDer, PrivatePkcs8KeyDer};
use sha2::{Digest, Sha256};

/// Local device cryptographic identity backed by a self-signed X.509 certificate.
/// Strictly local: no CA, no internet, no central identity provider.
#[derive(Debug, Clone)]
pub struct DeviceIdentity {
    pub device_id: String,
    pub device_name: String,
    pub cert_der: Vec<u8>,
    pub key_der: Vec<u8>,
    pub fingerprint: String,
}

impl DeviceIdentity {
    /// Generate a new self-signed ECDSA P-256 identity for the given device ID and name.
    pub fn generate(device_id: impl Into<String>, device_name: impl Into<String>) -> Result<Self> {
        let device_id = device_id.into();
        let device_name = device_name.into();

        let key_pair = KeyPair::generate()
            .map_err(|e| EclipseError::Identity(format!("Failed to generate keypair: {e}")))?;

        let mut params = CertificateParams::new(vec![
            format!("{device_id}.eclipse.local"),
            "localhost".to_string(),
        ])
        .map_err(|e| EclipseError::Identity(format!("Failed to create cert params: {e}")))?;

        let mut dn = DistinguishedName::new();
        dn.push(DnType::CommonName, &device_id);
        dn.push(DnType::OrganizationName, "ECLIPSE-P2P");
        params.distinguished_name = dn;

        let cert = params
            .self_signed(&key_pair)
            .map_err(|e| EclipseError::Identity(format!("Failed to self-sign cert: {e}")))?;

        let cert_der = cert.der().to_vec();
        let key_der = key_pair.serialize_der();
        let fingerprint = fingerprint_from_der(&cert_der);

        Ok(Self {
            device_id,
            device_name,
            cert_der,
            key_der,
            fingerprint,
        })
    }

    /// Reconstruct an identity from persisted DER bytes.
    pub fn from_der(
        device_id: impl Into<String>,
        device_name: impl Into<String>,
        cert_der: Vec<u8>,
        key_der: Vec<u8>,
    ) -> Self {
        let fingerprint = fingerprint_from_der(&cert_der);
        Self {
            device_id: device_id.into(),
            device_name: device_name.into(),
            cert_der,
            key_der,
            fingerprint,
        }
    }

    pub fn rustls_cert(&self) -> CertificateDer<'static> {
        CertificateDer::from(self.cert_der.clone())
    }

    pub fn rustls_key(&self) -> PrivateKeyDer<'static> {
        PrivateKeyDer::Pkcs8(PrivatePkcs8KeyDer::from(self.key_der.clone()))
    }
}

/// Compute lowercase hex SHA-256 fingerprint of a DER-encoded X.509 certificate.
pub fn fingerprint_from_der(cert_der: &[u8]) -> String {
    let mut hasher = Sha256::new();
    hasher.update(cert_der);
    hex::encode(hasher.finalize())
}

/// Derive a deterministic 6-digit numeric verification code from two certificate fingerprints.
/// Order-independent so both peers compute the exact same 6-digit code during pairing.
pub fn compute_pairing_code(fp_a: &str, fp_b: &str) -> String {
    let (first, second) = if fp_a <= fp_b {
        (fp_a, fp_b)
    } else {
        (fp_b, fp_a)
    };
    let mut hasher = Sha256::new();
    hasher.update(b"ECLIPSE-PAIR-V1:");
    hasher.update(first.as_bytes());
    hasher.update(b":");
    hasher.update(second.as_bytes());
    let digest = hasher.finalize();
    let val = u32::from_be_bytes([digest[0], digest[1], digest[2], digest[3]]) % 1_000_000;
    format!("{val:06}")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn identity_generation_and_pairing_code_symmetry() {
        let id1 = DeviceIdentity::generate("dev-1", "Pixel 9").unwrap();
        let id2 = DeviceIdentity::generate("dev-2", "MacBook Pro").unwrap();

        assert_eq!(id1.fingerprint.len(), 64);
        assert_eq!(id2.fingerprint.len(), 64);
        assert_ne!(id1.fingerprint, id2.fingerprint);

        let code_ab = compute_pairing_code(&id1.fingerprint, &id2.fingerprint);
        let code_ba = compute_pairing_code(&id2.fingerprint, &id1.fingerprint);
        assert_eq!(code_ab.len(), 6);
        assert_eq!(code_ab, code_ba);
    }
}
