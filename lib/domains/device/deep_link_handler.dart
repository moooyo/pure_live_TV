import 'dart:async';
import 'package:pure_live/exports/exports.dart';
import 'package:pure_live/services/cookie_manager/bilibili/bilibili_account_roster.dart';

typedef ParsedDirectDeepLink = ({String roomId, String platformId});

/// Parses custom `purelive://` links and platform-specific web URL shapes
/// (e.g. Douyu topic rooms with `?rid=`) that need direct extraction before
/// falling back to [UrlParseEngine].
ParsedDirectDeepLink? parseDirectDeepLink(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;

  final uri = Uri.tryParse(trimmed);
  if (uri == null) return null;

  final scheme = uri.scheme.toLowerCase();
  final host = uri.host.toLowerCase();
  final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();

  if (scheme == 'purelive') {
    if (host == 'room' && segments.length >= 2) {
      final platformId = segments[0].toLowerCase();
      final roomId = segments[1];
      if (Sites.supportedSiteIds.contains(platformId) && roomId.isNotEmpty) {
        return (roomId: roomId, platformId: platformId);
      }
      return null;
    }
    if (Sites.supportedSiteIds.contains(host) && segments.isNotEmpty) {
      return (roomId: segments.first, platformId: host);
    }
    return null;
  }

  if ((scheme == 'http' || scheme == 'https') &&
      (host == 'douyu.com' || host.endsWith('.douyu.com'))) {
    final rid = uri.queryParameters['rid']?.trim();
    if (rid != null && rid.isNotEmpty) {
      return (roomId: rid, platformId: Sites.douyuSite);
    }
  }

  return null;
}

/// Receives Android `ACTION_VIEW` deep links from [DeepLinkChannel] and opens
/// the resolved live room directly on TV.
class DeepLinkListener extends ConsumerStatefulWidget {
  const DeepLinkListener({super.key});

  @override
  ConsumerState<DeepLinkListener> createState() => _DeepLinkListenerState();
}

class _DeepLinkListenerState extends ConsumerState<DeepLinkListener> {
  static const MethodChannel _channel = MethodChannel('pure_live/deep_link');

  final BilibiliAccountRoster _roster = BilibiliAccountRoster.instance;
  String? _deferredLink;
  bool _opening = false;

  @override
  void initState() {
    super.initState();
    _roster.addListener(_onRosterChanged);
    _channel.setMethodCallHandler(_handleMethodCall);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_fetchInitialLink());
    });
  }

  @override
  void dispose() {
    _roster.removeListener(_onRosterChanged);
    _channel.setMethodCallHandler(null);
    super.dispose();
  }

  void _onRosterChanged() {
    if (!_roster.showStartupUnlock && _deferredLink != null) {
      final link = _deferredLink!;
      _deferredLink = null;
      unawaited(_openDeepLink(link));
    }
  }

  Future<void> _fetchInitialLink() async {
    try {
      final link = await _channel.invokeMethod<String>('getInitialLink');
      if (link != null && link.trim().isNotEmpty && mounted) {
        await _openDeepLink(link);
      }
    } catch (_) {
      // Non-Android platforms or unit tests without platform channel registration.
    }
  }

  Future<dynamic> _handleMethodCall(MethodCall call) async {
    if (call.method == 'onLink') {
      final link = call.arguments as String?;
      if (link != null && link.trim().isNotEmpty && mounted) {
        unawaited(_openDeepLink(link));
      }
    }
  }

  Future<void> _openDeepLink(String raw) async {
    if (!mounted) return;
    if (_roster.showStartupUnlock) {
      _deferredLink = raw;
      return;
    }
    if (ref.read(startupControllerProvider)) {
      return;
    }
    if (_opening) return;
    _opening = true;

    final link = raw.trim();
    try {
      if (Sites.isRetiredLink(link)) {
        if (mounted) ToastUtil.show(i18n('platform_retired'));
        return;
      }

      String? roomId;
      String? platformId;

      final direct = parseDirectDeepLink(link);
      if (direct != null) {
        roomId = direct.roomId;
        platformId = direct.platformId;
      } else {
        final parsed = await ref.read(urlParseEngineProvider).parse(link);
        if (parsed.length >= 2 && parsed[0].isNotEmpty && parsed[1].isNotEmpty) {
          roomId = parsed[0];
          platformId = parsed[1];
        }
      }

      if (roomId == null ||
          platformId == null ||
          !Sites.supportedSiteIds.contains(platformId)) {
        if (mounted) ToastUtil.show(i18n('toolbox_parse_failed'));
        return;
      }

      final room = await Sites.of(platformId).liveSite.getRoomDetail(
        LiveRoom(roomId: roomId, platform: platformId),
      );
      if (!mounted) return;

      final router = ref.read(routerProvider);
      final matches = router.routerDelegate.currentConfiguration.matches;
      final currentPath = matches.isNotEmpty ? matches.last.matchedLocation : '';
      if (currentPath == AppRoutes.kLivePlay) {
        router.pushReplacement(AppRoutes.kLivePlay, extra: room);
      } else {
        router.push(AppRoutes.kLivePlay, extra: room);
      }
    } catch (_) {
      if (mounted) ToastUtil.show(i18n('toolbox_parse_failed'));
    } finally {
      _opening = false;
    }
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
