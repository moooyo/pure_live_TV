package com.mystyle.purelive.tv

import android.content.Intent
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Bridges Android `ACTION_VIEW` deep links into Flutter without letting Flutter's
 * default route dispatcher push raw web URLs into GoRouter.
 */
internal class DeepLinkChannel(binaryMessenger: BinaryMessenger) : MethodChannel.MethodCallHandler {
    companion object {
        private const val CHANNEL = "pure_live/deep_link"
    }

    private val channel = MethodChannel(binaryMessenger, CHANNEL)
    private val mainHandler = Handler(Looper.getMainLooper())
    private var pendingLink: String? = null
    private var dartReady: Boolean = false

    init {
        channel.setMethodCallHandler(this)
    }

    fun handleIntent(intent: Intent?) {
        if (intent?.action != Intent.ACTION_VIEW) return
        val link = intent.dataString?.trim()
        if (link.isNullOrEmpty()) return
        if (dartReady) {
            mainHandler.post {
                channel.invokeMethod("onLink", link)
            }
        } else {
            pendingLink = link
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getInitialLink" -> {
                dartReady = true
                val link = pendingLink
                pendingLink = null
                result.success(link)
            }
            else -> result.notImplemented()
        }
    }

    fun dispose() {
        dartReady = false
        channel.setMethodCallHandler(null)
    }
}
