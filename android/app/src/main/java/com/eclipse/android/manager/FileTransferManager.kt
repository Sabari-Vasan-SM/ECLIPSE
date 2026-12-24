package com.eclipse.android.manager

import com.eclipse.android.protocol.FileEntryDto
import java.io.File
import java.io.RandomAccessFile

/**
 * Local file browsing & chunked streaming manager constrained strictly to [rootDir].
 * Prevents directory traversal outside the configured root.
 */
class FileTransferManager(private val rootDir: File) {

    fun resolveSafePath(relativePath: String): File {
        val cleaned = relativePath.trim().trimStart('/')
        val rootCanonical = rootDir.canonicalFile
        val target = if (cleaned.isEmpty()) {
            rootCanonical
        } else {
            File(rootCanonical, cleaned).canonicalFile
        }
        val rootPath = rootCanonical.path
        val targetPath = target.path
        val isWithinRoot = targetPath == rootPath ||
            targetPath.startsWith(if (rootPath.endsWith(File.separator)) rootPath else "$rootPath${File.separator}")
        require(isWithinRoot) { "Path escapes root directory: $relativePath" }
        return target
    }

    fun listDirectory(relativePath: String = ""): Result<List<FileEntryDto>> = runCatching {
        val dir = resolveSafePath(relativePath)
        require(dir.exists() && dir.isDirectory) { "Not a readable directory: $relativePath" }

        val rootPath = rootDir.canonicalFile.path
        val children = dir.listFiles().orEmpty()
        children
            .sortedWith(compareByDescending<File> { it.isDirectory }.thenBy { it.name.lowercase() })
            .map { file ->
                val rel = file.canonicalFile.path
                    .removePrefix(rootPath)
                    .trimStart(File.separatorChar)
                    .replace(File.separatorChar, '/')
                FileEntryDto(
                    name = file.name,
                    path = rel,
                    isDir = file.isDirectory,
                    sizeBytes = if (file.isDirectory) 0L else file.length(),
                    modifiedMs = file.lastModified()
                )
            }
    }

    fun readChunk(relativePath: String, offset: Long, chunkSize: Int = DEFAULT_CHUNK_SIZE): ByteArray {
        require(offset >= 0L) { "Negative offset: $offset" }
        require(chunkSize > 0) { "Invalid chunkSize: $chunkSize" }
        val file = resolveSafePath(relativePath)
        require(file.exists() && file.isFile) { "File not found: $relativePath" }

        RandomAccessFile(file, "r").use { raf ->
            if (offset >= raf.length()) return ByteArray(0)
            raf.seek(offset)
            val remaining = (raf.length() - offset).coerceAtMost(chunkSize.toLong()).toInt()
            val buffer = ByteArray(remaining)
            val read = raf.read(buffer)
            return if (read <= 0) ByteArray(0) else if (read == remaining) buffer else buffer.copyOf(read)
        }
    }

    fun writeChunk(relativePath: String, offset: Long, data: ByteArray) {
        require(offset >= 0L) { "Negative offset: $offset" }
        val file = resolveSafePath(relativePath)
        file.parentFile?.mkdirs()
        RandomAccessFile(file, "rw").use { raf ->
            raf.seek(offset)
            raf.write(data)
        }
    }

    companion object {
        const val DEFAULT_CHUNK_SIZE = 65_536
    }
}
