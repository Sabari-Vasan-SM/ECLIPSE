package com.eclipse.android.protocol

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement

object EclipseJson {
    val codec = Json {
        ignoreUnknownKeys = true
        encodeDefaults = true
        explicitNulls = true
    }
}

@Serializable
data class LocalIdentity(
    @SerialName("device_id") val deviceId: String = "",
    @SerialName("device_name") val deviceName: String = "",
    val fingerprint: String = ""
)

@Serializable
data class PairedDevice(
    @SerialName("device_id") val deviceId: String,
    @SerialName("device_name") val deviceName: String,
    val fingerprint: String = "",
    @SerialName("paired_at_ms") val pairedAtMs: Long = 0L
)

@Serializable
data class PairingRequestInfo(
    @SerialName("device_id") val deviceId: String,
    @SerialName("device_name") val deviceName: String,
    val fingerprint: String,
    @SerialName("sas_code") val sasCode: String
)

@Serializable
data class NativeEventEnvelope(
    val event: String,
    val data: JsonElement? = null
)

@Serializable
data class ConnectedEventData(
    @SerialName("device_id") val deviceId: String,
    @SerialName("device_name") val deviceName: String
)

@Serializable
data class DisconnectedEventData(
    @SerialName("device_id") val deviceId: String = "",
    val reason: String = ""
)

@Serializable
data class FileProgressEventData(
    @SerialName("transfer_id") val transferId: String,
    @SerialName("bytes_transferred") val bytesTransferred: Long,
    @SerialName("total_bytes") val totalBytes: Long,
    val completed: Boolean = false,
    val error: String? = null
)

@Serializable
data class ErrorEventData(
    val code: String = "",
    val message: String = ""
)

@Serializable
data class AppInfoDto(
    @SerialName("package_name") val packageName: String,
    val label: String,
    val version: String = "",
    @SerialName("icon_png_base64") val iconPngBase64: String = ""
)

@Serializable
data class NotificationActionDto(
    val id: String,
    val title: String
)

@Serializable
data class FileEntryDto(
    val name: String,
    val path: String,
    @SerialName("is_dir") val isDir: Boolean,
    @SerialName("size_bytes") val sizeBytes: Long,
    @SerialName("modified_ms") val modifiedMs: Long
)

object ProtocolConstants {
    const val PROTOCOL_VERSION = 1
    const val DEFAULT_PORT = 42420
    const val DEFAULT_CAPS_CSV = "h264,h265,files,clipboard,notif,input"

    const val CODEC_H264 = 1
    const val CODEC_H265 = 2

    const val VIDEO_FLAG_KEYFRAME = 0x01
    const val VIDEO_FLAG_CONFIG = 0x02

    const val MOD_SHIFT = 1
    const val MOD_CTRL = 2
    const val MOD_ALT = 4
    const val MOD_META = 8
}
