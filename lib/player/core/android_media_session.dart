import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:pure_live/core/models/live_room/live_room.dart';

/// Formatted metadata payload sent to Android's native [MediaSessionChannel].
@immutable
class LiveMediaSessionMetadata {
  const LiveMediaSessionMetadata({
    required this.title,
    required this.subtitle,
    required this.artworkUrl,
    required this.fallbackArtworkUrl,
  });

  final String title;
  final String subtitle;
  final String artworkUrl;
  final String fallbackArtworkUrl;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LiveMediaSessionMetadata &&
          title == other.title &&
          subtitle == other.subtitle &&
          artworkUrl == other.artworkUrl &&
          fallbackArtworkUrl == other.fallbackArtworkUrl;

  @override
  int get hashCode => Object.hash(title, subtitle, artworkUrl, fallbackArtworkUrl);
}

/// Bridges Dart live playback state & room metadata to Android's native
/// `MediaSession` via [MethodChannel].
final class AndroidMediaSession {
  const AndroidMediaSession._();

  static const MethodChannel _channel = MethodChannel('com.mystyle.purelive.tv/media_session');

  static bool _handlerRegistered = false;
  static Future<void> Function()? _onPlay;
  static Future<void> Function()? _onPause;
  static Future<void> Function()? _onStop;
  static void Function()? _onSkipNext;
  static void Function()? _onSkipPrevious;

  static const Map<String, String> _platformLabels = <String, String>{
    'bilibili': '哔哩哔哩',
    'huya': '虎牙',
    'douyu': '斗鱼',
    'douyin': '抖音',
    'kuaishou': '快手',
    'cc': '网易CC',
    'twitch': 'Twitch',
    'youtube': 'YouTube',
    'yy': 'YY',
    'acfun': 'AcFun',
    'weibo': '微博',
    'tiktok': 'TikTok',
    'kick': 'Kick',
    'soop': 'SOOP',
    'chzzk': 'CHZZK',
    'iptv': 'IPTV',
  };

  static void bindPlaybackCallbacks({
    Future<void> Function()? onPlay,
    Future<void> Function()? onPause,
    Future<void> Function()? onStop,
  }) {
    _onPlay = onPlay;
    _onPause = onPause;
    _onStop = onStop;
    _ensureChannelHandler();
  }

  static void bindChannelSkipCallbacks({
    void Function()? onSkipNext,
    void Function()? onSkipPrevious,
  }) {
    _onSkipNext = onSkipNext;
    _onSkipPrevious = onSkipPrevious;
    _ensureChannelHandler();
  }

  static bool get canSkipChannels => _onSkipNext != null || _onSkipPrevious != null;

  static void _ensureChannelHandler() {
    if (_handlerRegistered || !Platform.isAndroid) return;
    _handlerRegistered = true;
    _channel.setMethodCallHandler((MethodCall call) async {
      if (call.method != 'onTransportAction') return;
      final action = call.arguments as String?;
      switch (action) {
        case 'play':
          await _onPlay?.call();
        case 'pause':
          await _onPause?.call();
        case 'stop':
          await _onStop?.call();
        case 'next':
          _onSkipNext?.call();
        case 'previous':
          _onSkipPrevious?.call();
      }
    });
  }

  /// Normalizes a raw image URL from a live platform (`//host/...` -> `https://host/...`).
  static String normalizeImageUrl(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    if (trimmed.startsWith('//')) return 'https:$trimmed';
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) return trimmed;
    return '';
  }

  /// Builds title, subtitle, and cover/avatar artwork URLs for [room].
  static LiveMediaSessionMetadata formatMetadata(LiveRoom room) {
    final rawTitle = room.title.trim();
    final rawNick = room.nick.trim();
    final platformKey = room.platform.trim().toLowerCase();
    final platformLabel = _platformLabels[platformKey] ??
        (platformKey.isNotEmpty && platformKey != 'unknown' ? room.platform.trim() : '');

    final title = rawTitle.isNotEmpty
        ? rawTitle
        : (rawNick.isNotEmpty ? rawNick : (room.roomId.trim().isNotEmpty ? '直播间 ${room.roomId.trim()}' : '纯粹直播'));

    final subtitleParts = <String>[
      if (rawNick.isNotEmpty && rawNick != title) rawNick,
      if (platformLabel.isNotEmpty) platformLabel,
    ];
    final subtitle = subtitleParts.join(' · ');

    final cover = normalizeImageUrl(room.cover);
    final avatar = normalizeImageUrl(room.avatar);

    return LiveMediaSessionMetadata(
      title: title,
      subtitle: subtitle,
      artworkUrl: cover.isNotEmpty ? cover : avatar,
      fallbackArtworkUrl: cover.isNotEmpty && avatar.isNotEmpty && avatar != cover ? avatar : '',
    );
  }

  static Future<void> updateRoomMetadata(
    LiveRoom room, {
    Map<String, String> headers = const <String, String>{},
  }) async {
    if (!Platform.isAndroid) return;
    _ensureChannelHandler();
    final meta = formatMetadata(room);
    try {
      await _channel.invokeMethod<void>('updateMetadata', <String, Object>{
        'title': meta.title,
        'subtitle': meta.subtitle,
        'artworkUrl': meta.artworkUrl,
        'fallbackArtworkUrl': meta.fallbackArtworkUrl,
        if (headers.isNotEmpty) 'headers': headers,
      });
    } on MissingPluginException {
      // Non-Android / unit test host without registered plugin.
    } on PlatformException {
      // Ignore transient platform errors; playback must never fail on metadata sync.
    }
  }

  static Future<void> updatePlaybackState({
    required String state,
    bool? canSkipNext,
    bool? canSkipPrevious,
  }) async {
    if (!Platform.isAndroid) return;
    _ensureChannelHandler();
    try {
      await _channel.invokeMethod<void>('updatePlaybackState', <String, Object>{
        'state': state,
        'canSkipNext': canSkipNext ?? (_onSkipNext != null),
        'canSkipPrevious': canSkipPrevious ?? (_onSkipPrevious != null),
      });
    } on MissingPluginException {
      // Non-Android / unit test host.
    } on PlatformException {
      // Ignore transient platform errors.
    }
  }

  static Future<void> clear() async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<void>('clear');
    } on MissingPluginException {
      // Non-Android / unit test host.
    } on PlatformException {
      // Ignore transient platform errors.
    }
  }
}
