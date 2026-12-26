package com.mystyle.purelive.tv

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.media.MediaMetadata
import android.media.session.MediaSession
import android.media.session.PlaybackState
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.Executors
import kotlin.math.max

/**
 * Publishes an Android framework [MediaSession] for PureLive TV live rooms so
 * external controllers (OrchardRemote / TX5 companion / iPhone Dynamic Island,
 * AVRCP, HDMI-CEC) receive room title, streamer name, cover artwork Bitmap,
 * live playback state, and can dispatch play/pause/channel-switch commands.
 */
class MediaSessionChannel(
    private val appContext: Context,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler {

    private val channel = MethodChannel(messenger, CHANNEL_NAME)
    private val mainHandler = Handler(Looper.getMainLooper())
    private val artworkExecutor = Executors.newSingleThreadExecutor { runnable ->
        Thread(runnable, "PureLiveMediaArtwork").apply { isDaemon = true }
    }

    private var mediaSession: MediaSession? = null
    private var disposed = false

    private var lastTitle: String = ""
    private var lastSubtitle: String = ""
    private var lastArtworkUrl: String = ""
    private var lastFallbackArtworkUrl: String = ""
    private var lastPlaybackState: Int = PlaybackState.STATE_NONE
    private var lastActions: Long = -1L

    private var cachedArtworkUrl: String? = null
    private var cachedArtworkBitmap: Bitmap? = null
    private var artworkGeneration: Long = 0L
    private var artworkInFlight: Boolean = false

    init {
        channel.setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (disposed) {
            result.success(null)
            return
        }
        when (call.method) {
            "updateMetadata" -> {
                val title = call.argument<String>("title")?.trim().orEmpty()
                val subtitle = call.argument<String>("subtitle")?.trim().orEmpty()
                val artworkUrl = call.argument<String>("artworkUrl")?.trim().orEmpty()
                val fallbackArtworkUrl = call.argument<String>("fallbackArtworkUrl")?.trim().orEmpty()
                val rawHeaders = call.argument<Map<*, *>>("headers")
                val headers = buildMap<String, String> {
                    rawHeaders?.forEach { (k, v) ->
                        val key = k?.toString()?.trim().orEmpty()
                        val value = v?.toString()?.trim().orEmpty()
                        if (key.isNotEmpty() && value.isNotEmpty()) {
                            put(key, value)
                        }
                    }
                }
                handleUpdateMetadata(title, subtitle, artworkUrl, fallbackArtworkUrl, headers)
                result.success(null)
            }
            "updatePlaybackState" -> {
                val stateName = call.argument<String>("state")?.trim().orEmpty()
                val canSkipNext = call.argument<Boolean>("canSkipNext") ?: false
                val canSkipPrevious = call.argument<Boolean>("canSkipPrevious") ?: false
                handleUpdatePlaybackState(stateName, canSkipNext, canSkipPrevious)
                result.success(null)
            }
            "clear" -> {
                handleClear()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun ensureSession(): MediaSession {
        mediaSession?.let { return it }
        return MediaSession(appContext, SESSION_TAG).apply {
            setCallback(object : MediaSession.Callback() {
                override fun onPlay() {
                    dispatchTransportAction("play")
                }

                override fun onPause() {
                    dispatchTransportAction("pause")
                }

                override fun onStop() {
                    dispatchTransportAction("stop")
                }

                override fun onSkipToNext() {
                    dispatchTransportAction("next")
                }

                override fun onSkipToPrevious() {
                    dispatchTransportAction("previous")
                }
            }, mainHandler)
            isActive = true
            mediaSession = this
        }
    }

    private fun dispatchTransportAction(action: String) {
        if (disposed) return
        mainHandler.post {
            if (!disposed) {
                runCatching {
                    channel.invokeMethod("onTransportAction", action)
                }
            }
        }
    }

    private fun handleUpdateMetadata(
        title: String,
        subtitle: String,
        artworkUrl: String,
        fallbackArtworkUrl: String,
        headers: Map<String, String>,
    ) {
        val session = ensureSession()
        val candidateUrls = listOf(artworkUrl, fallbackArtworkUrl).filter { it.isNotEmpty() }.distinct()
        val reusableBitmap = cachedArtworkBitmap?.takeIf {
            !it.isRecycled && cachedArtworkUrl != null && cachedArtworkUrl in candidateUrls
        }

        val sameText = title == lastTitle && subtitle == lastSubtitle
        val sameArtworkSpec = artworkUrl == lastArtworkUrl && fallbackArtworkUrl == lastFallbackArtworkUrl
        val shouldRetryWithHeaders = reusableBitmap == null && !artworkInFlight && headers.isNotEmpty() && candidateUrls.isNotEmpty()
        if (sameText && sameArtworkSpec && !shouldRetryWithHeaders) {
            return
        }

        lastTitle = title
        lastSubtitle = subtitle
        lastArtworkUrl = artworkUrl
        lastFallbackArtworkUrl = fallbackArtworkUrl

        applyMetadata(session, title, subtitle, candidateUrls.firstOrNull().orEmpty(), reusableBitmap)

        if (reusableBitmap != null || candidateUrls.isEmpty()) {
            return
        }

        val gen = ++artworkGeneration
        artworkInFlight = true
        artworkExecutor.execute {
            val loaded = fetchFirstArtwork(candidateUrls, headers)
            mainHandler.post {
                if (gen == artworkGeneration) {
                    artworkInFlight = false
                }
                if (disposed || gen != artworkGeneration) {
                    loaded?.second?.recycle()
                    return@post
                }
                val activeSession = mediaSession
                if (activeSession == null) {
                    loaded?.second?.recycle()
                    return@post
                }
                if (loaded != null) {
                    val (resolvedUrl, bitmap) = loaded
                    val oldBitmap = cachedArtworkBitmap
                    cachedArtworkUrl = resolvedUrl
                    cachedArtworkBitmap = bitmap
                    if (oldBitmap != null && oldBitmap !== bitmap && !oldBitmap.isRecycled) {
                        oldBitmap.recycle()
                    }
                    applyMetadata(activeSession, lastTitle, lastSubtitle, resolvedUrl, bitmap)
                }
            }
        }
    }

    private fun applyMetadata(
        session: MediaSession,
        title: String,
        subtitle: String,
        artworkUri: String,
        artworkBitmap: Bitmap?,
    ) {
        val builder = MediaMetadata.Builder()
            .putString(MediaMetadata.METADATA_KEY_TITLE, title)
            .putString(MediaMetadata.METADATA_KEY_DISPLAY_TITLE, title)
            .putLong(MediaMetadata.METADATA_KEY_DURATION, 0L)

        if (subtitle.isNotEmpty()) {
            builder
                .putString(MediaMetadata.METADATA_KEY_ARTIST, subtitle)
                .putString(MediaMetadata.METADATA_KEY_DISPLAY_SUBTITLE, subtitle)
        }
        if (artworkUri.isNotEmpty()) {
            builder
                .putString(MediaMetadata.METADATA_KEY_ALBUM_ART_URI, artworkUri)
                .putString(MediaMetadata.METADATA_KEY_ART_URI, artworkUri)
        }
        if (artworkBitmap != null && !artworkBitmap.isRecycled) {
            builder
                .putBitmap(MediaMetadata.METADATA_KEY_ALBUM_ART, artworkBitmap)
                .putBitmap(MediaMetadata.METADATA_KEY_ART, artworkBitmap)
        }
        session.setMetadata(builder.build())
    }

    private fun handleUpdatePlaybackState(
        stateName: String,
        canSkipNext: Boolean,
        canSkipPrevious: Boolean,
    ) {
        val stateCode = when (stateName) {
            "playing" -> PlaybackState.STATE_PLAYING
            "buffering" -> PlaybackState.STATE_BUFFERING
            "paused" -> PlaybackState.STATE_PAUSED
            "stopped" -> PlaybackState.STATE_STOPPED
            else -> return
        }

        if (stateCode == PlaybackState.STATE_STOPPED && mediaSession == null) {
            return
        }

        val session = ensureSession()
        var actions = PlaybackState.ACTION_PLAY or
            PlaybackState.ACTION_PAUSE or
            PlaybackState.ACTION_PLAY_PAUSE or
            PlaybackState.ACTION_STOP
        if (canSkipNext) actions = actions or PlaybackState.ACTION_SKIP_TO_NEXT
        if (canSkipPrevious) actions = actions or PlaybackState.ACTION_SKIP_TO_PREVIOUS

        if (stateCode == lastPlaybackState && actions == lastActions) {
            return
        }
        lastPlaybackState = stateCode
        lastActions = actions

        val speed = if (stateCode == PlaybackState.STATE_PLAYING) 1.0f else 0.0f
        val playbackState = PlaybackState.Builder()
            .setActions(actions)
            .setState(stateCode, 0L, speed, SystemClock.elapsedRealtime())
            .build()
        session.setPlaybackState(playbackState)
    }

    private fun handleClear() {
        artworkGeneration++
        artworkInFlight = false
        lastTitle = ""
        lastSubtitle = ""
        lastArtworkUrl = ""
        lastFallbackArtworkUrl = ""
        lastPlaybackState = PlaybackState.STATE_NONE
        lastActions = -1L

        val session = mediaSession
        mediaSession = null
        if (session != null) {
            runCatching {
                session.setPlaybackState(
                    PlaybackState.Builder()
                        .setActions(0L)
                        .setState(PlaybackState.STATE_STOPPED, 0L, 0f, SystemClock.elapsedRealtime())
                        .build()
                )
                session.setMetadata(null)
                session.isActive = false
                session.release()
            }
        }
    }

    private fun fetchFirstArtwork(
        urls: List<String>,
        headers: Map<String, String>,
    ): Pair<String, Bitmap>? {
        for (url in urls) {
            val bitmap = downloadAndDecodeBitmap(url, headers)
            if (bitmap != null) {
                return url to bitmap
            }
        }
        return null
    }

    private fun downloadAndDecodeBitmap(
        rawUrl: String,
        headers: Map<String, String>,
    ): Bitmap? {
        return runCatching {
            val bytes = downloadBytesWithRedirects(rawUrl, headers) ?: return null
            if (bytes.isEmpty()) return null

            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
            val srcW = bounds.outWidth
            val srcH = bounds.outHeight
            if (srcW <= 0 || srcH <= 0) return null

            var sampleSize = 1
            while (max(srcW / sampleSize, srcH / sampleSize) > MAX_ARTWORK_DIM_PX * 2) {
                sampleSize *= 2
            }

            val decodeOpts = BitmapFactory.Options().apply {
                inSampleSize = sampleSize
                inPreferredConfig = Bitmap.Config.ARGB_8888
            }
            val decoded = BitmapFactory.decodeByteArray(bytes, 0, bytes.size, decodeOpts) ?: return null
            val maxEdge = max(decoded.width, decoded.height)
            if (maxEdge <= MAX_ARTWORK_DIM_PX) {
                return decoded
            }
            val scale = MAX_ARTWORK_DIM_PX.toFloat() / maxEdge.toFloat()
            val targetW = (decoded.width * scale).toInt().coerceAtLeast(1)
            val targetH = (decoded.height * scale).toInt().coerceAtLeast(1)
            val scaled = Bitmap.createScaledBitmap(decoded, targetW, targetH, true)
            if (scaled !== decoded) {
                decoded.recycle()
            }
            scaled
        }.onFailure {
            Log.d(TAG, "Artwork fetch failed for $rawUrl: ${it.message}")
        }.getOrNull()
    }

    private fun downloadBytesWithRedirects(
        startUrl: String,
        headers: Map<String, String>,
    ): ByteArray? {
        var currentUrl = startUrl
        repeat(MAX_REDIRECTS + 1) {
            val conn = (URL(currentUrl).openConnection() as? HttpURLConnection) ?: return null
            try {
                conn.connectTimeout = CONNECT_TIMEOUT_MS
                conn.readTimeout = READ_TIMEOUT_MS
                conn.instanceFollowRedirects = false
                conn.requestMethod = "GET"
                val ua = headers.entries.firstOrNull { it.key.equals("User-Agent", ignoreCase = true) }?.value
                    ?: DEFAULT_USER_AGENT
                conn.setRequestProperty("User-Agent", ua)
                headers.entries.firstOrNull { it.key.equals("Referer", ignoreCase = true) }?.value?.let { ref ->
                    conn.setRequestProperty("Referer", ref)
                }

                val code = conn.responseCode
                if (code in 300..399) {
                    val location = conn.getHeaderField("Location")?.trim().orEmpty()
                    if (location.isEmpty()) return null
                    currentUrl = URL(URL(currentUrl), location).toString()
                    return@repeat
                }
                if (code !in 200..299) return null

                conn.inputStream.use { input ->
                    val buffer = ByteArrayOutputStream()
                    val chunk = ByteArray(8192)
                    var total = 0
                    while (true) {
                        val read = input.read(chunk)
                        if (read <= 0) break
                        total += read
                        if (total > MAX_ARTWORK_BYTES) return null
                        buffer.write(chunk, 0, read)
                    }
                    return buffer.toByteArray()
                }
            } finally {
                conn.disconnect()
            }
        }
        return null
    }

    fun dispose() {
        disposed = true
        channel.setMethodCallHandler(null)
        handleClear()
        cachedArtworkBitmap?.takeIf { !it.isRecycled }?.recycle()
        cachedArtworkBitmap = null
        cachedArtworkUrl = null
        artworkExecutor.shutdownNow()
    }

    companion object {
        private const val TAG = "PureLiveMediaSession"
        private const val CHANNEL_NAME = "com.mystyle.purelive.tv/media_session"
        private const val SESSION_TAG = "PureLivePlayer"
        private const val MAX_ARTWORK_DIM_PX = 512
        private const val MAX_ARTWORK_BYTES = 5 * 1024 * 1024
        private const val MAX_REDIRECTS = 3
        private const val CONNECT_TIMEOUT_MS = 4_000
        private const val READ_TIMEOUT_MS = 5_000
        private const val DEFAULT_USER_AGENT =
            "Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36"
    }
}
