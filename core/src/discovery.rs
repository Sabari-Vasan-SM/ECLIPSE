use crate::error::{EclipseError, Result};
use mdns_sd::{ServiceDaemon, ServiceEvent, ServiceInfo};
use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::net::IpAddr;
use tokio::sync::mpsc;

pub const DEFAULT_SERVICE_TYPE: &str = "_eclipse._udp.local.";

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct DiscoveredDevice {
    pub device_id: String,
    pub device_name: String,
    pub device_role: String,
    pub fingerprint_prefix: String,
    pub protocol_version: String,
    pub caps: Vec<String>,
    pub addresses: Vec<IpAddr>,
    pub port: u16,
    pub fullname: String,
}

#[derive(Debug, Clone)]
pub enum DiscoveryEvent {
    Found(DiscoveredDevice),
    Removed { fullname: String },
}

/// Local mDNS/DNS-SD advertiser and browser for serverless LAN discovery.
pub struct MdnsDiscovery {
    daemon: ServiceDaemon,
    service_type: String,
}

impl MdnsDiscovery {
    pub fn new() -> Result<Self> {
        Self::with_service_type(DEFAULT_SERVICE_TYPE)
    }

    pub fn with_service_type(service_type: impl Into<String>) -> Result<Self> {
        let daemon = ServiceDaemon::new()
            .map_err(|e| EclipseError::Discovery(format!("Failed to start mDNS daemon: {e}")))?;
        Ok(Self {
            daemon,
            service_type: service_type.into(),
        })
    }

    /// Advertise this device on the local network via mDNS/DNS-SD per docs/PROTOCOL.md §1.
    pub fn advertise(
        &self,
        device_id: &str,
        device_name: &str,
        device_role: &str,
        fingerprint: &str,
        caps_csv: &str,
        port: u16,
    ) -> Result<String> {
        let sanitized: String = device_name
            .chars()
            .map(|c| if c.is_ascii_alphanumeric() { c } else { '-' })
            .take(40)
            .collect();
        let short_id = &device_id[..device_id.len().min(8)];
        let instance_name = format!("{sanitized}-{short_id}");
        let host_name = format!("eclipse-{short_id}.local.");
        let fp_prefix = &fingerprint[..fingerprint.len().min(16)];

        let mut properties = HashMap::new();
        properties.insert("v".to_string(), "1".to_string());
        properties.insert("id".to_string(), device_id.to_string());
        properties.insert("name".to_string(), device_name.to_string());
        properties.insert("role".to_string(), device_role.to_string());
        properties.insert("fp".to_string(), fp_prefix.to_string());
        if !caps_csv.is_empty() {
            properties.insert("caps".to_string(), caps_csv.to_string());
        }

        let service_info = ServiceInfo::new(
            &self.service_type,
            &instance_name,
            &host_name,
            "",
            port,
            Some(properties),
        )
        .map_err(|e| EclipseError::Discovery(format!("Invalid mDNS service info: {e}")))?
        .enable_addr_auto();

        let fullname = service_info.get_fullname().to_string();
        self.daemon
            .register(service_info)
            .map_err(|e| EclipseError::Discovery(format!("Failed to register mDNS service: {e}")))?;

        Ok(fullname)
    }

    /// Unregister a previously advertised service.
    pub fn unadvertise(&self, fullname: &str) -> Result<()> {
        self.daemon
            .unregister(fullname)
            .map_err(|e| EclipseError::Discovery(format!("Failed to unregister mDNS service: {e}")))?;
        Ok(())
    }

    /// Browse for nearby ECLIPSE devices on the local network.
    pub fn browse(&self) -> Result<mpsc::Receiver<DiscoveryEvent>> {
        let receiver = self
            .daemon
            .browse(&self.service_type)
            .map_err(|e| EclipseError::Discovery(format!("Failed to start mDNS browse: {e}")))?;

        let (tx, rx) = mpsc::channel(64);
        std::thread::spawn(move || {
            while let Ok(event) = receiver.recv() {
                match event {
                    ServiceEvent::ServiceResolved(info) => {
                        let props = info.get_properties();
                        let device_id = props
                            .get_property_val_str("id")
                            .unwrap_or_default()
                            .to_string();
                        if device_id.is_empty() {
                            continue;
                        }
                        let caps: Vec<String> = props
                            .get_property_val_str("caps")
                            .unwrap_or_default()
                            .split(',')
                            .filter(|s| !s.is_empty())
                            .map(|s| s.trim().to_string())
                            .collect();

                        let device = DiscoveredDevice {
                            device_id,
                            device_name: props
                                .get_property_val_str("name")
                                .unwrap_or("Unknown")
                                .to_string(),
                            device_role: props
                                .get_property_val_str("role")
                                .unwrap_or("unknown")
                                .to_string(),
                            fingerprint_prefix: props
                                .get_property_val_str("fp")
                                .unwrap_or_default()
                                .to_string(),
                            protocol_version: props
                                .get_property_val_str("v")
                                .unwrap_or("1")
                                .to_string(),
                            caps,
                            addresses: info.get_addresses().iter().copied().collect(),
                            port: info.get_port(),
                            fullname: info.get_fullname().to_string(),
                        };
                        if tx.blocking_send(DiscoveryEvent::Found(device)).is_err() {
                            break;
                        }
                    }
                    ServiceEvent::ServiceRemoved(_, fullname) => {
                        if tx
                            .blocking_send(DiscoveryEvent::Removed { fullname })
                            .is_err()
                        {
                            break;
                        }
                    }
                    _ => {}
                }
            }
        });

        Ok(rx)
    }

    pub fn shutdown(self) -> Result<()> {
        self.daemon
            .shutdown()
            .map_err(|e| EclipseError::Discovery(format!("Failed to shutdown mDNS daemon: {e}")))?;
        Ok(())
    }
}
