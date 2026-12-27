import 'package:flutter_test/flutter_test.dart';
import 'package:pure_live/core/models/live_room/live_room.dart';
import 'package:pure_live/player/core/android_media_session.dart';

void main() {
  group('AndroidMediaSession.normalizeImageUrl', () {
    test('normalizes protocol-relative URLs to https', () {
      expect(
        AndroidMediaSession.normalizeImageUrl('//live-cover.msstatic.com/huyalive/123.jpg'),
        'https://live-cover.msstatic.com/huyalive/123.jpg',
      );
    });

    test('keeps http/https URLs and drops blank or non-http values', () {
      expect(AndroidMediaSession.normalizeImageUrl('https://a.com/x.png'), 'https://a.com/x.png');
      expect(AndroidMediaSession.normalizeImageUrl('http://a.com/x.png'), 'http://a.com/x.png');
      expect(AndroidMediaSession.normalizeImageUrl(''), isEmpty);
      expect(AndroidMediaSession.normalizeImageUrl('assets/images/logo.png'), isEmpty);
    });
  });

  group('AndroidMediaSession.formatMetadata', () {
    test('formats title, streamer + platform subtitle, cover and avatar fallback', () {
      const room = LiveRoom(
        roomId: '660000',
        platform: 'huya',
        title: 'LPL 季后赛直播',
        nick: '英雄联盟赛事',
        cover: '//live-cover.msstatic.com/cover.jpg',
        avatar: 'https://huyaimg.msstatic.com/avatar.png',
      );

      final meta = AndroidMediaSession.formatMetadata(room);
      expect(meta.title, 'LPL 季后赛直播');
      expect(meta.subtitle, '英雄联盟赛事 · 虎牙');
      expect(meta.artworkUrl, 'https://live-cover.msstatic.com/cover.jpg');
      expect(meta.fallbackArtworkUrl, 'https://huyaimg.msstatic.com/avatar.png');
    });

    test('falls back to avatar when cover is missing and to nick when title is blank', () {
      const room = LiveRoom(
        roomId: '1001',
        platform: 'bilibili',
        title: '',
        nick: '测试主播',
        cover: '',
        avatar: 'https://i0.hdslb.com/avatar.jpg',
      );

      final meta = AndroidMediaSession.formatMetadata(room);
      expect(meta.title, '测试主播');
      expect(meta.subtitle, '哔哩哔哩');
      expect(meta.artworkUrl, 'https://i0.hdslb.com/avatar.jpg');
      expect(meta.fallbackArtworkUrl, isEmpty);
    });
  });

  group('AndroidMediaSession.buildQueue', () {
    test('places current room at id 0 and wraps remaining rooms in circular order', () {
      const r1 = LiveRoom(roomId: '1', platform: 'huya', title: 'Room 1', nick: 'Host 1');
      const r2 = LiveRoom(roomId: '2', platform: 'douyu', title: 'Room 2', nick: 'Host 2');
      const r3 = LiveRoom(roomId: '3', platform: 'bilibili', title: 'Room 3', nick: 'Host 3');

      final queue = AndroidMediaSession.buildQueue(
        candidates: const <LiveRoom>[r1, r2, r3, r2],
        currentRoom: r2,
      );

      expect(queue.map((e) => e.id).toList(), <int>[0, 1, 2]);
      expect(queue.map((e) => e.room.roomId).toList(), <String>['2', '3', '1']);
      expect(queue[1].title, 'Room 3');
      expect(queue[1].subtitle, 'Host 3 · 哔哩哔哩');
    });

    test('returns empty queue when only the current room is available', () {
      const r1 = LiveRoom(roomId: '1', platform: 'huya', title: 'Only Room', nick: 'Host');
      expect(
        AndroidMediaSession.buildQueue(candidates: const <LiveRoom>[r1], currentRoom: r1),
        isEmpty,
      );
    });
  });

  group('AndroidMediaSession.buildLiveCustomActions', () {
    test('includes next_line only when multiple lines exist', () {
      final singleLine = AndroidMediaSession.buildLiveCustomActions(
        danmakuEnabled: true,
        lineIndex: 0,
        lineCount: 1,
      );
      expect(singleLine.map((a) => a.id).toList(), <String>[
        AndroidMediaSession.actionToggleDanmaku,
        AndroidMediaSession.actionRefreshStream,
      ]);
      expect(singleLine.first.label, '弹幕开');
      expect(singleLine.first.active, isTrue);

      final multiLine = AndroidMediaSession.buildLiveCustomActions(
        danmakuEnabled: false,
        lineIndex: 1,
        lineCount: 3,
      );
      expect(multiLine.map((a) => a.id).toList(), <String>[
        AndroidMediaSession.actionToggleDanmaku,
        AndroidMediaSession.actionNextLine,
        AndroidMediaSession.actionRefreshStream,
      ]);
      expect(multiLine[0].label, '弹幕关');
      expect(multiLine[0].active, isFalse);
      expect(multiLine[1].label, '线路 2/3');
    });
  });
}
