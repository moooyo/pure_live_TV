import 'dart:io';

import 'package:flutter/services.dart';

/// Queries Android's FvpPlugin SurfaceTexture frame timestamp via MethodChannel.
///
/// Return values:
/// - `> 0`: monotonic nanosecond timestamp of the latest rendered video frame
/// - `0`: SurfaceTexture attached, no video frame rendered yet
/// - `-1`: textureId not currently registered (transient or released)
/// - `null`: probe unsupported on this platform/renderer (e.g. Impeller)
final class AndroidFvpFrameProbe {
  const AndroidFvpFrameProbe._();

  static const MethodChannel _channel = MethodChannel('com.mystyle.purelive.tv/video_frame_probe');

  static Future<int?> getTextureTimestamp(int textureId) async {
    if (!Platform.isAndroid || textureId < 0) return null;
    try {
      return await _channel.invokeMethod<int>(
        'getTextureTimestamp',
        <String, Object>{'textureId': textureId},
      );
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }
}
