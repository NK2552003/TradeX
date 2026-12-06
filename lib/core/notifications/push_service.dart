import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:alphajournal/core/config/env_config.dart';
import 'package:alphajournal/core/config/supabase_config.dart';
import 'package:alphajournal/core/update/app_update_service.dart';
import 'local_notification_bridge.dart';
import 'push_platform_native.dart'
    if (dart.library.js_interop) 'push_platform_web.dart'
    as platform;

/// Registered push device row stored in `public.push_subscriptions`.
class RegisteredPushDevice {
  const RegisteredPushDevice({
    required this.id,
    required this.endpoint,
    required this.platform,
    required this.deviceLabel,
    this.appVersion,
    this.lastSeenAt,
    this.updatedAt,
    this.isCurrentDevice = false,
  });

  final String id;
  final String endpoint;
  final String platform;
  final String deviceLabel;
  final String? appVersion;
  final DateTime? lastSeenAt;
  final DateTime? updatedAt;
  final bool isCurrentDevice;

  factory RegisteredPushDevice.fromMap(
    Map<String, dynamic> row, {
    String? currentEndpoint,
  }) {
    final endpoint = row['endpoint']?.toString() ?? '';
    final isFcm = endpoint.startsWith('fcm:');
    final rawPlatform = row['platform']?.toString().trim() ?? '';
    final resolvedPlatform =
        rawPlatform.isNotEmpty ? rawPlatform : (isFcm ? 'mobile' : 'web');
    final rawLabel = row['device_label']?.toString().trim() ?? '';
    final resolvedLabel = rawLabel.isNotEmpty
        ? rawLabel
        : switch (resolvedPlatform) {
            'android' => 'Android Device',
            'ios' => 'iPhone / iPad',
            'macos' => 'Mac App',
            'web' => 'Web Browser',
            _ => isFcm ? 'Mobile Device' : 'Browser',
          };
    return RegisteredPushDevice(
      id: row['id']?.toString() ?? endpoint,
      endpoint: endpoint,
      platform: resolvedPlatform,
      deviceLabel: resolvedLabel,
      appVersion: row['app_version']?.toString(),
      lastSeenAt: DateTime.tryParse(row['last_seen_at']?.toString() ?? ''),
      updatedAt: DateTime.tryParse(row['updated_at']?.toString() ?? ''),
      isCurrentDevice:
          currentEndpoint != null &&
          currentEndpoint.isNotEmpty &&
          endpoint == currentEndpoint,
    );
  }
}

class PushService extends ChangeNotifier {
  static final instance = PushService();

  String status = 'default';
  bool busy = false;
  bool _initialized = false;
  StreamSubscription<AuthState>? _authSub;
  StreamSubscription<String>? _tokens;
  StreamSubscription<Map<String, dynamic>>? _openedSub;
  StreamSubscription<Map<String, dynamic>>? _foregroundSub;
  Future<void>? _refreshInFlight;
  String? _endpoint;
  String? _lastRegisteredSignature;
  String? _cachedAppVersion;

  final StreamController<Map<String, dynamic>> _incomingOpens =
      StreamController<Map<String, dynamic>>.broadcast();
  final StreamController<Map<String, dynamic>> _foregroundMessages =
      StreamController<Map<String, dynamic>>.broadcast();
  Map<String, dynamic>? _pendingInitialOpen;

  /// Resolves the public VAPID key from `assets/config/client.env`
  /// (Cloudflare Git-connected builds) OR `--dart-define=WEB_PUSH_PUBLIC_KEY`.
  static String get publicKey => EnvConfig.webPushPublicKey;

  bool get isConfigured => platform.isPushConfigured(publicKey);
  bool get isNativePlatform => !kIsWeb;
  String get currentPlatformName => platform.platformName;
  String? get currentEndpoint => _endpoint;

  /// Emits normalized payloads when the user taps an OS push notification
  /// (FCM resume or Web Push `notificationclick` postMessage).
  Stream<Map<String, dynamic>> get incomingOpens => _incomingOpens.stream;

  /// Emits normalized payloads for foreground FCM messages so the in-app
  /// glassmorphic banner can surface them without duplicating OS chrome.
  Stream<Map<String, dynamic>> get foregroundMessages =>
      _foregroundMessages.stream;

  /// Consumes a cold-start notification tap captured during initialization.
  Map<String, dynamic>? takePendingInitialOpen() {
    final pending = _pendingInitialOpen;
    _pendingInitialOpen = null;
    return pending;
  }

  /// Formatted local timezone label for Delivery Health / Quiet Hours UI,
  /// e.g. `IST +05:30` or `UTC +00:00`.
  static String formattedUtcOffset([Duration? offset]) {
    final d = offset ?? DateTime.now().timeZoneOffset;
    final sign = d.isNegative ? '-' : '+';
    final absMin = d.inMinutes.abs();
    final h = (absMin ~/ 60).toString().padLeft(2, '0');
    final m = (absMin % 60).toString().padLeft(2, '0');
    final zone = d.inMinutes == 330 ? 'IST' : 'UTC';
    return '$zone $sign$h:$m';
  }

  void initialize() {
    if (_initialized) return;
    final client = SupabaseConfig.client;
    if (client == null) return;
    _initialized = true;

    LocalNotificationBridge.instance.initialize().catchError((Object _) {});
    _wireMessageStreams();

    _authSub = client.auth.onAuthStateChange.listen((event) {
      if (event.event == AuthChangeEvent.tokenRefreshed) return;
      if (event.session != null) {
        refresh().catchError((Object _) {});
      } else {
        _tokens?.cancel();
        _tokens = null;
        _lastRegisteredSignature = null;
        _endpoint = null;
        status = 'default';
        notifyListeners();
        platform.disablePush().catchError((Object _) => '');
      }
    });
    refresh().catchError((Object _) {});
  }

  void _wireMessageStreams() {
    platform.registerMessageListeners().catchError((Object _) {});
    platform.consumeInitialMessage().then((payload) {
      if (payload == null) return;
      if (_incomingOpens.hasListener && !_incomingOpens.isClosed) {
        _incomingOpens.add(payload);
      } else {
        _pendingInitialOpen = payload;
      }
    }).catchError((Object _) {});

    _openedSub ??= platform.openedMessages.listen((payload) {
      if (!_incomingOpens.isClosed) {
        _incomingOpens.add(payload);
      }
    });
    _foregroundSub ??= platform.foregroundMessages.listen((payload) {
      if (!_foregroundMessages.isClosed) {
        _foregroundMessages.add(payload);
      }
    });
  }

  Future<String> _resolveAppVersion() async {
    if (_cachedAppVersion != null) return _cachedAppVersion!;
    try {
      final identity = await AppUpdateService.instance.currentIdentity();
      _cachedAppVersion = identity.version.toString();
      return _cachedAppVersion!;
    } catch (_) {
      return EnvConfig.appSemverVersion;
    }
  }

  Future<void> refresh() {
    if (_refreshInFlight != null) return _refreshInFlight!;
    late final Future<void> future;
    future = () async {
      try {
        await _refreshImpl();
      } finally {
        if (identical(_refreshInFlight, future)) {
          _refreshInFlight = null;
        }
      }
    }();
    _refreshInFlight = future;
    return future;
  }

  Future<void> _refreshImpl() async {
    final client = SupabaseConfig.client;
    final user = client?.auth.currentUser;
    try {
      status = await platform.pushStatus();
    } catch (_) {
      status = isConfigured ? 'default' : 'unconfigured';
    }
    if (status == 'subscribed' && client != null && user != null) {
      final value = await platform.currentSubscription();
      if (value.isNotEmpty) {
        try {
          await _register(
            client,
            user.id,
            jsonDecode(value) as Map<String, dynamic>,
          );
        } catch (_) {
          status = 'default';
        }
      }
    } else if (user == null) {
      _lastRegisteredSignature = null;
      status = 'default';
    }
    notifyListeners();
  }

  Future<void> _upsertSubscriptionRow(
    SupabaseClient client, {
    required String userId,
    required String endpoint,
    required String p256dh,
    required String auth,
    required int utcOffset,
    required String appVersion,
  }) async {
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final extended = <String, dynamic>{
      'user_id': userId,
      'endpoint': endpoint,
      'p256dh': p256dh,
      'auth': auth,
      'utc_offset_minutes': utcOffset,
      'platform': platform.platformName,
      'device_label': platform.deviceLabel,
      if (appVersion.isNotEmpty) 'app_version': appVersion,
      'last_seen_at': nowIso,
      'updated_at': nowIso,
    };
    try {
      await client
          .from('push_subscriptions')
          .upsert(extended, onConflict: 'endpoint');
    } on PostgrestException catch (error) {
      // Backward compatibility when client runs against a schema before
      // 20261206020000 adds platform/device_label/app_version/last_seen_at.
      if (error.code == '42703' || error.code == 'PGRST204') {
        await client.from('push_subscriptions').upsert({
          'user_id': userId,
          'endpoint': endpoint,
          'p256dh': p256dh,
          'auth': auth,
          'utc_offset_minutes': utcOffset,
          'updated_at': nowIso,
        }, onConflict: 'endpoint');
      } else {
        rethrow;
      }
    }
  }

  Future<void> _register(
    SupabaseClient client,
    String userId,
    Map<String, dynamic> sub, {
    bool force = false,
  }) async {
    if (client.auth.currentUser?.id != userId) {
      throw StateError('Your account changed.');
    }
    final endpoint = sub['endpoint'] as String;
    final keys = sub['keys'] as Map<String, dynamic>?;
    final p256dh = keys?['p256dh']?.toString() ?? '';
    final auth = keys?['auth']?.toString() ?? '';
    final utcOffset = DateTime.now().timeZoneOffset.inMinutes;
    final appVersion = await _resolveAppVersion();
    final signature = '$userId|$endpoint|$p256dh|$auth|$utcOffset|$appVersion';
    if (!force && _lastRegisteredSignature == signature) {
      return;
    }
    await _upsertSubscriptionRow(
      client,
      userId: userId,
      endpoint: endpoint,
      p256dh: p256dh,
      auth: auth,
      utcOffset: utcOffset,
      appVersion: appVersion,
    );
    _endpoint = endpoint;
    _lastRegisteredSignature = signature;
    if (!kIsWeb && _tokens == null) {
      _tokens = platform.tokenChanges.listen((token) async {
        if (client.auth.currentUser?.id != userId) return;
        final nextEndpoint = 'fcm:$token';
        final nextOffset = DateTime.now().timeZoneOffset.inMinutes;
        final nextVersion = await _resolveAppVersion();
        final nextSignature =
            '$userId|$nextEndpoint|||$nextOffset|$nextVersion';
        if (_lastRegisteredSignature == nextSignature) return;
        final previous = _endpoint;
        try {
          await _upsertSubscriptionRow(
            client,
            userId: userId,
            endpoint: nextEndpoint,
            p256dh: '',
            auth: '',
            utcOffset: nextOffset,
            appVersion: nextVersion,
          );
          if (previous != null && previous != nextEndpoint) {
            await client
                .from('push_subscriptions')
                .delete()
                .eq('endpoint', previous);
          }
          _endpoint = nextEndpoint;
          _lastRegisteredSignature = nextSignature;
        } catch (_) {
          status = 'default';
          notifyListeners();
        }
      });
    }
  }

  Future<void> enable() async {
    if (busy) return;
    final client = SupabaseConfig.client;
    final user = client?.auth.currentUser;
    if (client == null || user == null) {
      throw StateError('Sign in to enable notifications.');
    }
    busy = true;
    notifyListeners();
    try {
      await LocalNotificationBridge.instance.initialize();
      final sub =
          jsonDecode(await platform.enablePush(publicKey))
              as Map<String, dynamic>;
      if (client.auth.currentUser?.id != user.id) {
        await platform.disablePush();
        throw StateError('Your account changed. Please try again.');
      }
      await _register(client, user.id, sub, force: true);
      status = 'subscribed';
    } catch (_) {
      String resolvedStatus = 'default';
      try {
        resolvedStatus = await platform.pushStatus();
      } catch (_) {}
      if (resolvedStatus != 'denied') {
        // Do not leave an unregistered subscription looking enabled.
        try {
          await platform.disablePush();
        } catch (_) {}
      }
      status = resolvedStatus == 'denied' ? 'denied' : 'default';
      rethrow;
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> disable() async {
    await _tokens?.cancel();
    _tokens = null;
    _lastRegisteredSignature = null;
    final endpoint = await platform.disablePush();
    if (endpoint.isNotEmpty) {
      await SupabaseConfig.client
          ?.from('push_subscriptions')
          .delete()
          .eq('endpoint', endpoint);
    }
    _endpoint = null;
    status = 'default';
    notifyListeners();
  }

  /// Opens the native Android/iOS per-app notification settings screen.
  Future<bool> openSystemNotificationSettings() =>
      platform.openNotificationSettings();

  /// Opens the native Android App Info / iOS Settings screen (for OEM battery
  /// optimization troubleshooting).
  Future<bool> openAppInfoSettings() => platform.openAppInfo();

  /// Lists all active push subscriptions registered to the signed-in user.
  Future<List<RegisteredPushDevice>> listRegisteredDevices() async {
    final client = SupabaseConfig.client;
    final user = client?.auth.currentUser;
    if (client == null || user == null) return const [];
    try {
      final rows = await client
          .from('push_subscriptions')
          .select(
            'id,endpoint,platform,device_label,app_version,last_seen_at,updated_at',
          )
          .eq('user_id', user.id)
          .order('updated_at', ascending: false);
      return (rows as List<dynamic>)
          .whereType<Map<String, dynamic>>()
          .map(
            (row) => RegisteredPushDevice.fromMap(
              row,
              currentEndpoint: _endpoint,
            ),
          )
          .toList(growable: false);
    } on PostgrestException catch (error) {
      if (error.code == '42703' || error.code == 'PGRST204') {
        final rows = await client
            .from('push_subscriptions')
            .select('id,endpoint,updated_at')
            .eq('user_id', user.id)
            .order('updated_at', ascending: false);
        return (rows as List<dynamic>)
            .whereType<Map<String, dynamic>>()
            .map(
              (row) => RegisteredPushDevice.fromMap(
                row,
                currentEndpoint: _endpoint,
              ),
            )
            .toList(growable: false);
      }
      rethrow;
    }
  }

  /// Removes a registered push device belonging to the signed-in user.
  Future<void> removeRegisteredDevice(RegisteredPushDevice device) async {
    final client = SupabaseConfig.client;
    final user = client?.auth.currentUser;
    if (client == null || user == null) return;
    if (device.isCurrentDevice) {
      await disable();
      return;
    }
    await client
        .from('push_subscriptions')
        .delete()
        .eq('id', device.id)
        .eq('user_id', user.id);
    notifyListeners();
  }

  /// Triggers the server-side rate-limited (3 / 10 min) `send_test_notification`
  /// RPC so the user can verify end-to-end delivery health on their device.
  Future<void> sendTestNotification() async {
    final client = SupabaseConfig.client;
    final user = client?.auth.currentUser;
    if (client == null || user == null) {
      throw StateError('Sign in to send a test notification.');
    }
    await client.rpc('send_test_notification');
  }

  @override
  void dispose() {
    _authSub?.cancel();
    _authSub = null;
    _tokens?.cancel();
    _tokens = null;
    _openedSub?.cancel();
    _openedSub = null;
    _foregroundSub?.cancel();
    _foregroundSub = null;
    _incomingOpens.close();
    _foregroundMessages.close();
    _initialized = false;
    super.dispose();
  }
}
