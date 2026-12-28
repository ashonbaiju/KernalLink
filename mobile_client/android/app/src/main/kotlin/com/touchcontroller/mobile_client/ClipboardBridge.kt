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
import java.lang.ref.WeakReference

/**
 * Native Android Clipboard Bridge for Two-Way Phone <-> PC Sync.
 * - Listens via OnPrimaryClipChangedListener while app is active.
 * - Retries staggered reads on focus/resume (0ms, 180ms, 450ms, 900ms) so Android 10-15
 *   focus transitions (e.g. Samsung OneUI) never miss newly copied clipboard text.
 * - Polls every 1.2s ONLY while the Activity window has focus for keyboard/split-screen copies.
 * - Accepts direct text deliveries from ClipboardShareActivity (ACTION_PROCESS_TEXT / ACTION_SEND).
 */
class ClipboardBridge(private val activity: Activity) {

    companion object {
        const val METHOD_CHANNEL = "com.touchcontroller.mobile_client/clipboard"
        const val EVENT_CHANNEL = "com.touchcontroller.mobile_client/clipboard_events"
        const val MAX_CHARS = 512 * 1024
        const val ECHO_WINDOW_MS = 2500L
        private val FOCUS_RETRY_DELAYS_MS = longArrayOf(0L, 180L, 450L, 900L)
        private const val FOCUS_POLL_MS = 1200L

        @Volatile private var activeInstance: WeakReference<ClipboardBridge>? = null
        private val pendingExternalQueue = ArrayDeque<String>()

        fun hasLiveSink(): Boolean {
            val inst = activeInstance?.get() ?: return false
            return inst.eventSink != null
        }

        fun deliverExternalText(context: Context, rawText: String): Boolean {
            val text = if (rawText.length > MAX_CHARS) rawText.substring(0, MAX_CHARS) else rawText
            if (text.isEmpty()) return false

            // Also copy into local Android clipboard while this translucent activity has focus
            try {
                val mgr = context.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
                mgr?.setPrimaryClip(ClipData.newPlainText("KernalLink", text))
            } catch (_: Exception) {}

            val inst = activeInstance?.get()
            if (inst != null && inst.eventSink != null) {
                inst.emitExternalForce(text)
                return true
            }
            synchronized(pendingExternalQueue) {
                pendingExternalQueue.addLast(text)
                if (pendingExternalQueue.size > 10) pendingExternalQueue.removeFirst()
            }
            return false
        }
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private val clipboardManager: ClipboardManager? =
        activity.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager

    @Volatile private var eventSink: EventChannel.EventSink? = null
    private var listenerRegistered = false
    private var syncEnabled = true
    @Volatile private var hasWindowFocusNow = false

    @Volatile private var lastEmittedText: String = ""
    @Volatile private var lastRemoteText: String = ""
    @Volatile private var lastRemoteSetAt: Long = 0L
    @Volatile private var pendingRemoteWrite: String? = null

    private val focusPollRunnable = object : Runnable {
        override fun run() {
            if (hasWindowFocusNow && syncEnabled && eventSink != null) {
                checkAndEmitLocalChange(force = false)
                mainHandler.postDelayed(this, FOCUS_POLL_MS)
            }
        }
    }

    private val retryRunnables = ArrayList<Runnable>()

    private val clipListener = ClipboardManager.OnPrimaryClipChangedListener {
        if (!syncEnabled) return@OnPrimaryClipChangedListener
        checkAndEmitLocalChange(force = false)
    }

    fun register(messenger: BinaryMessenger) {
        activeInstance = WeakReference(this)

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
                    updateFocusPolling()
                    result.success(true)
                }
                "checkNow" -> {
                    val force = call.argument<Boolean>("force") ?: false
                    val changedText = checkAndEmitLocalChange(force = force)
                    result.success(changedText)
                }
                else -> result.notImplemented()
            }
        }

        EventChannel(messenger, EVENT_CHANNEL).setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                eventSink = events
                updateListenerRegistration()
                updateFocusPolling()
                flushPendingExternal()
            }

            override fun onCancel(arguments: Any?) {
                eventSink = null
                unregisterListener()
                stopFocusPolling()
            }
        })
    }

    private fun flushPendingExternal() {
        val queued = ArrayList<String>()
        synchronized(pendingExternalQueue) {
            while (pendingExternalQueue.isNotEmpty()) {
                queued.add(pendingExternalQueue.removeFirst())
            }
        }
        for (txt in queued) {
            emitExternalForce(txt)
        }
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

    private fun cancelScheduledRetries() {
        for (r in retryRunnables) {
            mainHandler.removeCallbacks(r)
        }
        retryRunnables.clear()
    }

    private fun updateFocusPolling() {
        stopFocusPolling()
        if (hasWindowFocusNow && syncEnabled && eventSink != null) {
            mainHandler.postDelayed(focusPollRunnable, FOCUS_POLL_MS)
        }
    }

    private fun stopFocusPolling() {
        mainHandler.removeCallbacks(focusPollRunnable)
    }

    fun onActivityResumed() {
        if (!syncEnabled) return
        scheduleFocusSyncPass()
        flushPendingExternal()
    }

    fun onWindowFocusChanged(hasFocus: Boolean) {
        hasWindowFocusNow = hasFocus
        if (!hasFocus) {
            stopFocusPolling()
            cancelScheduledRetries()
            return
        }
        if (!syncEnabled) return
        scheduleFocusSyncPass()
        updateFocusPolling()
        flushPendingExternal()
    }

    private fun scheduleFocusSyncPass() {
        cancelScheduledRetries()
        for (delayMs in FOCUS_RETRY_DELAYS_MS) {
            val task = Runnable {
                if (!syncEnabled) return@Runnable
                val localText = readClipboardText()
                val pending = pendingRemoteWrite
                if (!localText.isNullOrEmpty() && localText != lastEmittedText && localText != lastRemoteText) {
                    pendingRemoteWrite = null
                    emitLocalChange(localText, force = false)
                    cancelScheduledRetries()
                } else if (!pending.isNullOrEmpty()) {
                    pendingRemoteWrite = null
                    writeClipboardText(pending)
                } else if (!localText.isNullOrEmpty()) {
                    val emitted = checkAndEmitLocalChange(force = false)
                    if (emitted != null) {
                        cancelScheduledRetries()
                    }
                }
            }
            retryRunnables.add(task)
            if (delayMs == 0L) {
                mainHandler.post(task)
            } else {
                mainHandler.postDelayed(task, delayMs)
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

    private fun checkAndEmitLocalChange(force: Boolean): String? {
        if (!syncEnabled) return null
        val text = readClipboardText() ?: return null
        val now = System.currentTimeMillis()
        if (!force && text == lastRemoteText && (now - lastRemoteSetAt) < ECHO_WINDOW_MS) {
            return null
        }
        if (!force && text == lastEmittedText) {
            return null
        }
        emitLocalChange(text, force = force)
        return text
    }

    private fun emitExternalForce(text: String) {
        emitLocalChange(text, force = true)
    }

    private fun emitLocalChange(text: String, force: Boolean) {
        lastEmittedText = text
        mainHandler.post {
            try {
                eventSink?.success(
                    mapOf(
                        "type" to "clipboard_changed",
                        "text" to text,
                        "force" to force
                    )
                )
            } catch (_: Exception) {}
        }
    }

    fun release() {
        stopFocusPolling()
        cancelScheduledRetries()
        unregisterListener()
        eventSink = null
        if (activeInstance?.get() === this) {
            activeInstance = null
        }
    }
}
