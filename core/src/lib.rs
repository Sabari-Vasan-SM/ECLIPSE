pub mod discovery;
pub mod engine;
pub mod error;
pub mod ffi;
pub mod identity;
pub mod jni_bridge;
pub mod protocol;
pub mod storage;
pub mod transport;

pub use engine::EclipseEngine;
pub use error::{EclipseError, Result};
