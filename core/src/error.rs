use thiserror::Error;

pub type Result<T> = std::result::Result<T, EclipseError>;

#[derive(Debug, Error)]
pub enum EclipseError {
    #[error("I/O error: {0}")]
    Io(#[from] std::io::Error),

    #[error("SQLite storage error: {0}")]
    Storage(#[from] rusqlite::Error),

    #[error("TLS/Identity error: {0}")]
    Identity(String),

    #[error("QUIC transport error: {0}")]
    Transport(String),

    #[error("mDNS discovery error: {0}")]
    Discovery(String),

    #[error("Protocol framing error: {0}")]
    Protocol(String),

    #[error("Pairing error: {0}")]
    Pairing(String),

    #[error("Device not paired or revoked: {0}")]
    Unauthorized(String),

    #[error("Serialization error: {0}")]
    Serialization(#[from] serde_json::Error),

    #[error("Invalid argument: {0}")]
    InvalidArgument(String),
}
