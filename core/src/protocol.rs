use crate::error::{EclipseError, Result};
use bytes::{Buf, BufMut, Bytes, BytesMut};
use serde::{Deserialize, Serialize};
use tokio::io::{AsyncRead, AsyncReadExt, AsyncWrite, AsyncWriteExt};

pub const PROTOCOL_VERSION: u32 = 1;
pub const MAX_CONTROL_FRAME_BYTES: usize = 1_048_576; // 1 MiB
pub const VIDEO_STREAM_TAG: u8 = 0x01;
pub const FILE_STREAM_TAG: u8 = 0x02;
pub const FILE_CHUNK_SIZE: usize = 65_536; // 64 KiB

pub const CODEC_H264: u8 = 0x01;
pub const CODEC_H265: u8 = 0x02;

pub const VIDEO_FLAG_KEYFRAME: u8 = 0x01;
pub const VIDEO_FLAG_CONFIG: u8 = 0x02;

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct AppEntry {
    pub package_name: String,
    pub label: String,
    pub version: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub icon_png_base64: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct NotificationActionItem {
    pub id: String,
    pub title: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct FileEntry {
    pub name: String,
    pub path: String,
    pub is_dir: bool,
    pub size_bytes: u64,
    pub modified_ms: u64,
}

/// Control Stream messages per docs/PROTOCOL.md §3.2.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(tag = "type")]
pub enum ControlMessage {
    Hello {
        protocol_version: u32,
        device_id: String,
        device_name: String,
        role: String,
        caps: Vec<String>,
    },
    HelloAck {
        protocol_version: u32,
        device_id: String,
        device_name: String,
        paired: bool,
        caps: Vec<String>,
    },
    PairRequest {
        device_id: String,
        device_name: String,
        fingerprint: String,
        sas_code: String,
    },
    PairResponse {
        accepted: bool,
        #[serde(default)]
        reason: Option<String>,
    },
    SessionLock {
        locked: bool,
    },
    Ping {
        ts_ms: u64,
    },
    Pong {
        ts_ms: u64,
    },
    Disconnect {
        reason: String,
    },
    MouseEvent {
        action: String,
        x: f64,
        y: f64,
        button: String,
        dx: f64,
        dy: f64,
    },
    KeyEvent {
        action: String,
        key_code: u32,
        modifiers: u32,
        #[serde(default)]
        text: Option<String>,
    },
    NavAction {
        action: String,
    },
    AppListRequest {
        include_icons: bool,
    },
    AppListResponse {
        apps: Vec<AppEntry>,
    },
    LaunchAppRequest {
        package_name: String,
    },
    LaunchAppResponse {
        package_name: String,
        ok: bool,
        #[serde(default)]
        error: Option<String>,
    },
    ClipboardUpdate {
        mime_type: String,
        text: String,
        ts_ms: u64,
        origin: String,
    },
    NotificationEvent {
        action: String,
        key: String,
        package_name: String,
        app_name: String,
        title: String,
        text: String,
        ts_ms: u64,
        actions: Vec<NotificationActionItem>,
    },
    NotificationAction {
        key: String,
        action_id: String,
    },
    VideoConfig {
        codec: String,
        width: u32,
        height: u32,
        fps: u32,
        bitrate_bps: u64,
    },
    VideoFeedback {
        target_bitrate_bps: u64,
        request_keyframe: bool,
        packet_loss_pct: f32,
        rtt_ms: u32,
    },
    FileListRequest {
        path: String,
    },
    FileListResponse {
        path: String,
        entries: Vec<FileEntry>,
        #[serde(default)]
        error: Option<String>,
    },
    FileTransferRequest {
        transfer_id: String,
        direction: String,
        remote_path: String,
        size_bytes: u64,
        #[serde(default)]
        sha256: Option<String>,
    },
    FileTransferAck {
        transfer_id: String,
        accepted: bool,
        #[serde(default)]
        error: Option<String>,
    },
}

/// Encode a `ControlMessage` into a 4-byte u32BE length-prefixed JSON frame.
pub fn encode_control_frame(msg: &ControlMessage) -> Result<Bytes> {
    let json = serde_json::to_vec(msg)?;
    encode_control_json_bytes(&json)
}

/// Encode raw JSON bytes into a 4-byte u32BE length-prefixed frame.
pub fn encode_control_json_bytes(json: &[u8]) -> Result<Bytes> {
    if json.len() > MAX_CONTROL_FRAME_BYTES {
        return Err(EclipseError::Protocol(format!(
            "Control frame exceeds 1 MiB limit: {} bytes",
            json.len()
        )));
    }
    let mut buf = BytesMut::with_capacity(4 + json.len());
    buf.put_u32(json.len() as u32);
    buf.extend_from_slice(json);
    Ok(buf.freeze())
}

/// Write a `ControlMessage` frame to an async writer.
pub async fn write_control_message<W: AsyncWrite + Unpin>(
    writer: &mut W,
    msg: &ControlMessage,
) -> Result<()> {
    let frame = encode_control_frame(msg)?;
    writer.write_all(&frame).await?;
    writer.flush().await?;
    Ok(())
}

/// Read a single length-prefixed `ControlMessage` frame from an async reader.
/// Returns `Ok(None)` on clean EOF before the length header.
pub async fn read_control_message<R: AsyncRead + Unpin>(
    reader: &mut R,
) -> Result<Option<ControlMessage>> {
    let raw = match read_control_raw(reader).await? {
        Some(b) => b,
        None => return Ok(None),
    };
    let msg: ControlMessage = serde_json::from_slice(&raw)?;
    Ok(Some(msg))
}

/// Read a single length-prefixed JSON payload as raw bytes.
pub async fn read_control_raw<R: AsyncRead + Unpin>(reader: &mut R) -> Result<Option<Vec<u8>>> {
    let mut len_buf = [0u8; 4];
    match reader.read_exact(&mut len_buf).await {
        Ok(_) => {}
        Err(e) if e.kind() == std::io::ErrorKind::UnexpectedEof => return Ok(None),
        Err(e) => return Err(e.into()),
    }
    let len = u32::from_be_bytes(len_buf) as usize;
    if len == 0 || len > MAX_CONTROL_FRAME_BYTES {
        return Err(EclipseError::Protocol(format!(
            "Invalid control frame length: {len}"
        )));
    }
    let mut payload = vec![0u8; len];
    reader.read_exact(&mut payload).await?;
    Ok(Some(payload))
}

/// Binary Video Frame per docs/PROTOCOL.md §3.3.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct VideoFrame {
    pub codec: u8,
    pub flags: u8,
    pub pts_us: u64,
    pub width: u16,
    pub height: u16,
    pub data: Vec<u8>,
}

impl VideoFrame {
    /// Encode into the 19-byte header + Annex-B NAL payload format.
    pub fn encode(&self) -> Bytes {
        let frame_len = 15 + self.data.len();
        let mut buf = BytesMut::with_capacity(4 + frame_len);
        buf.put_u32(frame_len as u32);
        buf.put_u8(VIDEO_STREAM_TAG);
        buf.put_u8(self.codec);
        buf.put_u8(self.flags);
        buf.put_u64(self.pts_us);
        buf.put_u16(self.width);
        buf.put_u16(self.height);
        buf.extend_from_slice(&self.data);
        buf.freeze()
    }

    /// Write this video frame to an async writer.
    pub async fn write_to<W: AsyncWrite + Unpin>(&self, writer: &mut W) -> Result<()> {
        let bytes = self.encode();
        writer.write_all(&bytes).await?;
        Ok(())
    }

    /// Read a video frame from an async reader. Returns `Ok(None)` on clean EOF.
    pub async fn read_from<R: AsyncRead + Unpin>(reader: &mut R) -> Result<Option<Self>> {
        let mut len_buf = [0u8; 4];
        match reader.read_exact(&mut len_buf).await {
            Ok(_) => {}
            Err(e) if e.kind() == std::io::ErrorKind::UnexpectedEof => return Ok(None),
            Err(e) => return Err(e.into()),
        }
        let frame_len = u32::from_be_bytes(len_buf) as usize;
        if !(15..=16 * 1024 * 1024).contains(&frame_len) {
            return Err(EclipseError::Protocol(format!(
                "Invalid video frame length: {frame_len}"
            )));
        }
        let mut body = vec![0u8; frame_len];
        reader.read_exact(&mut body).await?;
        let mut slice = &body[..];
        let tag = slice.get_u8();
        if tag != VIDEO_STREAM_TAG {
            return Err(EclipseError::Protocol(format!(
                "Unexpected video stream tag: {tag}"
            )));
        }
        let codec = slice.get_u8();
        let flags = slice.get_u8();
        let pts_us = slice.get_u64();
        let width = slice.get_u16();
        let height = slice.get_u16();
        let data = slice.to_vec();
        Ok(Some(Self {
            codec,
            flags,
            pts_us,
            width,
            height,
            data,
        }))
    }
}

/// File transfer stream header per docs/PROTOCOL.md §3.4.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct FileStreamHeader {
    pub transfer_id: String,
    pub total_size: u64,
}

impl FileStreamHeader {
    pub fn encode(&self) -> Result<Bytes> {
        let id_bytes = self.transfer_id.as_bytes();
        if id_bytes.len() > u16::MAX as usize {
            return Err(EclipseError::Protocol("transfer_id too long".into()));
        }
        let mut buf = BytesMut::with_capacity(1 + 2 + id_bytes.len() + 8);
        buf.put_u8(FILE_STREAM_TAG);
        buf.put_u16(id_bytes.len() as u16);
        buf.extend_from_slice(id_bytes);
        buf.put_u64(self.total_size);
        Ok(buf.freeze())
    }

    pub async fn write_to<W: AsyncWrite + Unpin>(&self, writer: &mut W) -> Result<()> {
        let bytes = self.encode()?;
        writer.write_all(&bytes).await?;
        Ok(())
    }

    pub async fn read_from<R: AsyncRead + Unpin>(reader: &mut R) -> Result<Self> {
        let mut tag_buf = [0u8; 1];
        reader.read_exact(&mut tag_buf).await?;
        if tag_buf[0] != FILE_STREAM_TAG {
            return Err(EclipseError::Protocol(format!(
                "Unexpected file stream tag: {}",
                tag_buf[0]
            )));
        }
        let mut id_len_buf = [0u8; 2];
        reader.read_exact(&mut id_len_buf).await?;
        let id_len = u16::from_be_bytes(id_len_buf) as usize;
        let mut id_bytes = vec![0u8; id_len];
        reader.read_exact(&mut id_bytes).await?;
        let transfer_id = String::from_utf8(id_bytes)
            .map_err(|e| EclipseError::Protocol(format!("Invalid UTF-8 transfer_id: {e}")))?;

        let mut size_buf = [0u8; 8];
        reader.read_exact(&mut size_buf).await?;
        let total_size = u64::from_be_bytes(size_buf);

        Ok(Self {
            transfer_id,
            total_size,
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Cursor;

    #[tokio::test]
    async fn control_message_roundtrip() {
        let msg = ControlMessage::MouseEvent {
            action: "down".into(),
            x: 0.42,
            y: 0.75,
            button: "left".into(),
            dx: 0.0,
            dy: 0.0,
        };
        let mut buf = Vec::new();
        write_control_message(&mut buf, &msg).await.unwrap();
        let mut cursor = Cursor::new(buf);
        let decoded = read_control_message(&mut cursor).await.unwrap().unwrap();
        assert_eq!(msg, decoded);
    }

    #[tokio::test]
    async fn video_frame_roundtrip() {
        let frame = VideoFrame {
            codec: CODEC_H264,
            flags: VIDEO_FLAG_KEYFRAME | VIDEO_FLAG_CONFIG,
            pts_us: 123_456_789,
            width: 1920,
            height: 1080,
            data: vec![0, 0, 0, 1, 0x67, 0x42, 0x00, 0x1f],
        };
        let mut buf = Vec::new();
        frame.write_to(&mut buf).await.unwrap();
        assert_eq!(buf.len(), 19 + frame.data.len());
        let mut cursor = Cursor::new(buf);
        let decoded = VideoFrame::read_from(&mut cursor).await.unwrap().unwrap();
        assert_eq!(frame, decoded);
    }

    #[tokio::test]
    async fn file_stream_header_roundtrip() {
        let hdr = FileStreamHeader {
            transfer_id: "550e8400-e29b-41d4-a716-446655440000".into(),
            total_size: 1_048_576,
        };
        let mut buf = Vec::new();
        hdr.write_to(&mut buf).await.unwrap();
        let mut cursor = Cursor::new(buf);
        let decoded = FileStreamHeader::read_from(&mut cursor).await.unwrap();
        assert_eq!(hdr, decoded);
    }
}
