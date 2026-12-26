package com.mystyle.purelive.tv

import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private var nativeHttpChannel: NativeHttpChannel? = null
    private var deepLinkChannel: DeepLinkChannel? = null
    private var videoFrameProbeChannel: VideoFrameProbeChannel? = null
    private var mediaSessionChannel: MediaSessionChannel? = null

    // Handle ACTION_VIEW links explicitly through DeepLinkChannel so GoRouter
    // never receives raw web URLs as unknown Flutter route names.
    override fun shouldHandleDeeplinking(): Boolean = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        if (nativeHttpChannel == null) {
            nativeHttpChannel = NativeHttpChannel(messenger)
        }
        if (deepLinkChannel == null) {
            deepLinkChannel = DeepLinkChannel(messenger).also {
                it.handleIntent(intent)
            }
        }
        if (videoFrameProbeChannel == null) {
            videoFrameProbeChannel = VideoFrameProbeChannel(flutterEngine)
        }
        if (mediaSessionChannel == null) {
            mediaSessionChannel = MediaSessionChannel(applicationContext, messenger)
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        deepLinkChannel?.handleIntent(intent)
    }

    override fun onDestroy() {
        nativeHttpChannel?.dispose()
        nativeHttpChannel = null
        deepLinkChannel?.dispose()
        deepLinkChannel = null
        videoFrameProbeChannel?.dispose()
        videoFrameProbeChannel = null
        mediaSessionChannel?.dispose()
        mediaSessionChannel = null
        super.onDestroy()
    }
}
