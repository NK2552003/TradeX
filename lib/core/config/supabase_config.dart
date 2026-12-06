import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:alphajournal/core/config/cross_subdomain_storage.dart';
import 'package:alphajournal/core/config/env_config.dart';

class SupabaseConfig {
  SupabaseConfig._();

  // Default credentials (resolved from EnvConfig or runtime settings)
  static String supabaseUrl = EnvConfig.supabaseUrl;
  static String supabaseAnonKey = EnvConfig.supabaseAnonKey;

  static bool _isInitialized = false;
  static CrossSubdomainLocalStorage? _localStorage;
  static StreamSubscription<AuthState>? _earlyAuthSub;
  static bool _pendingPasswordRecovery = false;
  static bool get isInitialized => _isInitialized;

  /// Returns `true` once if a cold-start `passwordRecovery` PKCE event fired
  /// inside [initialize] before `AuthWrapper` attached its listener.
  static bool consumePendingPasswordRecovery() {
    if (!_pendingPasswordRecovery) return false;
    _pendingPasswordRecovery = false;
    return true;
  }

  @visibleForTesting
  static void markPendingPasswordRecoveryForTest() {
    _pendingPasswordRecovery = true;
  }

  /// Returns true if valid Supabase credentials (not default placeholders) are present
  static bool get isConfigured {
    return _isInitialized &&
        supabaseUrl.isNotEmpty &&
        !supabaseUrl.contains('placeholder.supabase.co') &&
        supabaseAnonKey.isNotEmpty &&
        !supabaseAnonKey.contains('placeholder');
  }

  /// Initialize Supabase Flutter SDK safely
  static Future<void> initialize({String? customUrl, String? customKey}) async {
    try {
      if (customUrl != null && customUrl.isNotEmpty) {
        supabaseUrl = customUrl;
      } else {
        supabaseUrl = EnvConfig.supabaseUrl;
      }

      if (customKey != null && customKey.isNotEmpty) {
        supabaseAnonKey = customKey;
      } else {
        supabaseAnonKey = EnvConfig.supabaseAnonKey;
      }

      if (supabaseUrl.isEmpty ||
          supabaseAnonKey.isEmpty ||
          supabaseUrl.contains('placeholder.supabase.co') ||
          supabaseAnonKey.contains('placeholder')) {
        debugPrint(
          '[SupabaseConfig] Supabase running in local mock mode (URL/Key unconfigured or placeholder).',
        );
        _isInitialized = false;
        return;
      }

      final localStorage = CrossSubdomainLocalStorage.forUrl(supabaseUrl);
      await Supabase.initialize(
        url: supabaseUrl,
        publishableKey: supabaseAnonKey,
        debug: kDebugMode,
        authOptions: FlutterAuthClientOptions(localStorage: localStorage),
      );
      _localStorage = localStorage;
      _isInitialized = true;
      await _earlyAuthSub?.cancel();
      _earlyAuthSub = Supabase.instance.client.auth.onAuthStateChange.listen((
        AuthState data,
      ) {
        if (data.event == AuthChangeEvent.passwordRecovery) {
          _pendingPasswordRecovery = true;
        }
      });
      debugPrint(
        '[SupabaseConfig] Supabase SDK successfully initialized for $supabaseUrl.',
      );
    } catch (e, stack) {
      _isInitialized = false;
      _localStorage = null;
      debugPrint(
        '[SupabaseConfig] Failed to initialize Supabase SDK: $e\n$stack',
      );
    }
  }

  /// Explicitly flushes the current Supabase session to local storage and
  /// shared `.alphajournal.in` cookies so cross-subdomain redirects right after
  /// OAuth never race ahead of Supabase's unawaited `onAuthStateChange` writer.
  static Future<void> persistActiveSession() async {
    final session = client?.auth.currentSession;
    final storage = _localStorage;
    if (session == null || storage == null) return;
    try {
      await storage.persistSession(jsonEncode(session.toJson()));
    } catch (e) {
      debugPrint('[SupabaseConfig] persistActiveSession warning: $e');
    }
  }

  /// Helper getter to safely access SupabaseClient instance
  static SupabaseClient? get client {
    if (!_isInitialized) return null;
    try {
      return Supabase.instance.client;
    } catch (_) {
      return null;
    }
  }
}
