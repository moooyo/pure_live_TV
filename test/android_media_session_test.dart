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
}
