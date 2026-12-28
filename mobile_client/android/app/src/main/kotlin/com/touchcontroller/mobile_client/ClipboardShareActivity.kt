package com.touchcontroller.mobile_client

import android.app.Activity
import android.content.Intent
import android.os.Bundle
import android.widget.Toast

/**
 * Transparent quick-action activity handling Android "Copy to PC" text selection
 * (ACTION_PROCESS_TEXT) and Share Sheet text (ACTION_SEND) without interrupting the user's app.
 */
class ClipboardShareActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        val sharedText = when (intent?.action) {
            Intent.ACTION_PROCESS_TEXT -> intent?.getCharSequenceExtra(Intent.EXTRA_PROCESS_TEXT)?.toString()
            Intent.ACTION_SEND -> intent?.getStringExtra(Intent.EXTRA_TEXT)
                ?: intent?.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString()
            else -> null
        }?.trim()

        if (!sharedText.isNullOrEmpty()) {
            val deliveredNow = ClipboardBridge.deliverExternalText(this, sharedText)
            if (!deliveredNow) {
                // App engine wasn't running yet; bring MainActivity up briefly to flush queued text
                val launch = Intent(this, MainActivity::class.java).apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
                }
                startActivity(launch)
            }
            Toast.makeText(this, "Sent to PC clipboard", Toast.LENGTH_SHORT).show()
        }

        finish()
        @Suppress("DEPRECATION")
        overridePendingTransition(0, 0)
    }
}
