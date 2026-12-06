import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Reference-counted screen-capture & app-switcher thumbnail privacy shield.
///
/// On Android, sets `WindowManager.LayoutParams.FLAG_SECURE` while at least
/// one sensitive surface (Private Messages, E2EE passkey gate, OTP verification,
/// security settings) is mounted. iOS app-switcher snapshots are protected in
/// `SceneDelegate.swift`.
class ScreenPrivacyShield {
  ScreenPrivacyShield._();

  static const MethodChannel _channel = MethodChannel(
    'com.nk2552003.alphajournal/screen_privacy',
  );

  static int _activeClaims = 0;

  @visibleForTesting
  static int get activeClaims => _activeClaims;

  /// Requests `FLAG_SECURE` protection. Pair every call with [release].
  static Future<void> acquire() async {
    _activeClaims += 1;
    if (_activeClaims == 1) {
      await _setNativeSecure(true);
    }
  }

  /// Releases one protection claim; clears `FLAG_SECURE` when count reaches 0.
  static Future<void> release() async {
    if (_activeClaims <= 0) {
      _activeClaims = 0;
      return;
    }
    _activeClaims -= 1;
    if (_activeClaims == 0) {
      await _setNativeSecure(false);
    }
  }

  static Future<void> _setNativeSecure(bool secure) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await _channel.invokeMethod<void>('setSecure', secure);
    } on MissingPluginException {
      // Ignored in headless widget tests.
    } on PlatformException {
      // Never block UI rendering if window flag toggling fails.
    }
  }
}
