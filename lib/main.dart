import 'package:alphajournal/core/notifications/push_service.dart';
import 'dart:async';
import 'package:flutter/foundation.dart'
    show debugPrint, kDebugMode, kIsWeb, kReleaseMode;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_web_plugins/url_strategy.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:alphajournal/app.dart';
import 'package:alphajournal/core/app-ui/theme/app_theme_controller.dart';
import 'package:alphajournal/core/cache/fresh_launch_coordinator.dart';
import 'package:alphajournal/core/config/env_config.dart';
import 'package:alphajournal/core/config/legacy_brand_storage_migration.dart';
import 'package:alphajournal/core/config/startup_ready.dart';
import 'package:alphajournal/core/config/supabase_config.dart';
import 'package:alphajournal/core/billing/revenuecat_billing.dart';
import 'package:alphajournal/features/auth/data/services/google_direct_oauth_service.dart';

void _debugLog(String message, [Object? error, StackTrace? stackTrace]) {
  if (!kDebugMode) return;
  final details = error == null ? '' : ': $error';
  final trace = stackTrace == null ? '' : '\n$stackTrace';
  debugPrint('$message$details$trace');
}

Future<T> _boundWebStartup<T>(
  Future<T> future, [
  Duration limit = const Duration(seconds: 6),
]) => kIsWeb ? future.timeout(limit) : future;

bool _isBenignWebStartupError(Object error) {
  final String typeName = error.runtimeType.toString();
  if (typeName.contains('JavaScriptObject') ||
      typeName.contains('NetworkImageLoadException')) {
    return true;
  }
  final String text = error.toString().toLowerCase();
  return text.contains('networkimageloadexception') ||
      text.contains('renderflex overflowed');
}

Future<void> main() async {
  // Capture the untouched browser callback URL (including `#id_token=...`
  // fragment) BEFORE `usePathUrlStrategy()` / `GoRouter` can rewrite history
  // and strip URL hashes on initial startup.
  final Uri? initialWebUri = kIsWeb ? Uri.base : null;

  runZonedGuarded(
    () async {
      WidgetsFlutterBinding.ensureInitialized();
      // Mark a fresh-launch boundary only on cold/fresh opens (never on warm
      // resumes from OS Recents, recent windows, or browser back/forward).
      FreshLaunchCoordinator.instance.initializeForCurrentLaunch();

      // Suppress framework/app debugPrint output in release builds so
      // diagnostic logs and internal state never leak to device/browser logs.
      if (kReleaseMode) {
        debugPrint = (String? message, {int? wrapWidth}) {};
      }

      // Keep development inspector paint overlays from leaking into product
      // previews after hot reloads (yellow baselines / layout boundary markers).
      debugPaintBaselinesEnabled = false;
      debugPaintSizeEnabled = false;
      debugPaintPointersEnabled = false;
      debugRepaintRainbowEnabled = false;

      try {
        await _boundWebStartup(LegacyBrandStorageMigration.run());
      } catch (e) {
        _debugLog('[main] Legacy AlphaJournal storage migration skipped', e);
      }

      // 1. Safely load environment variables (.env file)
      try {
        await _boundWebStartup(EnvConfig.init());
      } catch (e) {
        _debugLog('[main] EnvConfig.init caught error', e);
      }

      // 2. Safely initialize Supabase configuration
      try {
        await _boundWebStartup(SupabaseConfig.initialize());
      } catch (e) {
        _debugLog('[main] SupabaseConfig.initialize caught error', e);
      }

      // 2b. On Web, complete first-party Google OIDC (`#id_token=...`) BEFORE
      // switching to `PathUrlStrategy` / mounting `GoRouter` (whose default
      // `includeHash: false` strips `#id_token=...` via `history.replaceState`)
      // and flush session cookies before any cross-subdomain navigation.
      if (kIsWeb && SupabaseConfig.isConfigured) {
        try {
          final directResult = await _boundWebStartup(
            GoogleDirectOAuthService.instance.consumeWebCallbackIfPresent(
              uri: initialWebUri ?? Uri.base,
              client: SupabaseConfig.client,
            ),
            const Duration(seconds: 10),
          );
          if (directResult.authenticated ||
              SupabaseConfig.client?.auth.currentSession != null) {
            await _boundWebStartup(SupabaseConfig.persistActiveSession());
          }
        } catch (e) {
          _debugLog('[main] Direct Google OIDC callback check warning', e);
        }
      }

      if (kIsWeb) {
        usePathUrlStrategy();
      }

      try {
        await RevenueCatBilling.initialize();
      } catch (e) {
        _debugLog('[main] RevenueCat initialization unavailable', e);
      }

      // 3. System UI styling (safe on all platforms)
      try {
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      } catch (e) {
        _debugLog('[main] SystemChrome configuration skipped', e);
      }

      // 4. Guard FlutterError.onError & PlatformDispatcher.onError against raw
      // JS objects (LegacyJavaScriptObject) on Flutter Web and suppress raw
      // console diagnostic stack dumps in release builds.
      final previousOnError = FlutterError.onError;
      FlutterError.onError = (FlutterErrorDetails details) {
        if (kReleaseMode) {
          return;
        }
        final String exType = details.exception.runtimeType.toString();
        final String exText = details.exceptionAsString();
        if (exType.contains('JavaScriptObject') ||
            exText.contains('LegacyJavaScriptObject')) {
          _debugLog('[FlutterError/Web] $exText');
          return;
        }
        try {
          if (previousOnError != null) {
            previousOnError(details);
          } else {
            FlutterError.presentError(details);
          }
        } catch (_) {
          _debugLog('[FlutterError] $exText', null, details.stack);
        }
      };
      WidgetsBinding.instance.platformDispatcher.onError =
          (Object error, StackTrace stack) {
            if (kReleaseMode) {
              if (kIsWeb &&
                  !isWebStartupFinished &&
                  !_isBenignWebStartupError(error)) {
                reportWebStartupError('ERR_DART_ASYNC');
              }
              return true;
            }
            final String typeName = error.runtimeType.toString();
            if (typeName.contains('JavaScriptObject')) {
              _debugLog('[PlatformDispatcher/Web] $error');
              return true;
            }
            return false;
          };

      // 5. Custom ErrorWidget to avoid blank white screens if a render error occurs
      ErrorWidget.builder = (FlutterErrorDetails details) {
        if (kIsWeb && !isWebStartupFinished) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!isWebStartupFinished) {
              reportWebStartupError('ERR_DART_RENDER');
            }
          });
        }
        return Material(
          color: const Color(0xFF151312),
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24.0),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.error_outline,
                    color: Color(0xFFD9695F),
                    size: 44,
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'Application Encountered an Error',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    kDebugMode
                        ? details.exceptionAsString()
                        : 'Something went wrong while rendering this screen. Please reopen it or try again.',
                    textAlign: TextAlign.center,
                    maxLines: 4,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Color(0xFFA8A29E),
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      };

      PushService.instance.initialize();
      ThemeMode? initialThemeMode;
      AppZoom initialZoom = AppZoom.system;
      AppTextSize initialTextSize = AppTextSize.system;
      try {
        final preferences = await _boundWebStartup(
          SharedPreferences.getInstance(),
        );
        initialThemeMode = switch (preferences
            .getString('ax_theme_mode')
            ?.trim()) {
          'light' => ThemeMode.light,
          'dark' => ThemeMode.dark,
          'system' => ThemeMode.system,
          _ => null,
        };
        initialZoom =
            AppZoom.fromPreference(
              preferences.getString(AppZoom.preferenceKey),
            ) ??
            AppZoom.system;
        initialTextSize =
            AppTextSize.fromPreference(
              preferences.getString(AppTextSize.preferenceKey),
            ) ??
            AppTextSize.system;
      } catch (_) {
        // Keep the default sizing and system theme when local preferences are unavailable.
      }
      runApp(
        AlphaJournalApp(
          initialThemeMode: initialThemeMode,
          initialZoom: initialZoom,
          initialTextSize: initialTextSize,
        ),
      );
    },
    (error, stackTrace) {
      if (kReleaseMode &&
          kIsWeb &&
          !isWebStartupFinished &&
          !_isBenignWebStartupError(error)) {
        reportWebStartupError('ERR_DART_BOOT');
      }
      _debugLog('[main] Unhandled Zone Error', error, stackTrace);
    },
  );
}
