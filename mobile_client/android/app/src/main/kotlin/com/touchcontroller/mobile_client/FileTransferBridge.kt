package com.touchcontroller.mobile_client

import android.Manifest
import android.app.Activity
import android.content.ContentResolver
import android.content.ContentValues
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.webkit.MimeTypeMap
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.net.InetSocketAddress
import java.net.Socket
import java.nio.charset.StandardCharsets

/**
 * Native streaming TCP file transfer bridge (port 8892) for Android.
 * Streams documents and multi-GB files directly between ContentResolver URIs,
 * MediaStore Downloads, and raw TCP sockets using a 256 KB buffer (~1 MB RAM).
 */
class FileTransferBridge(private val activity: Activity) {

    companion object {
        const val METHOD_CHANNEL = "com.touchcontroller.mobile_client/files"
        const val EVENT_CHANNEL = "com.touchcontroller.mobile_client/file_events"
        const val PICK_FILES_REQUEST_CODE = 44892
        const val CHUNK_SIZE = 256 * 1024
        const val SOCKET_BUFFER = 512 * 1024
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private var eventSink: EventChannel.EventSink? = null
    private var pendingPickResult: MethodChannel.Result? = null
    private var transferThread: Thread? = null
    @Volatile private var activeSocket: Socket? = null
    @Volatile private var cancelRequested = false
    @Volatile private var isBusy = false

    fun register(messenger: BinaryMessenger) {
        MethodChannel(messenger, METHOD_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "pickFiles" -> launchDocumentPicker(result)
                "uploadFiles" -> {
                    if (isBusy) {
                        result.error("BUSY", "Another file transfer is already active", null)
                        return@setMethodCallHandler
                    }
                    val host = call.argument<String>("host") ?: "127.0.0.1"
                    val port = call.argument<Int>("port") ?: 8892
                    @Suppress("UNCHECKED_CAST")
                    val files = call.argument<List<Map<String, Any>>>("files") ?: emptyList()
                    if (files.isEmpty()) {
                        result.success(false)
                        return@setMethodCallHandler
                    }
                    startUploadBatch(host, port, files, result)
                }
                "downloadFile" -> {
                    if (isBusy) {
                        result.error("BUSY", "Another file transfer is already active", null)
                        return@setMethodCallHandler
                    }
                    val host = call.argument<String>("host") ?: "127.0.0.1"
                    val port = call.argument<Int>("port") ?: 8892
                    val fileName = call.argument<String>("name") ?: ""
                    val expectedSize = (call.argument<Number>("size")?.toLong()) ?: 0L
                    if (fileName.isEmpty()) {
                        result.error("INVALID_ARGS", "Missing file name", null)
                        return@setMethodCallHandler
                    }
                    startDownload(host, port, fileName, expectedSize, result)
                }
                "cancelTransfer" -> {
                    cancelTransfer()
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }

        EventChannel(messenger, EVENT_CHANNEL).setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                eventSink = events
            }

            override fun onCancel(arguments: Any?) {
                eventSink = null
            }
        })
    }

    private fun emitEvent(payload: Map<String, Any?>) {
        mainHandler.post {
            try {
                eventSink?.success(payload)
            } catch (_: Exception) {}
        }
    }

    private fun launchDocumentPicker(result: MethodChannel.Result) {
        pendingPickResult?.error("CANCELLED", "File picker replaced by a new request", null)
        pendingPickResult = result
        try {
            val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = "*/*"
                putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            activity.startActivityForResult(intent, PICK_FILES_REQUEST_CODE)
        } catch (e: Exception) {
            pendingPickResult = null
            result.error("PICKER_ERROR", e.message ?: "Unable to open document picker", null)
        }
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != PICK_FILES_REQUEST_CODE) {
            return false
        }
        val callback = pendingPickResult ?: return true
        pendingPickResult = null

        if (resultCode != Activity.RESULT_OK || data == null) {
            callback.success(emptyList<Map<String, Any>>())
            return true
        }

        val uris = ArrayList<Uri>()
        val clip = data.clipData
        if (clip != null && clip.itemCount > 0) {
            for (i in 0 until clip.itemCount) {
                clip.getItemAt(i)?.uri?.let { uris.add(it) }
            }
        } else {
            data.data?.let { uris.add(it) }
        }

        val resolver = activity.contentResolver
        val picked = ArrayList<Map<String, Any>>(uris.size)
        for (uri in uris) {
            try {
                resolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
            } catch (_: Exception) {}
            val meta = queryUriMetadata(resolver, uri)
            picked.add(
                mapOf(
                    "uri" to uri.toString(),
                    "name" to meta.first,
                    "size" to meta.second
                )
            )
        }
        callback.success(picked)
        return true
    }

    private fun queryUriMetadata(resolver: ContentResolver, uri: Uri): Pair<String, Long> {
        var displayName = "shared_file_${System.currentTimeMillis()}"
        var size = -1L
        try {
            resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE), null, null, null)?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val nameIdx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (nameIdx >= 0 && !cursor.isNull(nameIdx)) {
                        val candidate = cursor.getString(nameIdx)?.trim()
                        if (!candidate.isNullOrEmpty()) displayName = candidate
                    }
                    val sizeIdx = cursor.getColumnIndex(OpenableColumns.SIZE)
                    if (sizeIdx >= 0 && !cursor.isNull(sizeIdx)) {
                        size = cursor.getLong(sizeIdx)
                    }
                }
            }
        } catch (_: Exception) {}

        if (size < 0L) {
            try {
                resolver.openAssetFileDescriptor(uri, "r")?.use { afd ->
                    if (afd.length >= 0L) size = afd.length
                }
            } catch (_: Exception) {}
        }
        return Pair(displayName, size)
    }

    private fun connectSocketWithRetry(host: String, port: Int): Socket {
        var lastEx: Exception? = null
        for (attempt in 0 until 3) {
            if (cancelRequested) throw IOException("Transfer cancelled")
            val sock = Socket()
            try {
                sock.sendBufferSize = SOCKET_BUFFER
                sock.receiveBufferSize = SOCKET_BUFFER
                sock.tcpNoDelay = true
                sock.soTimeout = 60_000
                sock.connect(InetSocketAddress(host, port), 8_000)
                activeSocket = sock
                return sock
            } catch (e: Exception) {
                lastEx = e
                try { sock.close() } catch (_: Exception) {}
                if (attempt < 2) {
                    try { Thread.sleep(280L) } catch (_: InterruptedException) {}
                }
            }
        }
        throw (lastEx ?: IOException("Failed to connect to $host:$port"))
    }

    private fun readLineStrict(input: InputStream, maxBytes: Int = 65536): String {
        val out = ByteArrayOutputStream(256)
        while (out.size() < maxBytes) {
            val b = input.read()
            if (b == -1) break
            if (b == '\n'.code) break
            out.write(b)
        }
        return String(out.toByteArray(), StandardCharsets.UTF_8).trim()
    }

    private fun startUploadBatch(
        host: String,
        port: Int,
        files: List<Map<String, Any>>,
        result: MethodChannel.Result
    ) {
        cancelRequested = false
        isBusy = true
        result.success(true)

        transferThread = Thread {
            val savedNames = ArrayList<String>(files.size)
            try {
                val resolver = activity.contentResolver
                val buffer = ByteArray(CHUNK_SIZE)

                for (idx in files.indices) {
                    if (cancelRequested) {
                        emitEvent(mapOf("type" to "cancelled", "direction" to "upload"))
                        return@Thread
                    }

                    val entry = files[idx]
                    val uriStr = entry["uri"]?.toString() ?: continue
                    val uri = Uri.parse(uriStr)
                    val queried = queryUriMetadata(resolver, uri)
                    val fileName = (entry["name"]?.toString()?.takeIf { it.isNotBlank() }) ?: queried.first
                    var fileSize = (entry["size"] as? Number)?.toLong() ?: queried.second
                    if (fileSize < 0L) fileSize = queried.second

                    var sock: Socket? = null
                    try {
                        sock = connectSocketWithRetry(host, port)
                        val input = sock.getInputStream()
                        val output = sock.getOutputStream()

                        val headerJson = JSONObject().apply {
                            put("op", "upload")
                            put("name", fileName)
                            put("size", fileSize)
                        }.toString() + "\n"
                        output.write(headerJson.toByteArray(StandardCharsets.UTF_8))
                        output.flush()

                        val readyLine = readLineStrict(input)
                        if (readyLine.isEmpty()) throw IOException("PC file server closed before ready ack")
                        val ready = JSONObject(readyLine)
                        if (ready.optString("status") != "ready") {
                            throw IOException(ready.optString("error", "PC rejected upload"))
                        }
                        val targetName = ready.optString("target_name", fileName)

                        val startNs = System.nanoTime()
                        var lastEmitNs = 0L
                        var transferred = 0L

                        emitProgress(
                            direction = "upload",
                            fileName = targetName,
                            transferred = 0L,
                            total = fileSize.coerceAtLeast(0L),
                            fileIndex = idx,
                            fileCount = files.size,
                            speedBps = 0L
                        )

                        resolver.openInputStream(uri)?.use { fileStream ->
                            while (true) {
                                if (cancelRequested) throw IOException("Transfer cancelled")
                                val read = fileStream.read(buffer)
                                if (read == -1) break
                                output.write(buffer, 0, read)
                                transferred += read.toLong()

                                val nowNs = System.nanoTime()
                                if (nowNs - lastEmitNs >= 120_000_000L) {
                                    lastEmitNs = nowNs
                                    val elapsedSec = ((nowNs - startNs).coerceAtLeast(1_000_000L)) / 1e9
                                    val speedBps = (transferred / elapsedSec).toLong()
                                    emitProgress(
                                        direction = "upload",
                                        fileName = targetName,
                                        transferred = transferred,
                                        total = fileSize.coerceAtLeast(transferred),
                                        fileIndex = idx,
                                        fileCount = files.size,
                                        speedBps = speedBps
                                    )
                                }
                            }
                        } ?: throw IOException("Unable to read selected document")

                        output.flush()
                        if (fileSize < 0L) {
                            try { sock.shutdownOutput() } catch (_: Exception) {}
                        }

                        val ackLine = readLineStrict(input)
                        if (ackLine.isEmpty()) throw IOException("PC closed before saving file")
                        val ack = JSONObject(ackLine)
                        if (ack.optString("status") != "ok") {
                            throw IOException(ack.optString("error", "PC failed to save uploaded file"))
                        }
                        val finalName = ack.optString("name", targetName)
                        val finalSize = ack.optLong("size", transferred)
                        savedNames.add(finalName)

                        val totalNs = (System.nanoTime() - startNs).coerceAtLeast(1_000_000L)
                        val avgSpeed = (finalSize / (totalNs / 1e9)).toLong()
                        emitProgress(
                            direction = "upload",
                            fileName = finalName,
                            transferred = finalSize,
                            total = finalSize.coerceAtLeast(1L),
                            fileIndex = idx,
                            fileCount = files.size,
                            speedBps = avgSpeed
                        )
                    } finally {
                        try { sock?.close() } catch (_: Exception) {}
                        activeSocket = null
                    }
                }

                emitEvent(
                    mapOf(
                        "type" to "complete",
                        "direction" to "upload",
                        "fileCount" to savedNames.size,
                        "fileName" to (savedNames.lastOrNull() ?: ""),
                        "savedNames" to savedNames
                    )
                )
            } catch (e: Exception) {
                if (cancelRequested) {
                    emitEvent(mapOf("type" to "cancelled", "direction" to "upload"))
                } else {
                    emitEvent(
                        mapOf(
                            "type" to "error",
                            "direction" to "upload",
                            "message" to (e.message ?: "Upload failed")
                        )
                    )
                }
            } finally {
                activeSocket = null
                isBusy = false
            }
        }.apply {
            name = "KernalLinkUploadThread"
            isDaemon = true
            start()
        }
    }

    private fun startDownload(
        host: String,
        port: Int,
        fileName: String,
        expectedSize: Long,
        result: MethodChannel.Result
    ) {
        cancelRequested = false
        isBusy = true
        result.success(true)

        transferThread = Thread {
            var sock: Socket? = null
            var destHandle: DownloadTarget? = null
            var completed = false
            try {
                sock = connectSocketWithRetry(host, port)
                val input = sock.getInputStream()
                val output = sock.getOutputStream()

                val reqJson = JSONObject().apply {
                    put("op", "download")
                    put("name", fileName)
                    put("offset", 0L)
                }.toString() + "\n"
                output.write(reqJson.toByteArray(StandardCharsets.UTF_8))
                output.flush()

                val headerLine = readLineStrict(input)
                if (headerLine.isEmpty()) throw IOException("PC file server returned empty header")
                val header = JSONObject(headerLine)
                if (header.optString("status") != "ok") {
                    throw IOException(header.optString("error", "File unavailable on PC"))
                }

                val safeName = header.optString("name", fileName)
                val totalBytes = header.optLong("size", expectedSize).coerceAtLeast(0L)
                destHandle = createDownloadTarget(safeName)

                val buffer = ByteArray(CHUNK_SIZE)
                var transferred = 0L
                val startNs = System.nanoTime()
                var lastEmitNs = 0L

                emitProgress(
                    direction = "download",
                    fileName = safeName,
                    transferred = 0L,
                    total = totalBytes,
                    fileIndex = 0,
                    fileCount = 1,
                    speedBps = 0L
                )

                while (transferred < totalBytes) {
                    if (cancelRequested) throw IOException("Transfer cancelled")
                    val remaining = totalBytes - transferred
                    val maxRead = minOf(buffer.size.toLong(), remaining).toInt()
                    val n = input.read(buffer, 0, maxRead)
                    if (n == -1) throw IOException("Connection closed early at $transferred / $totalBytes bytes")
                    destHandle.output.write(buffer, 0, n)
                    transferred += n.toLong()

                    val nowNs = System.nanoTime()
                    if (nowNs - lastEmitNs >= 120_000_000L) {
                        lastEmitNs = nowNs
                        val elapsedSec = ((nowNs - startNs).coerceAtLeast(1_000_000L)) / 1e9
                        val speedBps = (transferred / elapsedSec).toLong()
                        emitProgress(
                            direction = "download",
                            fileName = safeName,
                            transferred = transferred,
                            total = totalBytes,
                            fileIndex = 0,
                            fileCount = 1,
                            speedBps = speedBps
                        )
                    }
                }

                destHandle.output.flush()
                destHandle.finish()
                completed = true

                val totalNs = (System.nanoTime() - startNs).coerceAtLeast(1_000_000L)
                val avgSpeed = (transferred / (totalNs / 1e9)).toLong()
                emitProgress(
                    direction = "download",
                    fileName = safeName,
                    transferred = transferred,
                    total = totalBytes.coerceAtLeast(1L),
                    fileIndex = 0,
                    fileCount = 1,
                    speedBps = avgSpeed
                )
                emitEvent(
                    mapOf(
                        "type" to "complete",
                        "direction" to "download",
                        "fileName" to safeName,
                        "savedPath" to destHandle.displayPath,
                        "bytes" to transferred
                    )
                )
            } catch (e: Exception) {
                if (!completed) {
                    destHandle?.abort()
                }
                if (cancelRequested) {
                    emitEvent(mapOf("type" to "cancelled", "direction" to "download"))
                } else {
                    emitEvent(
                        mapOf(
                            "type" to "error",
                            "direction" to "download",
                            "message" to (e.message ?: "Download failed")
                        )
                    )
                }
            } finally {
                try { destHandle?.closeQuietly() } catch (_: Exception) {}
                try { sock?.close() } catch (_: Exception) {}
                activeSocket = null
                isBusy = false
            }
        }.apply {
            name = "KernalLinkDownloadThread"
            isDaemon = true
            start()
        }
    }

    private fun emitProgress(
        direction: String,
        fileName: String,
        transferred: Long,
        total: Long,
        fileIndex: Int,
        fileCount: Int,
        speedBps: Long
    ) {
        val pct = if (total > 0L) ((transferred * 100L) / total).toInt().coerceIn(0, 100) else 0
        emitEvent(
            mapOf(
                "type" to "progress",
                "direction" to direction,
                "fileName" to fileName,
                "transferred" to transferred,
                "total" to total,
                "fileIndex" to fileIndex,
                "fileCount" to fileCount,
                "speedBps" to speedBps,
                "percent" to pct
            )
        )
    }

    private fun cancelTransfer() {
        cancelRequested = true
        try {
            activeSocket?.close()
        } catch (_: Exception) {}
        activeSocket = null
    }

    fun release() {
        cancelTransfer()
        try {
            transferThread?.interrupt()
        } catch (_: Exception) {}
        transferThread = null
    }

    private fun guessMimeType(name: String): String {
        val ext = name.substringAfterLast('.', "").lowercase()
        if (ext.isEmpty()) return "application/octet-stream"
        return MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext) ?: "application/octet-stream"
    }

    private interface DownloadTarget {
        val output: OutputStream
        val displayPath: String
        fun finish()
        fun abort()
        fun closeQuietly()
    }

    private fun createDownloadTarget(fileName: String): DownloadTarget {
        val safeBase = File(fileName).name.ifBlank { "kernallink_download_${System.currentTimeMillis()}" }
        val resolver = activity.contentResolver

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val values = ContentValues().apply {
                put(MediaStore.Downloads.DISPLAY_NAME, safeBase)
                put(MediaStore.Downloads.MIME_TYPE, guessMimeType(safeBase))
                put(MediaStore.Downloads.RELATIVE_PATH, "${Environment.DIRECTORY_DOWNLOADS}/KernalLink")
                put(MediaStore.Downloads.IS_PENDING, 1)
            }
            val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                ?: throw IOException("Unable to create file in Downloads/KernalLink")
            val out = resolver.openOutputStream(uri, "w") ?: run {
                try { resolver.delete(uri, null, null) } catch (_: Exception) {}
                throw IOException("Unable to open MediaStore output stream")
            }
            return object : DownloadTarget {
                override val output: OutputStream = out
                override val displayPath: String = "Downloads/KernalLink/$safeBase"

                override fun finish() {
                    out.close()
                    val doneValues = ContentValues().apply {
                        put(MediaStore.Downloads.IS_PENDING, 0)
                    }
                    resolver.update(uri, doneValues, null, null)
                }

                override fun abort() {
                    closeQuietly()
                    try { resolver.delete(uri, null, null) } catch (_: Exception) {}
                }

                override fun closeQuietly() {
                    try { out.close() } catch (_: Exception) {}
                }
            }
        }

        // Android 9 (API <= 28) fallback
        val canWritePublic = ContextCompat.checkSelfPermission(
            activity,
            Manifest.permission.WRITE_EXTERNAL_STORAGE
        ) == PackageManager.PERMISSION_GRANTED
        @Suppress("DEPRECATION")
        val parentDir = if (canWritePublic) {
            File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS), "KernalLink")
        } else {
            File(activity.getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS), "KernalLink")
        }
        parentDir.mkdirs()

        val finalFile = uniqueDestFile(parentDir, safeBase)
        val partFile = File(parentDir, ".${finalFile.name}.klpart")
        val out = FileOutputStream(partFile)
        val shownFolder = if (canWritePublic) "Downloads/KernalLink/${finalFile.name}" else finalFile.absolutePath

        return object : DownloadTarget {
            override val output: OutputStream = out
            override val displayPath: String = shownFolder

            override fun finish() {
                out.close()
                if (!partFile.renameTo(finalFile)) {
                    throw IOException("Unable to finalize downloaded file")
                }
            }

            override fun abort() {
                closeQuietly()
                try { partFile.delete() } catch (_: Exception) {}
            }

            override fun closeQuietly() {
                try { out.close() } catch (_: Exception) {}
            }
        }
    }

    private fun uniqueDestFile(dir: File, fileName: String): File {
        var candidate = File(dir, fileName)
        if (!candidate.exists()) return candidate
        val dot = fileName.lastIndexOf('.')
        val stem = if (dot > 0) fileName.substring(0, dot) else fileName
        val ext = if (dot > 0) fileName.substring(dot) else ""
        var counter = 1
        while (candidate.exists()) {
            candidate = File(dir, "$stem ($counter)$ext")
            counter++
        }
        return candidate
    }
}
