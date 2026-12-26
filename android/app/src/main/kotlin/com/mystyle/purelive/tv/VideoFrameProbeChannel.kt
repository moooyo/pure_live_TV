package com.mystyle.purelive.tv

import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.TextureRegistry
import java.lang.reflect.Field

/**
 * Exposes the latest rendered frame timestamp from FVP's Android SurfaceTexture
 * so the Dart FVP adapter can feed media_core's videoFrameStallTimeout watchdog.
 *
 * On Amlogic TV boxes, the hardware H.264 MediaCodec can deadlock mid-stream
 * (0 output frames) while the audio track keeps advancing. SurfaceTexture's
 * timestamp stops moving immediately when rendering stalls, letting the live
 * watchdog trigger automatic engine recovery.
 */
class VideoFrameProbeChannel(
    private val flutterEngine: FlutterEngine,
) : MethodChannel.MethodCallHandler {

    private val channel = MethodChannel(
        flutterEngine.dartExecutor.binaryMessenger,
        CHANNEL_NAME,
    )

    private var fvpPluginClass: Class<out FlutterPlugin>? = null
    private var texturesField: Field? = null
    private var reflectionResolved = false

    init {
        channel.setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method != "getTextureTimestamp") {
            result.notImplemented()
            return
        }

        val textureId = (call.argument<Number>("textureId"))?.toLong()
        if (textureId == null || textureId < 0L) {
            result.success(-1L)
            return
        }

        result.success(readTextureTimestamp(textureId))
    }

    private fun ensureReflection(): Boolean {
        if (reflectionResolved) {
            return fvpPluginClass != null && texturesField != null
        }
        reflectionResolved = true
        runCatching {
            val clazz = Class.forName(FVP_PLUGIN_CLASS).asSubclass(FlutterPlugin::class.java)
            val field = clazz.getDeclaredField("textures").apply { isAccessible = true }
            fvpPluginClass = clazz
            texturesField = field
        }
        return fvpPluginClass != null && texturesField != null
    }

    /**
     * Returns:
     * - `> 0L`: latest rendered SurfaceTexture frame timestamp in nanoseconds
     * - `0L`: SurfaceTexture exists but has not rendered a frame yet
     * - `-1L`: textureId is not currently registered (transient or released)
     * - `null`: probe unsupported on this renderer (e.g. Impeller SurfaceProducer)
     */
    private fun readTextureTimestamp(textureId: Long): Long? {
        if (!ensureReflection()) return null
        val pluginClass = fvpPluginClass ?: return null
        val field = texturesField ?: return null
        val plugin = flutterEngine.plugins.get(pluginClass) ?: return null

        val textures = runCatching { field.get(plugin) as? Map<*, *> }.getOrNull() ?: return null
        val entry = textures[textureId] ?: return -1L

        return when (entry) {
            is TextureRegistry.SurfaceTextureEntry -> {
                runCatching { entry.surfaceTexture().timestamp }.getOrDefault(-1L)
            }
            else -> null
        }
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
    }

    companion object {
        private const val CHANNEL_NAME = "com.mystyle.purelive.tv/video_frame_probe"
        private const val FVP_PLUGIN_CLASS = "com.mediadevkit.fvp.FvpPlugin"
    }
}
