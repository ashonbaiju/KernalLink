package com.touchcontroller.mobile_client

import android.app.Activity
import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.Context
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

/**
 * Native Android Clipboard Bridge for Two-Way Phone <-> PC Sync.
 * Listens via OnPrimaryClipChangedListener while active and checks clipboard
 * changes on window focus regain (required on Android 10+ when returning from other apps).
 */
class ClipboardBridge(private val activity: Activity) {

    companion object {
        const val METHOD_CHANNEL = "com.touchcontroller.mobile_client/clipboard"
        const val EVENT_CHANNEL = "com.touchcontroller.mobile_client/clipboard_events"
        const val MAX_CHARS = 512 * 1024
        const val ECHO_WINDOW_MS = 2500L
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private val clipboardManager: ClipboardManager? =
        activity.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager

    private var eventSink: EventChannel.EventSink? = null
    private var listenerRegistered = false
    private var syncEnabled = true

    @Volatile private var lastEmittedText: String = ""
    @Volatile private var lastRemoteText: String = ""
    @Volatile private var lastRemoteSetAt: Long = 0L
    @Volatile private var pendingRemoteWrite: String? = null

    private val clipListener = ClipboardManager.OnPrimaryClipChangedListener {
        if (!syncEnabled) return@OnPrimaryClipChangedListener
        checkAndEmitLocalChange()
    }

    fun register(messenger: BinaryMessenger) {
        MethodChannel(messenger, METHOD_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "getClipboardText" -> {
                    result.success(readClipboardText())
                }
                "setClipboardText" -> {
                    val text = call.argument<String>("text") ?: ""
                    result.success(writeClipboardText(text))
                }
                "setEnabled" -> {
                    syncEnabled = call.argument<Boolean>("enabled") ?: true
                    updateListenerRegistration()
                    result.success(true)
                }
                "checkNow" -> {
                    val changedText = checkAndEmitLocalChange()
                    result.success(changedText)
                }
                else -> result.notImplemented()
            }
        }

        EventChannel(messenger, EVENT_CHANNEL).setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                eventSink = events
                updateListenerRegistration()
            }

            override fun onCancel(arguments: Any?) {
                eventSink = null
                unregisterListener()
            }
        })
    }

    @Synchronized
    private fun updateListenerRegistration() {
        val mgr = clipboardManager ?: return
        if (syncEnabled && eventSink != null && !listenerRegistered) {
            try {
                mgr.addPrimaryClipChangedListener(clipListener)
                listenerRegistered = true
            } catch (_: Exception) {}
        } else if ((!syncEnabled || eventSink == null) && listenerRegistered) {
            unregisterListener()
        }
    }

    @Synchronized
    private fun unregisterListener() {
        if (!listenerRegistered) return
        try {
            clipboardManager?.removePrimaryClipChangedListener(clipListener)
        } catch (_: Exception) {}
        listenerRegistered = false
    }

    fun onWindowFocusChanged(hasFocus: Boolean) {
        if (!hasFocus || !syncEnabled) return
        mainHandler.post {
            val localText = readClipboardText()
            val pending = pendingRemoteWrite
            if (!localText.isNullOrEmpty() && localText != lastEmittedText && localText != lastRemoteText) {
                pendingRemoteWrite = null
                emitLocalChange(localText)
            } else if (!pending.isNullOrEmpty()) {
                pendingRemoteWrite = null
                writeClipboardText(pending)
            } else if (!localText.isNullOrEmpty()) {
                checkAndEmitLocalChange()
            }
        }
    }

    private fun readClipboardText(): String? {
        val mgr = clipboardManager ?: return null
        return try {
            if (!mgr.hasPrimaryClip()) return null
            val desc = mgr.primaryClipDescription
            if (desc != null &&
                !desc.hasMimeType(ClipDescription.MIMETYPE_TEXT_PLAIN) &&
                !desc.hasMimeType(ClipDescription.MIMETYPE_TEXT_HTML)
            ) {
                // Still coerce item text in case a provider omits standard text mime
                val fallback = mgr.primaryClip?.getItemAt(0)?.coerceToText(activity)?.toString()
                return fallback?.takeIf { it.isNotEmpty() }?.take(MAX_CHARS)
            }
            val clip = mgr.primaryClip ?: return null
            if (clip.itemCount <= 0) return null
            val text = clip.getItemAt(0)?.coerceToText(activity)?.toString()
            if (text.isNullOrEmpty()) null else if (text.length > MAX_CHARS) text.substring(0, MAX_CHARS) else text
        } catch (_: SecurityException) {
            null
        } catch (_: Exception) {
            null
        }
    }

    private fun writeClipboardText(rawText: String): Boolean {
        val mgr = clipboardManager ?: return false
        if (rawText.isEmpty()) return false
        val text = if (rawText.length > MAX_CHARS) rawText.substring(0, MAX_CHARS) else rawText
        lastRemoteText = text
        lastEmittedText = text
        lastRemoteSetAt = System.currentTimeMillis()
        return try {
            mgr.setPrimaryClip(ClipData.newPlainText("KernalLink", text))
            pendingRemoteWrite = null
            true
        } catch (_: SecurityException) {
            pendingRemoteWrite = text
            false
        } catch (_: Exception) {
            pendingRemoteWrite = text
            false
        }
    }

    private fun checkAndEmitLocalChange(): String? {
        if (!syncEnabled) return null
        val text = readClipboardText() ?: return null
        val now = System.currentTimeMillis()
        if (text == lastRemoteText && (now - lastRemoteSetAt) < ECHO_WINDOW_MS) {
            return null
        }
        if (text == lastEmittedText) {
            return null
        }
        emitLocalChange(text)
        return text
    }

    private fun emitLocalChange(text: String) {
        lastEmittedText = text
        mainHandler.post {
            try {
                eventSink?.success(
                    mapOf(
                        "type" to "clipboard_changed",
                        "text" to text
                    )
                )
            } catch (_: Exception) {}
        }
    }

    fun release() {
        unregisterListener()
        eventSink = null
    }
}
