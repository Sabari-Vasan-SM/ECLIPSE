use crate::error::Result;
use crate::identity::DeviceIdentity;
use rusqlite::{params, Connection, OptionalExtension};
use serde::{Deserialize, Serialize};
use std::path::Path;
use std::sync::{Arc, Mutex};
use std::time::{SystemTime, UNIX_EPOCH};

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct PairedDevice {
    pub device_id: String,
    pub device_name: String,
    pub fingerprint: String,
    pub paired_at: i64,
    pub last_seen: i64,
    pub revoked: bool,
}

/// Thread-safe local SQLite store for device identity, paired devices, and revocation.
#[derive(Clone)]
pub struct LocalStore {
    conn: Arc<Mutex<Connection>>,
}

impl LocalStore {
    /// Open or create a SQLite database at `path`.
    pub fn open(path: impl AsRef<Path>) -> Result<Self> {
        let conn = Connection::open(path)?;
        let store = Self {
            conn: Arc::new(Mutex::new(conn)),
        };
        store.init_schema()?;
        Ok(store)
    }

    /// Create an in-memory SQLite database (useful for tests).
    pub fn open_in_memory() -> Result<Self> {
        let conn = Connection::open_in_memory()?;
        let store = Self {
            conn: Arc::new(Mutex::new(conn)),
        };
        store.init_schema()?;
        Ok(store)
    }

    fn init_schema(&self) -> Result<()> {
        let conn = self.conn.lock().expect("sqlite mutex poisoned");
        conn.execute_batch(
            r#"
            PRAGMA journal_mode = WAL;
            PRAGMA foreign_keys = ON;

            CREATE TABLE IF NOT EXISTS local_identity (
                id INTEGER PRIMARY KEY CHECK (id = 1),
                device_id TEXT NOT NULL,
                device_name TEXT NOT NULL,
                cert_der BLOB NOT NULL,
                key_der BLOB NOT NULL,
                created_at INTEGER NOT NULL
            );

            CREATE TABLE IF NOT EXISTS paired_devices (
                device_id TEXT PRIMARY KEY,
                device_name TEXT NOT NULL,
                fingerprint TEXT NOT NULL UNIQUE,
                paired_at INTEGER NOT NULL,
                last_seen INTEGER NOT NULL,
                revoked INTEGER NOT NULL DEFAULT 0
            );
            "#,
        )?;
        Ok(())
    }

    /// Load or generate and persist the local device identity.
    pub fn get_or_create_identity(&self, default_device_name: &str) -> Result<DeviceIdentity> {
        let conn = self.conn.lock().expect("sqlite mutex poisoned");
        let existing: Option<(String, String, Vec<u8>, Vec<u8>)> = conn
            .query_row(
                "SELECT device_id, device_name, cert_der, key_der FROM local_identity WHERE id = 1",
                [],
                |row| Ok((row.get(0)?, row.get(1)?, row.get(2)?, row.get(3)?)),
            )
            .optional()?;

        if let Some((device_id, device_name, cert_der, key_der)) = existing {
            return Ok(DeviceIdentity::from_der(
                device_id,
                device_name,
                cert_der,
                key_der,
            ));
        }

        let device_id = uuid::Uuid::new_v4().to_string();
        let identity = DeviceIdentity::generate(&device_id, default_device_name)?;
        let now = now_unix();

        conn.execute(
            "INSERT INTO local_identity (id, device_id, device_name, cert_der, key_der, created_at)
             VALUES (1, ?1, ?2, ?3, ?4, ?5)",
            params![
                identity.device_id,
                identity.device_name,
                identity.cert_der,
                identity.key_der,
                now
            ],
        )?;

        Ok(identity)
    }

    /// Save or update a paired device (clears revocation if re-paired).
    pub fn upsert_paired_device(
        &self,
        device_id: &str,
        device_name: &str,
        fingerprint: &str,
    ) -> Result<PairedDevice> {
        let now = now_unix();
        let conn = self.conn.lock().expect("sqlite mutex poisoned");
        conn.execute(
            "INSERT INTO paired_devices (device_id, device_name, fingerprint, paired_at, last_seen, revoked)
             VALUES (?1, ?2, ?3, ?4, ?4, 0)
             ON CONFLICT(device_id) DO UPDATE SET
                device_name = excluded.device_name,
                fingerprint = excluded.fingerprint,
                paired_at = excluded.paired_at,
                last_seen = excluded.last_seen,
                revoked = 0",
            params![device_id, device_name, fingerprint, now],
        )?;
        Ok(PairedDevice {
            device_id: device_id.to_string(),
            device_name: device_name.to_string(),
            fingerprint: fingerprint.to_string(),
            paired_at: now,
            last_seen: now,
            revoked: false,
        })
    }

    /// Check if a certificate fingerprint belongs to an active (non-revoked) paired device.
    pub fn is_fingerprint_trusted(&self, fingerprint: &str) -> Result<bool> {
        let conn = self.conn.lock().expect("sqlite mutex poisoned");
        let trusted: Option<i64> = conn
            .query_row(
                "SELECT 1 FROM paired_devices WHERE fingerprint = ?1 AND revoked = 0",
                params![fingerprint],
                |row| row.get(0),
            )
            .optional()?;
        Ok(trusted.is_some())
    }

    /// Update last_seen timestamp for a paired device.
    pub fn touch_device(&self, device_id: &str) -> Result<()> {
        let now = now_unix();
        let conn = self.conn.lock().expect("sqlite mutex poisoned");
        conn.execute(
            "UPDATE paired_devices SET last_seen = ?2 WHERE device_id = ?1",
            params![device_id, now],
        )?;
        Ok(())
    }

    /// Revoke trust for a paired device without deleting its audit record.
    pub fn revoke_device(&self, device_id: &str) -> Result<bool> {
        let conn = self.conn.lock().expect("sqlite mutex poisoned");
        let rows = conn.execute(
            "UPDATE paired_devices SET revoked = 1 WHERE device_id = ?1",
            params![device_id],
        )?;
        Ok(rows > 0)
    }

    /// Permanently delete a paired device record.
    pub fn remove_device(&self, device_id: &str) -> Result<bool> {
        let conn = self.conn.lock().expect("sqlite mutex poisoned");
        let rows = conn.execute(
            "DELETE FROM paired_devices WHERE device_id = ?1",
            params![device_id],
        )?;
        Ok(rows > 0)
    }

    /// List all paired devices (optionally filtering out revoked ones).
    pub fn list_devices(&self, include_revoked: bool) -> Result<Vec<PairedDevice>> {
        let conn = self.conn.lock().expect("sqlite mutex poisoned");
        let sql = if include_revoked {
            "SELECT device_id, device_name, fingerprint, paired_at, last_seen, revoked
             FROM paired_devices ORDER BY last_seen DESC"
        } else {
            "SELECT device_id, device_name, fingerprint, paired_at, last_seen, revoked
             FROM paired_devices WHERE revoked = 0 ORDER BY last_seen DESC"
        };
        let mut stmt = conn.prepare(sql)?;
        let rows = stmt.query_map([], |row| {
            let revoked_int: i64 = row.get(5)?;
            Ok(PairedDevice {
                device_id: row.get(0)?,
                device_name: row.get(1)?,
                fingerprint: row.get(2)?,
                paired_at: row.get(3)?,
                last_seen: row.get(4)?,
                revoked: revoked_int != 0,
            })
        })?;
        let mut devices = Vec::new();
        for item in rows {
            devices.push(item?);
        }
        Ok(devices)
    }
}

fn now_unix() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_secs() as i64
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn sqlite_identity_and_pairing_lifecycle() {
        let store = LocalStore::open_in_memory().unwrap();
        let id1 = store.get_or_create_identity("Desktop").unwrap();
        let id2 = store.get_or_create_identity("Ignored").unwrap();
        assert_eq!(id1.device_id, id2.device_id);
        assert_eq!(id1.fingerprint, id2.fingerprint);

        store
            .upsert_paired_device("phone-1", "Pixel 9", "abcd1234")
            .unwrap();
        assert!(store.is_fingerprint_trusted("abcd1234").unwrap());
        assert_eq!(store.list_devices(false).unwrap().len(), 1);

        assert!(store.revoke_device("phone-1").unwrap());
        assert!(!store.is_fingerprint_trusted("abcd1234").unwrap());
        assert_eq!(store.list_devices(false).unwrap().len(), 0);
        assert_eq!(store.list_devices(true).unwrap().len(), 1);

        assert!(store.remove_device("phone-1").unwrap());
        assert_eq!(store.list_devices(true).unwrap().len(), 0);
    }
}
