import 'package:flutter_test/flutter_test.dart';
import 'package:pure_live/domains/device/deep_link_handler.dart';
import 'package:pure_live/platforms/sites.dart';

void main() {
  group('parseDirectDeepLink', () {
    test('parses purelive://room/<platform>/<roomId>', () {
      expect(
        parseDirectDeepLink('purelive://room/huya/660000'),
        (roomId: '660000', platformId: Sites.huyaSite),
      );
      expect(
        parseDirectDeepLink('purelive://room/bilibili/21452505'),
        (roomId: '21452505', platformId: Sites.bilibiliSite),
      );
    });

    test('parses purelive://<platform>/<roomId>', () {
      expect(
        parseDirectDeepLink('purelive://douyu/9999'),
        (roomId: '9999', platformId: Sites.douyuSite),
      );
    });

    test('extracts rid query param from douyu topic links', () {
      expect(
        parseDirectDeepLink('https://www.douyu.com/topic/LPL?rid=288016'),
        (roomId: '288016', platformId: Sites.douyuSite),
      );
    });

    test('ignores standard web URLs and invalid custom schemes', () {
      expect(parseDirectDeepLink('https://www.huya.com/660000'), isNull);
      expect(parseDirectDeepLink('purelive://room/unknown/123'), isNull);
      expect(parseDirectDeepLink(''), isNull);
    });
  });
}
