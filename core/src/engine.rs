use crate::discovery::{DiscoveryEvent, MdnsDiscovery};
use crate::error::{EclipseError, Result};
use crate::identity::{compute_pairing_code, DeviceIdentity};
use crate::protocol::{
    encode_control_json_bytes, read_control_message, read_control_raw, write_control_message,
    ControlMessage, FileStreamHeader, VideoFrame, FILE_CHUNK_SIZE, PROTOCOL_VERSION,
};
use crate::storage::{LocalStore, PairedDevice};
use crate::transport::{create_client_endpoint, create_server_endpoint, peer_fingerprint, TrustPolicy};
use serde_json::json;
use std::collections::VecDeque;
use std::net::{IpAddr, SocketAddr};
use std::path::Path;
use std::sync::{Arc, Mutex};
use tokio::sync::{mpsc, oneshot};

const MAX_EVENT_QUEUE: usize = 512;
const MAX_VIDEO_QUEUE: usize = 120;

struct ActiveSession {
    peer_device_id: String,
    conn: quinn::Connection,
    control_tx: mpsc::Sender<Vec<u8>>,
    video_tx: mpsc::Sender<VideoFrame>,
}

struct PendingPairing {
    device_id: String,
    tx: oneshot::Sender<bool>,
}

pub struct EclipseEngine {
    runtime: tokio::runtime::Runtime,
    store: LocalStore,
    identity: DeviceIdentity,
    role: String,
    events: Arc<Mutex<VecDeque<String>>>,
    video_frames: Arc<Mutex<VecDeque<VideoFrame>>>,
    mdns: Arc<Mutex<Option<MdnsDiscovery>>>,
    advertised_fullname: Arc<Mutex<Option<String>>>,
    discovery_task: Arc<Mutex<Option<tokio::task::JoinHandle<()>>>>,
    server_task: Arc<Mutex<Option<tokio::task::JoinHandle<()>>>>,
    server_endpoint: Arc<Mutex<Option<quinn::Endpoint>>>,
    active_session: Arc<Mutex<Option<ActiveSession>>>,
    pending_pairing: Arc<Mutex<Option<PendingPairing>>>,
}

impl EclipseEngine {
    pub fn new(
        storage_dir: impl AsRef<Path>,
        device_name: &str,
        role: &str,
    ) -> Result<Self> {
        std::fs::create_dir_all(storage_dir.as_ref())?;
        let db_path = storage_dir.as_ref().join("eclipse.db");
        let store = LocalStore::open(db_path)?;
        let identity = store.get_or_create_identity(device_name)?;

        let runtime = tokio::runtime::Builder::new_multi_thread()
            .enable_all()
            .thread_name("eclipse-core")
            .build()?;

        Ok(Self {
            runtime,
            store,
            identity,
            role: role.to_string(),
            events: Arc::new(Mutex::new(VecDeque::with_capacity(64))),
            video_frames: Arc::new(Mutex::new(VecDeque::with_capacity(30))),
            mdns: Arc::new(Mutex::new(None)),
            advertised_fullname: Arc::new(Mutex::new(None)),
            discovery_task: Arc::new(Mutex::new(None)),
            server_task: Arc::new(Mutex::new(None)),
            server_endpoint: Arc::new(Mutex::new(None)),
            active_session: Arc::new(Mutex::new(None)),
            pending_pairing: Arc::new(Mutex::new(None)),
        })
    }

    pub fn identity(&self) -> &DeviceIdentity {
        &self.identity
    }

    pub fn local_identity_json(&self) -> String {
        json!({
            "device_id": self.identity.device_id,
            "device_name": self.identity.device_name,
            "fingerprint": self.identity.fingerprint,
        })
        .to_string()
    }

    pub fn list_paired_devices_json(&self) -> Result<String> {
        let devices: Vec<PairedDevice> = self.store.list_devices(false)?;
        Ok(serde_json::to_string(&devices)?)
    }

    pub fn revoke_device(&self, device_id: &str) -> Result<bool> {
        let revoked = self.store.revoke_device(device_id)?;
        let should_disconnect = {
            let guard = self.active_session.lock().unwrap();
            guard
                .as_ref()
                .map(|s| s.peer_device_id == device_id)
                .unwrap_or(false)
        };
        if should_disconnect {
            self.disconnect();
        }
        Ok(revoked)
    }

    pub fn poll_event(&self) -> Option<String> {
        self.events.lock().unwrap().pop_front()
    }

    pub fn poll_video_frame(&self) -> Option<VideoFrame> {
        self.video_frames.lock().unwrap().pop_front()
    }

    fn push_event(events: &Arc<Mutex<VecDeque<String>>>, event_name: &str, data: serde_json::Value) {
        let payload = json!({
            "event": event_name,
            "data": data,
        })
        .to_string();
        let mut q = events.lock().unwrap();
        if q.len() >= MAX_EVENT_QUEUE {
            q.pop_front();
        }
        q.push_back(payload);
    }

    fn ensure_mdns(&self) -> Result<()> {
        let mut guard = self.mdns.lock().unwrap();
        if guard.is_none() {
            *guard = Some(MdnsDiscovery::new()?);
        }
        Ok(())
    }

    pub fn start_discovery(&self) -> Result<()> {
        self.ensure_mdns()?;
        let mut rx = {
            let guard = self.mdns.lock().unwrap();
            guard.as_ref().unwrap().browse()?
        };

        let events = self.events.clone();
        let local_id = self.identity.device_id.clone();

        let handle = self.runtime.spawn(async move {
            while let Some(ev) = rx.recv().await {
                if let DiscoveryEvent::Found(dev) = ev {
                    if dev.device_id == local_id {
                        continue;
                    }
                    let host = dev
                        .addresses
                        .iter()
                        .find(|ip| ip.is_ipv4())
                        .or_else(|| dev.addresses.first())
                        .map(|ip| ip.to_string())
                        .unwrap_or_default();
                    if host.is_empty() {
                        continue;
                    }
                    Self::push_event(
                        &events,
                        "device_discovered",
                        json!({
                            "device_id": dev.device_id,
                            "name": dev.device_name,
                            "host": host,
                            "port": dev.port,
                            "role": dev.device_role,
                            "fp": dev.fingerprint_prefix,
                            "caps": dev.caps,
                        }),
                    );
                }
            }
        });

        let mut task_guard = self.discovery_task.lock().unwrap();
        if let Some(old) = task_guard.take() {
            old.abort();
        }
        *task_guard = Some(handle);
        Ok(())
    }

    pub fn stop_discovery(&self) {
        if let Some(handle) = self.discovery_task.lock().unwrap().take() {
            handle.abort();
        }
    }

    pub fn start_advertising(&self, port: u16, caps_csv: &str) -> Result<()> {
        self.ensure_mdns()?;
        let guard = self.mdns.lock().unwrap();
        let mdns = guard.as_ref().unwrap();
        let fullname = mdns.advertise(
            &self.identity.device_id,
            &self.identity.device_name,
            &self.role,
            &self.identity.fingerprint,
            caps_csv,
            port,
        )?;
        *self.advertised_fullname.lock().unwrap() = Some(fullname);
        Ok(())
    }

    pub fn stop_advertising(&self) {
        if let Some(fullname) = self.advertised_fullname.lock().unwrap().take() {
            if let Some(mdns) = self.mdns.lock().unwrap().as_ref() {
                let _ = mdns.unadvertise(&fullname);
            }
        }
    }

    /// Start the QUIC server (used primarily by Android host) and return the bound UDP port.
    pub fn start_server(&self, preferred_port: u16) -> Result<u16> {
        self.stop_server();
        let _guard = self.runtime.enter();

        let dual_addr: SocketAddr = format!("[::]:{preferred_port}")
            .parse()
            .map_err(|e| EclipseError::InvalidArgument(format!("Invalid port: {e}")))?;
        let v4_addr: SocketAddr = format!("0.0.0.0:{preferred_port}")
            .parse()
            .map_err(|e| EclipseError::InvalidArgument(format!("Invalid port: {e}")))?;

        let endpoint = create_server_endpoint(dual_addr, &self.identity, TrustPolicy::Pairing)
            .or_else(|_| create_server_endpoint(v4_addr, &self.identity, TrustPolicy::Pairing))
            .or_else(|e| {
                if preferred_port != 0 {
                    let fallback_v6: SocketAddr = "[::]:0".parse().unwrap();
                    let fallback_v4: SocketAddr = "0.0.0.0:0".parse().unwrap();
                    create_server_endpoint(fallback_v6, &self.identity, TrustPolicy::Pairing)
                        .or_else(|_| {
                            create_server_endpoint(fallback_v4, &self.identity, TrustPolicy::Pairing)
                        })
                } else {
                    Err(e)
                }
            })?;

        let local_port = endpoint
            .local_addr()
            .map_err(|e| EclipseError::Transport(format!("Failed to get local addr: {e}")))?
            .port();

        *self.server_endpoint.lock().unwrap() = Some(endpoint.clone());

        let store = self.store.clone();
        let identity = self.identity.clone();
        let events = self.events.clone();
        let video_frames = self.video_frames.clone();
        let active_session = self.active_session.clone();
        let pending_pairing = self.pending_pairing.clone();

        let handle = self.runtime.spawn(async move {
            while let Some(incoming) = endpoint.accept().await {
                let conn = match incoming.await {
                    Ok(c) => c,
                    Err(e) => {
                        Self::push_event(
                            &events,
                            "error",
                            json!({"code": "accept_failed", "message": e.to_string()}),
                        );
                        continue;
                    }
                };

                let store = store.clone();
                let identity = identity.clone();
                let events = events.clone();
                let video_frames = video_frames.clone();
                let active_session = active_session.clone();
                let pending_pairing = pending_pairing.clone();

                tokio::spawn(async move {
                    if let Err(e) = Self::handle_server_connection(
                        conn,
                        store,
                        identity,
                        events.clone(),
                        video_frames,
                        active_session,
                        pending_pairing,
                    )
                    .await
                    {
                        Self::push_event(
                            &events,
                            "disconnected",
                            json!({"device_id": "", "reason": e.to_string()}),
                        );
                    }
                });
            }
        });

        *self.server_task.lock().unwrap() = Some(handle);
        Ok(local_port)
    }

    pub fn stop_server(&self) {
        if let Some(handle) = self.server_task.lock().unwrap().take() {
            handle.abort();
        }
        if let Some(ep) = self.server_endpoint.lock().unwrap().take() {
            ep.close(0u32.into(), b"server_stopped");
        }
    }

    async fn handle_server_connection(
        conn: quinn::Connection,
        store: LocalStore,
        identity: DeviceIdentity,
        events: Arc<Mutex<VecDeque<String>>>,
        video_frames: Arc<Mutex<VecDeque<VideoFrame>>>,
        active_session: Arc<Mutex<Option<ActiveSession>>>,
        pending_pairing: Arc<Mutex<Option<PendingPairing>>>,
    ) -> Result<()> {
        let peer_fp = peer_fingerprint(&conn)
            .ok_or_else(|| EclipseError::Unauthorized("Missing peer certificate".into()))?;

        let (mut send, mut recv) = conn
            .accept_bi()
            .await
            .map_err(|e| EclipseError::Transport(format!("Failed to accept control stream: {e}")))?;

        let hello = read_control_message(&mut recv)
            .await?
            .ok_or_else(|| EclipseError::Protocol("EOF before Hello".into()))?;

        let (peer_device_id, peer_device_name) = match hello {
            ControlMessage::Hello {
                device_id,
                device_name,
                ..
            } => (device_id, device_name),
            _ => {
                return Err(EclipseError::Protocol("Expected Hello as first message".into()));
            }
        };

        let mut is_paired = store.is_fingerprint_trusted(&peer_fp)?;
        let ack = ControlMessage::HelloAck {
            protocol_version: PROTOCOL_VERSION,
            device_id: identity.device_id.clone(),
            device_name: identity.device_name.clone(),
            paired: is_paired,
            caps: vec![
                "h264".into(),
                "h265".into(),
                "files".into(),
                "clipboard".into(),
                "notif".into(),
                "input".into(),
            ],
        };
        write_control_message(&mut send, &ack).await?;

        if !is_paired {
            let pair_req = read_control_message(&mut recv)
                .await?
                .ok_or_else(|| EclipseError::Protocol("EOF before PairRequest".into()))?;

            match pair_req {
                ControlMessage::PairRequest {
                    device_id,
                    device_name,
                    ..
                } => {
                    let sas_code = compute_pairing_code(&identity.fingerprint, &peer_fp);
                    let (tx, rx) = oneshot::channel();
                    *pending_pairing.lock().unwrap() = Some(PendingPairing {
                        device_id: device_id.clone(),
                        tx,
                    });

                    Self::push_event(
                        &events,
                        "pairing_required",
                        json!({
                            "device_id": device_id,
                            "device_name": device_name,
                            "fingerprint": peer_fp,
                            "sas_code": sas_code,
                        }),
                    );

                    let accepted = rx.await.unwrap_or(false);
                    if accepted {
                        store.upsert_paired_device(&device_id, &device_name, &peer_fp)?;
                        write_control_message(
                            &mut send,
                            &ControlMessage::PairResponse {
                                accepted: true,
                                reason: None,
                            },
                        )
                        .await?;
                        is_paired = true;
                    } else {
                        write_control_message(
                            &mut send,
                            &ControlMessage::PairResponse {
                                accepted: false,
                                reason: Some("User rejected pairing".into()),
                            },
                        )
                        .await?;
                        conn.close(0u32.into(), b"pairing_rejected");
                        return Ok(());
                    }
                }
                _ => {
                    return Err(EclipseError::Unauthorized(
                        "Peer not paired and did not send PairRequest".into(),
                    ));
                }
            }
        } else {
            let _ = store.touch_device(&peer_device_id);
        }

        if is_paired {
            Self::run_session_loops(
                conn,
                send,
                recv,
                peer_device_id,
                peer_device_name,
                events,
                video_frames,
                active_session,
            )
            .await?;
        }
        Ok(())
    }

    /// Connect as a client (Desktop -> Android).
    pub fn connect(
        &self,
        host: &str,
        port: u16,
        expected_device_id: Option<&str>,
    ) -> Result<()> {
        self.disconnect();
        let _guard = self.runtime.enter();

        let ip: IpAddr = host
            .parse()
            .map_err(|e| EclipseError::InvalidArgument(format!("Invalid IP '{host}': {e}")))?;
        let remote_addr = SocketAddr::new(ip, port);

        let bind_addr: SocketAddr = if remote_addr.is_ipv6() {
            "[::]:0".parse().unwrap()
        } else {
            "0.0.0.0:0".parse().unwrap()
        };
        let endpoint = create_client_endpoint(bind_addr, &self.identity, TrustPolicy::Pairing)?;

        let store = self.store.clone();
        let identity = self.identity.clone();
        let role = self.role.clone();
        let events = self.events.clone();
        let video_frames = self.video_frames.clone();
        let active_session = self.active_session.clone();
        let pending_pairing = self.pending_pairing.clone();
        let expected_id = expected_device_id.map(|s| s.to_string());

        self.runtime.spawn(async move {
            let connecting = match endpoint.connect(remote_addr, "eclipse.local") {
                Ok(c) => c,
                Err(e) => {
                    Self::push_event(
                        &events,
                        "error",
                        json!({"code": "connect_failed", "message": e.to_string()}),
                    );
                    return;
                }
            };

            let conn = match connecting.await {
                Ok(c) => c,
                Err(e) => {
                    Self::push_event(
                        &events,
                        "error",
                        json!({"code": "handshake_failed", "message": e.to_string()}),
                    );
                    return;
                }
            };

            let peer_fp = match peer_fingerprint(&conn) {
                Some(fp) => fp,
                None => {
                    Self::push_event(
                        &events,
                        "error",
                        json!({"code": "missing_cert", "message": "Peer presented no certificate"}),
                    );
                    return;
                }
            };

            let (mut send, mut recv) = match conn.open_bi().await {
                Ok(s) => s,
                Err(e) => {
                    Self::push_event(
                        &events,
                        "error",
                        json!({"code": "stream_failed", "message": e.to_string()}),
                    );
                    return;
                }
            };

            let hello = ControlMessage::Hello {
                protocol_version: PROTOCOL_VERSION,
                device_id: identity.device_id.clone(),
                device_name: identity.device_name.clone(),
                role,
                caps: vec![
                    "h264".into(),
                    "h265".into(),
                    "files".into(),
                    "clipboard".into(),
                    "notif".into(),
                    "input".into(),
                ],
            };
            if let Err(e) = write_control_message(&mut send, &hello).await {
                Self::push_event(
                    &events,
                    "error",
                    json!({"code": "hello_send_failed", "message": e.to_string()}),
                );
                return;
            }

            let ack = match read_control_message(&mut recv).await {
                Ok(Some(ControlMessage::HelloAck {
                    device_id,
                    device_name,
                    paired,
                    ..
                })) => (device_id, device_name, paired),
                Ok(_) => {
                    Self::push_event(
                        &events,
                        "error",
                        json!({"code": "protocol_error", "message": "Expected HelloAck"}),
                    );
                    return;
                }
                Err(e) => {
                    Self::push_event(
                        &events,
                        "error",
                        json!({"code": "hello_ack_failed", "message": e.to_string()}),
                    );
                    return;
                }
            };

            let (peer_device_id, peer_device_name, peer_paired) = ack;
            if let Some(ref expected) = expected_id {
                if !expected.is_empty() && expected != &peer_device_id {
                    Self::push_event(
                        &events,
                        "error",
                        json!({"code": "device_id_mismatch", "message": "Peer device ID mismatch"}),
                    );
                    conn.close(0u32.into(), b"id_mismatch");
                    return;
                }
            }

            let locally_trusted = store.is_fingerprint_trusted(&peer_fp).unwrap_or(false);
            if !(peer_paired && locally_trusted) {
                let sas_code = compute_pairing_code(&identity.fingerprint, &peer_fp);
                let req = ControlMessage::PairRequest {
                    device_id: identity.device_id.clone(),
                    device_name: identity.device_name.clone(),
                    fingerprint: identity.fingerprint.clone(),
                    sas_code: sas_code.clone(),
                };
                if let Err(e) = write_control_message(&mut send, &req).await {
                    Self::push_event(
                        &events,
                        "error",
                        json!({"code": "pair_req_failed", "message": e.to_string()}),
                    );
                    return;
                }

                let (tx, rx) = oneshot::channel::<bool>();
                {
                    let mut guard = pending_pairing.lock().unwrap();
                    *guard = Some(PendingPairing {
                        device_id: peer_device_id.clone(),
                        tx,
                    });
                }

                Self::push_event(
                    &events,
                    "pairing_required",
                    json!({
                        "device_id": peer_device_id,
                        "device_name": peer_device_name,
                        "fingerprint": peer_fp,
                        "sas_code": sas_code,
                    }),
                );

                let local_fut = async {
                    tokio::time::timeout(std::time::Duration::from_secs(60), rx)
                        .await
                        .ok()
                        .and_then(|r| r.ok())
                        .unwrap_or(false)
                };
                let remote_fut = async { read_control_message(&mut recv).await };
                let (local_ok, remote_msg) = tokio::join!(local_fut, remote_fut);

                if !local_ok {
                    Self::push_event(
                        &events,
                        "disconnected",
                        json!({"device_id": peer_device_id, "reason": "Pairing rejected locally"}),
                    );
                    conn.close(0u32.into(), b"pairing_rejected");
                    return;
                }

                match remote_msg {
                    Ok(Some(ControlMessage::PairResponse { accepted: true, .. })) => {
                        let _ = store.upsert_paired_device(&peer_device_id, &peer_device_name, &peer_fp);
                    }
                    Ok(Some(ControlMessage::PairResponse { accepted: false, reason })) => {
                        Self::push_event(
                            &events,
                            "disconnected",
                            json!({"device_id": peer_device_id, "reason": reason.unwrap_or_else(|| "Pairing rejected".into())}),
                        );
                        conn.close(0u32.into(), b"pairing_rejected");
                        return;
                    }
                    _ => {
                        Self::push_event(
                            &events,
                            "disconnected",
                            json!({"device_id": peer_device_id, "reason": "Pairing failed or closed"}),
                        );
                        return;
                    }
                }
            } else {
                let _ = store.touch_device(&peer_device_id);
            }

            if let Err(e) = Self::run_session_loops(
                conn,
                send,
                recv,
                peer_device_id.clone(),
                peer_device_name,
                events.clone(),
                video_frames,
                active_session,
            )
            .await
            {
                Self::push_event(
                    &events,
                    "disconnected",
                    json!({"device_id": peer_device_id, "reason": e.to_string()}),
                );
            }
        });

        Ok(())
    }

    #[allow(clippy::too_many_arguments)]
    async fn run_session_loops(
        conn: quinn::Connection,
        mut ctrl_send: quinn::SendStream,
        mut ctrl_recv: quinn::RecvStream,
        peer_device_id: String,
        peer_device_name: String,
        events: Arc<Mutex<VecDeque<String>>>,
        video_frames: Arc<Mutex<VecDeque<VideoFrame>>>,
        active_session: Arc<Mutex<Option<ActiveSession>>>,
    ) -> Result<()> {
        let (control_tx, mut control_rx) = mpsc::channel::<Vec<u8>>(256);
        let (video_tx, mut video_rx) = mpsc::channel::<VideoFrame>(64);

        {
            let mut guard = active_session.lock().unwrap();
            *guard = Some(ActiveSession {
                peer_device_id: peer_device_id.clone(),
                conn: conn.clone(),
                control_tx,
                video_tx,
            });
        }

        Self::push_event(
            &events,
            "connected",
            json!({
                "device_id": peer_device_id,
                "device_name": peer_device_name,
            }),
        );

        // Control writer task
        let ctrl_writer = tokio::spawn(async move {
            while let Some(json_bytes) = control_rx.recv().await {
                if let Ok(frame) = encode_control_json_bytes(&json_bytes) {
                    if ctrl_send.write_all(&frame).await.is_err() {
                        break;
                    }
                }
            }
        });

        // Video writer task (used by Android host)
        let conn_vid_out = conn.clone();
        let vid_writer = tokio::spawn(async move {
            let mut stream: Option<quinn::SendStream> = None;
            while let Some(frame) = video_rx.recv().await {
                if stream.is_none() {
                    match conn_vid_out.open_uni().await {
                        Ok(s) => stream = Some(s),
                        Err(_) => break,
                    }
                }
                if let Some(ref mut s) = stream {
                    if frame.write_to(s).await.is_err() {
                        break;
                    }
                }
            }
        });

        // Incoming unidirectional streams (Video frames on Desktop)
        let conn_uni = conn.clone();
        let video_q = video_frames.clone();
        let uni_reader = tokio::spawn(async move {
            while let Ok(mut recv) = conn_uni.accept_uni().await {
                let video_q = video_q.clone();
                tokio::spawn(async move {
                    while let Ok(Some(frame)) = VideoFrame::read_from(&mut recv).await {
                        let mut q = video_q.lock().unwrap();
                        if q.len() >= MAX_VIDEO_QUEUE {
                            q.pop_front();
                        }
                        q.push_back(frame);
                    }
                });
            }
        });

        // Incoming bidirectional streams (File transfer streams)
        let conn_bi = conn.clone();
        let events_bi = events.clone();
        let bi_reader = tokio::spawn(async move {
            while let Ok((_send, mut recv)) = conn_bi.accept_bi().await {
                let events_bi = events_bi.clone();
                tokio::spawn(async move {
                    if let Ok(hdr) = FileStreamHeader::read_from(&mut recv).await {
                        let mut received: u64 = 0;
                        let mut buf = vec![0u8; FILE_CHUNK_SIZE];
                        loop {
                            match recv.read(&mut buf).await {
                                Ok(Some(n)) => {
                                    received += n as u64;
                                    Self::push_event(
                                        &events_bi,
                                        "file_progress",
                                        json!({
                                            "transfer_id": hdr.transfer_id,
                                            "bytes_transferred": received,
                                            "total_bytes": hdr.total_size,
                                            "completed": false,
                                            "error": null,
                                        }),
                                    );
                                }
                                Ok(None) => {
                                    Self::push_event(
                                        &events_bi,
                                        "file_progress",
                                        json!({
                                            "transfer_id": hdr.transfer_id,
                                            "bytes_transferred": received,
                                            "total_bytes": hdr.total_size,
                                            "completed": received == hdr.total_size,
                                            "error": if received == hdr.total_size { serde_json::Value::Null } else { json!("Incomplete file stream") },
                                        }),
                                    );
                                    break;
                                }
                                Err(e) => {
                                    Self::push_event(
                                        &events_bi,
                                        "file_progress",
                                        json!({
                                            "transfer_id": hdr.transfer_id,
                                            "bytes_transferred": received,
                                            "total_bytes": hdr.total_size,
                                            "completed": false,
                                            "error": e.to_string(),
                                        }),
                                    );
                                    break;
                                }
                            }
                        }
                    }
                });
            }
        });

        // Control reader loop
        while let Ok(Some(raw_json)) = read_control_raw(&mut ctrl_recv).await {
            if let Ok(val) = serde_json::from_slice::<serde_json::Value>(&raw_json) {
                Self::push_event(&events, "control", val);
            }
        }

        ctrl_writer.abort();
        vid_writer.abort();
        uni_reader.abort();
        bi_reader.abort();
        active_session.lock().unwrap().take();
        Self::push_event(
            &events,
            "disconnected",
            json!({"device_id": peer_device_id, "reason": "control_stream_closed"}),
        );
        Ok(())
    }

    pub fn confirm_pairing(&self, device_id: &str, accepted: bool) -> bool {
        let mut guard = self.pending_pairing.lock().unwrap();
        if let Some(pending) = guard.take() {
            if pending.device_id == device_id || device_id.is_empty() {
                return pending.tx.send(accepted).is_ok();
            }
            *guard = Some(pending);
        }
        false
    }

    pub fn disconnect(&self) {
        if let Some(session) = self.active_session.lock().unwrap().take() {
            session.conn.close(0u32.into(), b"user_disconnect");
        }
    }

    pub fn send_control_json(&self, control_json: &str) -> Result<()> {
        let tx = {
            let guard = self.active_session.lock().unwrap();
            guard
                .as_ref()
                .map(|s| s.control_tx.clone())
                .ok_or_else(|| EclipseError::Transport("No active connection".into()))?
        };
        tx.try_send(control_json.as_bytes().to_vec())
            .map_err(|e| EclipseError::Transport(format!("Control channel full/closed: {e}")))
    }

    pub fn send_video_frame(&self, frame: VideoFrame) -> Result<()> {
        let tx = {
            let guard = self.active_session.lock().unwrap();
            guard
                .as_ref()
                .map(|s| s.video_tx.clone())
                .ok_or_else(|| EclipseError::Transport("No active connection".into()))?
        };
        tx.try_send(frame)
            .map_err(|e| EclipseError::Transport(format!("Video channel full/closed: {e}")))
    }

    pub fn send_file(&self, transfer_id: &str, local_path: &str, _remote_path: &str) -> Result<()> {
        let conn = {
            let guard = self.active_session.lock().unwrap();
            guard
                .as_ref()
                .map(|s| s.conn.clone())
                .ok_or_else(|| EclipseError::Transport("No active connection".into()))?
        };

        let transfer_id = transfer_id.to_string();
        let local_path = local_path.to_string();
        let events = self.events.clone();

        self.runtime.spawn(async move {
            let mut file = match tokio::fs::File::open(&local_path).await {
                Ok(f) => f,
                Err(e) => {
                    Self::push_event(
                        &events,
                        "file_progress",
                        json!({
                            "transfer_id": transfer_id,
                            "bytes_transferred": 0,
                            "total_bytes": 0,
                            "completed": false,
                            "error": e.to_string(),
                        }),
                    );
                    return;
                }
            };

            let total_size = file.metadata().await.map(|m| m.len()).unwrap_or(0);
            let (mut send, _recv) = match conn.open_bi().await {
                Ok(s) => s,
                Err(e) => {
                    Self::push_event(
                        &events,
                        "file_progress",
                        json!({
                            "transfer_id": transfer_id,
                            "bytes_transferred": 0,
                            "total_bytes": total_size,
                            "completed": false,
                            "error": e.to_string(),
                        }),
                    );
                    return;
                }
            };

            let hdr = FileStreamHeader {
                transfer_id: transfer_id.clone(),
                total_size,
            };
            if let Err(e) = hdr.write_to(&mut send).await {
                Self::push_event(
                    &events,
                    "file_progress",
                    json!({
                        "transfer_id": transfer_id,
                        "bytes_transferred": 0,
                        "total_bytes": total_size,
                        "completed": false,
                        "error": e.to_string(),
                    }),
                );
                return;
            }

            use tokio::io::AsyncReadExt;
            let mut buf = vec![0u8; FILE_CHUNK_SIZE];
            let mut sent: u64 = 0;
            loop {
                match file.read(&mut buf).await {
                    Ok(0) => break,
                    Ok(n) => {
                        if let Err(e) = send.write_all(&buf[..n]).await {
                            Self::push_event(
                                &events,
                                "file_progress",
                                json!({
                                    "transfer_id": transfer_id,
                                    "bytes_transferred": sent,
                                    "total_bytes": total_size,
                                    "completed": false,
                                    "error": e.to_string(),
                                }),
                            );
                            return;
                        }
                        sent += n as u64;
                        Self::push_event(
                            &events,
                            "file_progress",
                            json!({
                                "transfer_id": transfer_id,
                                "bytes_transferred": sent,
                                "total_bytes": total_size,
                                "completed": false,
                                "error": null,
                            }),
                        );
                    }
                    Err(e) => {
                        Self::push_event(
                            &events,
                            "file_progress",
                            json!({
                                "transfer_id": transfer_id,
                                "bytes_transferred": sent,
                                "total_bytes": total_size,
                                "completed": false,
                                "error": e.to_string(),
                            }),
                        );
                        return;
                    }
                }
            }

            let _ = send.finish();
            Self::push_event(
                &events,
                "file_progress",
                json!({
                    "transfer_id": transfer_id,
                    "bytes_transferred": sent,
                    "total_bytes": total_size,
                    "completed": true,
                    "error": null,
                }),
            );
        });

        Ok(())
    }
}
