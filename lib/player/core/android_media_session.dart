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

/// Formatted queue entry published to Android's native `MediaSession.setQueue`.
@immutable
class LiveMediaQueueItem {
  const LiveMediaQueueItem({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.room,
  });

  final int id;
  final String title;
  final String subtitle;
  final LiveRoom room;
}

/// Custom quick action published via Android `PlaybackState.CustomAction`.
@immutable
class LiveMediaCustomAction {
  const LiveMediaCustomAction({
    required this.id,
    required this.label,
    this.active = false,
  });

  final String id;
  final String label;
  final bool active;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LiveMediaCustomAction &&
          id == other.id &&
          label == other.label &&
          active == other.active;

  @override
  int get hashCode => Object.hash(id, label, active);
}

/// Bridges Dart live playback state & room metadata to Android's native
/// `MediaSession` via [MethodChannel].
final class AndroidMediaSession {
  const AndroidMediaSession._();

  static const MethodChannel _channel = MethodChannel('com.mystyle.purelive.tv/media_session');
  static const int _maxUpcomingQueueItems = 12;

  static const String actionToggleDanmaku = 'toggle_danmaku';
  static const String actionNextLine = 'next_line';
  static const String actionRefreshStream = 'refresh_stream';

  static bool _handlerRegistered = false;
  static Future<void> Function()? _onPlay;
  static Future<void> Function()? _onPause;
  static Future<void> Function()? _onStop;
  static void Function()? _onSkipNext;
  static void Function()? _onSkipPrevious;
  static void Function(LiveRoom room)? _onSelectQueueRoom;
  static void Function(String action)? _onCustomAction;
  static Map<int, LiveRoom> _queueRoomById = const <int, LiveRoom>{};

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
    void Function(LiveRoom room)? onSelectQueueRoom,
    void Function(String action)? onCustomAction,
  }) {
    _onSkipNext = onSkipNext;
    _onSkipPrevious = onSkipPrevious;
    _onSelectQueueRoom = onSelectQueueRoom;
    _onCustomAction = onCustomAction;
    if (onSelectQueueRoom == null) {
      _queueRoomById = const <int, LiveRoom>{};
    }
    _ensureChannelHandler();
  }

  static bool get canSkipChannels => _onSkipNext != null || _onSkipPrevious != null;

  static void _ensureChannelHandler() {
    if (_handlerRegistered || !Platform.isAndroid) return;
    _handlerRegistered = true;
    _channel.setMethodCallHandler((MethodCall call) async {
      switch (call.method) {
        case 'onTransportAction':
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
        case 'onSkipToQueueItem':
          final rawId = call.arguments;
          final id = rawId is int ? rawId : (rawId is num ? rawId.toInt() : null);
          if (id != null) {
            final room = _queueRoomById[id];
            if (room != null) {
              _onSelectQueueRoom?.call(room);
            }
          }
        case 'onCustomAction':
          final action = call.arguments as String?;
          if (action != null && action.isNotEmpty) {
            _onCustomAction?.call(action);
          }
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

  /// Builds an ordered MediaSession queue starting with [currentRoom] as active
  /// item `0` followed by up to 12 switchable rooms in circular order after it.
  ///
  /// Returning [currentRoom] at index 0 with `activeQueueId = 0` matches
  /// Android's `MediaSession.setQueue` convention while letting companion
  /// controllers extract all remaining rooms cleanly as "Up Next".
  static List<LiveMediaQueueItem> buildQueue({
    required List<LiveRoom> candidates,
    LiveRoom? currentRoom,
  }) {
    final deduped = <LiveRoom>[];
    for (final room in candidates) {
      if (deduped.any((existing) => existing.hasSameIdentity(room))) continue;
      deduped.add(room);
    }
    if (deduped.isEmpty) return const <LiveMediaQueueItem>[];

    final currentIdx = currentRoom == null
        ? -1
        : deduped.indexWhere((room) => room.hasSameIdentity(currentRoom));

    final orderedOthers = <LiveRoom>[];
    if (currentIdx >= 0) {
      for (int step = 1; step < deduped.length; step++) {
        orderedOthers.add(deduped[(currentIdx + step) % deduped.length]);
      }
    } else {
      orderedOthers.addAll(deduped);
    }
    if (orderedOthers.isEmpty) return const <LiveMediaQueueItem>[];

    final items = <LiveMediaQueueItem>[];
    if (currentRoom != null) {
      final activeRoom = currentIdx >= 0 ? deduped[currentIdx] : currentRoom;
      final activeMeta = formatMetadata(activeRoom);
      items.add(
        LiveMediaQueueItem(
          id: 0,
          title: activeMeta.title,
          subtitle: activeMeta.subtitle,
          room: activeRoom,
        ),
      );
    }
    for (int i = 0; i < orderedOthers.length && i < _maxUpcomingQueueItems; i++) {
      final room = orderedOthers[i];
      final meta = formatMetadata(room);
      items.add(
        LiveMediaQueueItem(
          id: i + 1,
          title: meta.title,
          subtitle: meta.subtitle,
          room: room,
        ),
      );
    }
    return items;
  }

  /// Builds the quick-action chips advertised by PureLive TV to external
  /// MediaSession controllers.
  static List<LiveMediaCustomAction> buildLiveCustomActions({
    required bool danmakuEnabled,
    required int lineIndex,
    required int lineCount,
  }) {
    final actions = <LiveMediaCustomAction>[
      LiveMediaCustomAction(
        id: actionToggleDanmaku,
        label: danmakuEnabled ? '弹幕开' : '弹幕关',
        active: danmakuEnabled,
      ),
    ];
    if (lineCount > 1) {
      final displayIndex = lineIndex.clamp(0, lineCount - 1) + 1;
      actions.add(
        LiveMediaCustomAction(
          id: actionNextLine,
          label: '线路 $displayIndex/$lineCount',
          active: false,
        ),
      );
    }
    actions.add(
      const LiveMediaCustomAction(
        id: actionRefreshStream,
        label: '刷新',
        active: false,
      ),
    );
    return actions;
  }

  static Future<void> updateQueue({
    required List<LiveRoom> candidates,
    LiveRoom? currentRoom,
  }) async {
    final items = buildQueue(candidates: candidates, currentRoom: currentRoom);
    _queueRoomById = <int, LiveRoom>{
      for (final item in items) item.id: item.room,
    };
    if (!Platform.isAndroid) return;
    _ensureChannelHandler();
    final activeId = (currentRoom != null && items.isNotEmpty && items.first.id == 0) ? 0 : -1;
    try {
      await _channel.invokeMethod<void>('updateQueue', <String, Object>{
        'items': items
            .map(
              (item) => <String, Object>{
                'id': item.id,
                'title': item.title,
                'subtitle': item.subtitle,
              },
            )
            .toList(growable: false),
        'activeQueueId': activeId,
        'queueTitle': '直播切换',
      });
    } on MissingPluginException {
      // Non-Android / unit test host.
    } on PlatformException {
      // Ignore transient platform errors.
    }
  }

  static Future<void> updateCustomActions(List<LiveMediaCustomAction> actions) async {
    if (!Platform.isAndroid) return;
    _ensureChannelHandler();
    try {
      await _channel.invokeMethod<void>('updateCustomActions', <String, Object>{
        'actions': actions
            .map(
              (a) => <String, Object>{
                'id': a.id,
                'label': a.label,
                'active': a.active,
              },
            )
            .toList(growable: false),
      });
    } on MissingPluginException {
      // Non-Android / unit test host.
    } on PlatformException {
      // Ignore transient platform errors.
    }
  }

  static Future<void> clear() async {
    _queueRoomById = const <int, LiveRoom>{};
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
