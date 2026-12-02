import 'dart:convert';
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:alphajournal/core/config/supabase_config.dart';
import 'push_platform_native.dart'
    if (dart.library.js_interop) 'push_platform_web.dart'
    as platform;

class PushService extends ChangeNotifier {
  static final instance = PushService();
  String status = 'default';
  bool busy = false;
  bool _initialized = false;
  StreamSubscription<AuthState>? _authSub;
  StreamSubscription<String>? _tokens;
  Future<void>? _refreshInFlight;
  String? _endpoint;
  String? _lastRegisteredSignature;
  static const publicKey = String.fromEnvironment('WEB_PUSH_PUBLIC_KEY');

  void initialize() {
    if (_initialized) return;
    final client = SupabaseConfig.client;
    if (client == null) return;
    _initialized = true;
    _authSub = client.auth.onAuthStateChange.listen((event) {
      if (event.event == AuthChangeEvent.tokenRefreshed) return;
      if (event.session != null) {
        refresh().catchError((Object _) {});
      } else {
        _tokens?.cancel();
        _tokens = null;
        _lastRegisteredSignature = null;
        status = 'default';
        notifyListeners();
      }
    });
    refresh().catchError((Object _) {});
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
    status = await platform.pushStatus();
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
    final signature = '$userId|$endpoint|$p256dh|$auth|$utcOffset';
    if (!force && _lastRegisteredSignature == signature) {
      return;
    }
    await client.from('push_subscriptions').upsert({
      'user_id': userId,
      'endpoint': endpoint,
      'p256dh': p256dh,
      'auth': auth,
      'utc_offset_minutes': utcOffset,
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    }, onConflict: 'endpoint');
    _endpoint = endpoint;
    _lastRegisteredSignature = signature;
    if (!kIsWeb && _tokens == null) {
      _tokens = platform.tokenChanges.listen((token) async {
        if (client.auth.currentUser?.id != userId) return;
        final nextEndpoint = 'fcm:$token';
        final nextOffset = DateTime.now().timeZoneOffset.inMinutes;
        final nextSignature = '$userId|$nextEndpoint|||$nextOffset';
        if (_lastRegisteredSignature == nextSignature) return;
        final previous = _endpoint;
        try {
          await client.from('push_subscriptions').upsert({
            'user_id': userId,
            'endpoint': nextEndpoint,
            'p256dh': '',
            'auth': '',
            'utc_offset_minutes': nextOffset,
          }, onConflict: 'endpoint');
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
      // Do not leave an unregistered browser subscription looking enabled.
      try {
        await platform.disablePush();
      } catch (_) {}
      status = 'default';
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
    status = 'default';
    notifyListeners();
  }

  @override
  void dispose() {
    _authSub?.cancel();
    _authSub = null;
    _tokens?.cancel();
    _tokens = null;
    _initialized = false;
    super.dispose();
  }
}
