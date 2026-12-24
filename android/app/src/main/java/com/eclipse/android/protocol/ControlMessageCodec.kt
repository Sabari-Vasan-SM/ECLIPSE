package com.eclipse.android.protocol

import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.floatOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.longOrNull
import kotlinx.serialization.json.put

/**
 * Pure-Kotlin serializer/parser for Control Stream JSON messages defined in docs/PROTOCOL.md.
 */
object ControlMessageCodec {

    sealed interface IncomingControl {
        data class MouseEvent(
            val action: String,
            val x: Float,
            val y: Float,
            val button: String,
            val dx: Float,
            val dy: Float
        ) : IncomingControl

        data class KeyEvent(
            val action: String,
            val keyCode: Long,
            val modifiers: Int,
            val text: String
        ) : IncomingControl

        data class NavAction(val action: String) : IncomingControl

        data class AppListRequest(val includeIcons: Boolean) : IncomingControl

        data class LaunchAppRequest(val packageName: String) : IncomingControl

        data class ClipboardUpdate(
            val mimeType: String,
            val text: String,
            val tsMs: Long,
            val origin: String
        ) : IncomingControl

        data class NotificationAction(
            val key: String,
            val actionId: String
        ) : IncomingControl

        data class VideoConfig(
            val codec: String,
            val width: Int,
            val height: Int,
            val fps: Int,
            val bitrateBps: Int
        ) : IncomingControl

        data class VideoFeedback(
            val targetBitrateBps: Int,
            val requestKeyframe: Boolean,
            val packetLossPct: Float,
            val rttMs: Int
        ) : IncomingControl

        data class FileListRequest(val path: String) : IncomingControl

        data class FileTransferRequest(
            val transferId: String,
            val direction: String,
            val remotePath: String,
            val sizeBytes: Long,
            val sha256: String?
        ) : IncomingControl

        data class Ping(val tsMs: Long) : IncomingControl
        data class SessionLock(val locked: Boolean) : IncomingControl
        data class Disconnect(val reason: String) : IncomingControl
        data class Unknown(val type: String) : IncomingControl
    }

    fun parse(jsonObject: JsonObject): IncomingControl {
        val type = jsonObject["type"]?.jsonPrimitive?.content.orEmpty()
        return when (type) {
            "MouseEvent" -> IncomingControl.MouseEvent(
                action = jsonObject["action"]?.jsonPrimitive?.content.orEmpty(),
                x = jsonObject["x"]?.jsonPrimitive?.floatOrNull ?: 0f,
                y = jsonObject["y"]?.jsonPrimitive?.floatOrNull ?: 0f,
                button = jsonObject["button"]?.jsonPrimitive?.content ?: "none",
                dx = jsonObject["dx"]?.jsonPrimitive?.floatOrNull ?: 0f,
                dy = jsonObject["dy"]?.jsonPrimitive?.floatOrNull ?: 0f
            )

            "KeyEvent" -> IncomingControl.KeyEvent(
                action = jsonObject["action"]?.jsonPrimitive?.content.orEmpty(),
                keyCode = jsonObject["key_code"]?.jsonPrimitive?.longOrNull ?: 0L,
                modifiers = jsonObject["modifiers"]?.jsonPrimitive?.intOrNull ?: 0,
                text = jsonObject["text"]?.jsonPrimitive?.content.orEmpty()
            )

            "NavAction" -> IncomingControl.NavAction(
                action = jsonObject["action"]?.jsonPrimitive?.content.orEmpty()
            )

            "AppListRequest" -> IncomingControl.AppListRequest(
                includeIcons = jsonObject["include_icons"]?.jsonPrimitive?.booleanOrNull ?: true
            )

            "LaunchAppRequest" -> IncomingControl.LaunchAppRequest(
                packageName = jsonObject["package_name"]?.jsonPrimitive?.content.orEmpty()
            )

            "ClipboardUpdate" -> IncomingControl.ClipboardUpdate(
                mimeType = jsonObject["mime_type"]?.jsonPrimitive?.content ?: "text/plain",
                text = jsonObject["text"]?.jsonPrimitive?.content.orEmpty(),
                tsMs = jsonObject["ts_ms"]?.jsonPrimitive?.longOrNull ?: 0L,
                origin = jsonObject["origin"]?.jsonPrimitive?.content.orEmpty()
            )

            "NotificationAction" -> IncomingControl.NotificationAction(
                key = jsonObject["key"]?.jsonPrimitive?.content.orEmpty(),
                actionId = jsonObject["action_id"]?.jsonPrimitive?.content.orEmpty()
            )

            "VideoConfig" -> IncomingControl.VideoConfig(
                codec = jsonObject["codec"]?.jsonPrimitive?.content ?: "h264",
                width = jsonObject["width"]?.jsonPrimitive?.intOrNull ?: 1920,
                height = jsonObject["height"]?.jsonPrimitive?.intOrNull ?: 1080,
                fps = jsonObject["fps"]?.jsonPrimitive?.intOrNull ?: 60,
                bitrateBps = jsonObject["bitrate_bps"]?.jsonPrimitive?.intOrNull ?: 6_000_000
            )

            "VideoFeedback" -> IncomingControl.VideoFeedback(
                targetBitrateBps = jsonObject["target_bitrate_bps"]?.jsonPrimitive?.intOrNull ?: 6_000_000,
                requestKeyframe = jsonObject["request_keyframe"]?.jsonPrimitive?.booleanOrNull ?: false,
                packetLossPct = jsonObject["packet_loss_pct"]?.jsonPrimitive?.floatOrNull ?: 0f,
                rttMs = jsonObject["rtt_ms"]?.jsonPrimitive?.intOrNull ?: 0
            )

            "FileListRequest" -> IncomingControl.FileListRequest(
                path = jsonObject["path"]?.jsonPrimitive?.content.orEmpty()
            )

            "FileTransferRequest" -> IncomingControl.FileTransferRequest(
                transferId = jsonObject["transfer_id"]?.jsonPrimitive?.content.orEmpty(),
                direction = jsonObject["direction"]?.jsonPrimitive?.content.orEmpty(),
                remotePath = jsonObject["remote_path"]?.jsonPrimitive?.content.orEmpty(),
                sizeBytes = jsonObject["size_bytes"]?.jsonPrimitive?.longOrNull ?: 0L,
                sha256 = jsonObject["sha256"]?.jsonPrimitive?.content
            )

            "Ping" -> IncomingControl.Ping(
                tsMs = jsonObject["ts_ms"]?.jsonPrimitive?.longOrNull ?: 0L
            )

            "SessionLock" -> IncomingControl.SessionLock(
                locked = jsonObject["locked"]?.jsonPrimitive?.booleanOrNull ?: false
            )

            "Disconnect" -> IncomingControl.Disconnect(
                reason = jsonObject["reason"]?.jsonPrimitive?.content.orEmpty()
            )

            else -> IncomingControl.Unknown(type)
        }
    }

    fun parseRaw(jsonString: String): IncomingControl {
        val element: JsonElement = EclipseJson.codec.parseToJsonElement(jsonString)
        return parse(element.jsonObject)
    }

    fun encodeAppListResponse(apps: List<AppInfoDto>): String = buildJsonObject {
        put("type", "AppListResponse")
        put("apps", buildJsonArray {
            apps.forEach { app ->
                add(buildJsonObject {
                    put("package_name", app.packageName)
                    put("label", app.label)
                    put("version", app.version)
                    put("icon_png_base64", app.iconPngBase64)
                })
            }
        })
    }.toString()

    fun encodeLaunchAppResponse(packageName: String, ok: Boolean, error: String? = null): String =
        buildJsonObject {
            put("type", "LaunchAppResponse")
            put("package_name", packageName)
            put("ok", ok)
            put("error", error?.let { JsonPrimitive(it) } ?: JsonPrimitive(null as String?))
        }.toString()

    fun encodeClipboardUpdate(text: String, tsMs: Long = System.currentTimeMillis()): String =
        buildJsonObject {
            put("type", "ClipboardUpdate")
            put("mime_type", "text/plain")
            put("text", text)
            put("ts_ms", tsMs)
            put("origin", "android")
        }.toString()

    fun encodeNotificationEvent(
        action: String,
        key: String,
        packageName: String,
        appName: String,
        title: String,
        text: String,
        tsMs: Long,
        actions: List<NotificationActionDto>
    ): String = buildJsonObject {
        put("type", "NotificationEvent")
        put("action", action)
        put("key", key)
        put("package_name", packageName)
        put("app_name", appName)
        put("title", title)
        put("text", text)
        put("ts_ms", tsMs)
        put("actions", buildJsonArray {
            actions.forEach { act ->
                add(buildJsonObject {
                    put("id", act.id)
                    put("title", act.title)
                })
            }
        })
    }.toString()

    fun encodeFileListResponse(
        path: String,
        entries: List<FileEntryDto>,
        error: String? = null
    ): String = buildJsonObject {
        put("type", "FileListResponse")
        put("path", path)
        put("entries", buildJsonArray {
            entries.forEach { entry ->
                add(buildJsonObject {
                    put("name", entry.name)
                    put("path", entry.path)
                    put("is_dir", entry.isDir)
                    put("size_bytes", entry.sizeBytes)
                    put("modified_ms", entry.modifiedMs)
                })
            }
        })
        put("error", error?.let { JsonPrimitive(it) } ?: JsonPrimitive(null as String?))
    }.toString()

    fun encodeFileTransferAck(transferId: String, accepted: Boolean, error: String? = null): String =
        buildJsonObject {
            put("type", "FileTransferAck")
            put("transfer_id", transferId)
            put("accepted", accepted)
            put("error", error?.let { JsonPrimitive(it) } ?: JsonPrimitive(null as String?))
        }.toString()

    fun encodePong(tsMs: Long): String = buildJsonObject {
        put("type", "Pong")
        put("ts_ms", tsMs)
    }.toString()
}
