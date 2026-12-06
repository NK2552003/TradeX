// FCM token HTTP v1 delivery remains supported; migrate to FID delivery as a coordinated backend change.
// ignore_for_file: deprecated_member_use

import 'dart:async';
import 'dart:convert';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:alphajournal/core/config/env_config.dart';

const MethodChannel _nativeSettingsChannel = MethodChannel(
  'com.nk2552003.alphajournal/notifications',
);

/// Top-level background FCM isolate entry point.
///
/// Server-side `push-dispatch` includes the notification display block for
/// FCM/APNs so the OS renders the banner even while killed/backgrounded; this
/// handler stays minimal and never logs user data.
@pragma('vm:entry-point')
Future<void> alphajournalFirebaseBackgroundHandler(RemoteMessage message) async {
  // Keep lightweight; no PII logging or network side effects required here.
}

bool _bgHandlerRegistered = false;
StreamSubscription<RemoteMessage>? _foregroundSub;
StreamSubscription<RemoteMessage>? _openedSub;
final StreamController<Map<String, dynamic>> _foregroundMessages =
    StreamController<Map<String, dynamic>>.broadcast();
final StreamController<Map<String, dynamic>> _openedMessages =
    StreamController<Map<String, dynamic>>.broadcast();

bool get _supported => const <TargetPlatform>[
  TargetPlatform.android,
  TargetPlatform.iOS,
  TargetPlatform.macOS,
].contains(defaultTargetPlatform);

String get platformName => switch (defaultTargetPlatform) {
  TargetPlatform.android => 'android',
  TargetPlatform.iOS => 'ios',
  TargetPlatform.macOS => 'macos',
  _ => 'native',
};

String get deviceLabel => switch (defaultTargetPlatform) {
  TargetPlatform.android => 'AlphaJournal on Android',
  TargetPlatform.iOS => 'AlphaJournal on iOS',
  TargetPlatform.macOS => 'AlphaJournal on macOS',
  _ => 'AlphaJournal Desktop',
};

String _resolvedAppId() {
  if (defaultTargetPlatform == TargetPlatform.iOS ||
      defaultTargetPlatform == TargetPlatform.macOS) {
    final iosId = EnvConfig.firebaseIosAppId;
    if (iosId.isNotEmpty) return iosId;
  }
  return EnvConfig.firebaseAppId;
}

bool isPushConfigured(String webPublicKey) {
  if (!_supported) return false;
  if (Firebase.apps.isNotEmpty) return true;
  return EnvConfig.firebaseApiKey.isNotEmpty &&
      _resolvedAppId().isNotEmpty &&
      EnvConfig.firebaseMessagingSenderId.isNotEmpty &&
      EnvConfig.firebaseProjectId.isNotEmpty;
}

Map<String, dynamic> _remoteMessageToMap(RemoteMessage message) {
  final map = <String, dynamic>{...message.data};
  final notification = message.notification;
  if (notification != null) {
    if (notification.title != null && notification.title!.isNotEmpty) {
      map['title'] = notification.title;
    }
    if (notification.body != null && notification.body!.isNotEmpty) {
      map['body'] = notification.body;
    }
  }
  return map;
}

Future<FirebaseMessaging> _messaging() async {
  if (!_supported) {
    throw StateError('Use the browser app for notifications on this platform.');
  }
  if (Firebase.apps.isEmpty) {
    final apiKey = EnvConfig.firebaseApiKey;
    final appId = _resolvedAppId();
    final sender = EnvConfig.firebaseMessagingSenderId;
    final project = EnvConfig.firebaseProjectId;
    if ([apiKey, appId, sender, project].any((value) => value.isEmpty)) {
      throw StateError('Native push is not configured in this build.');
    }
    final bundleId = EnvConfig.firebaseIosBundleId;
    await Firebase.initializeApp(
      options: FirebaseOptions(
        apiKey: apiKey,
        appId: appId,
        messagingSenderId: sender,
        projectId: project,
        iosBundleId: bundleId.isEmpty ? 'com.nk2552003.alphajournal' : bundleId,
      ),
    );
  }
  if (!_bgHandlerRegistered) {
    _bgHandlerRegistered = true;
    try {
      FirebaseMessaging.onBackgroundMessage(
        alphajournalFirebaseBackgroundHandler,
      );
    } catch (_) {}
  }
  _foregroundSub ??= FirebaseMessaging.onMessage.listen((message) {
    if (!_foregroundMessages.isClosed) {
      _foregroundMessages.add(_remoteMessageToMap(message));
    }
  });
  _openedSub ??= FirebaseMessaging.onMessageOpenedApp.listen((message) {
    if (!_openedMessages.isClosed) {
      _openedMessages.add(_remoteMessageToMap(message));
    }
  });
  return FirebaseMessaging.instance;
}

Future<Map<String, dynamic>?> consumeInitialMessage() async {
  if (!_supported || !isPushConfigured('')) return null;
  try {
    final messaging = await _messaging();
    final initial = await messaging.getInitialMessage();
    if (initial == null) return null;
    return _remoteMessageToMap(initial);
  } catch (_) {
    return null;
  }
}

Future<void> registerMessageListeners() async {
  if (!_supported || !isPushConfigured('')) return;
  try {
    await _messaging();
  } catch (_) {}
}

Stream<Map<String, dynamic>> get foregroundMessages =>
    _foregroundMessages.stream;

Stream<Map<String, dynamic>> get openedMessages => _openedMessages.stream;

Future<String> currentSubscription() async {
  if (await pushStatus() != 'subscribed') return '';
  final token = await FirebaseMessaging.instance.getToken();
  return token == null
      ? ''
      : jsonEncode({
          'endpoint': 'fcm:$token',
          'keys': {'p256dh': '', 'auth': ''},
        });
}

Future<String> pushStatus() async {
  if (!_supported) return 'unsupported';
  if (!isPushConfigured('')) return 'unconfigured';
  final messaging = await _messaging();
  final permission =
      (await messaging.getNotificationSettings()).authorizationStatus;
  if (permission == AuthorizationStatus.denied) return 'denied';
  if (permission == AuthorizationStatus.notDetermined) return 'default';
  return messaging.isAutoInitEnabled && await messaging.getToken() != null
      ? 'subscribed'
      : 'default';
}

Future<String> enablePush(String key) async {
  final messaging = await _messaging();
  final permission = await messaging.requestPermission(
    alert: true,
    badge: true,
    sound: true,
  );
  if (!const <AuthorizationStatus>[
    AuthorizationStatus.authorized,
    AuthorizationStatus.provisional,
  ].contains(permission.authorizationStatus)) {
    throw StateError(
      'Notifications are blocked. Enable them in device settings.',
    );
  }
  await messaging.setAutoInitEnabled(true);
  await messaging.setForegroundNotificationPresentationOptions(
    alert: false, // Foreground live banner inside AlphaJournal presents these.
    badge: true,
    sound: true,
  );
  final token = await messaging.getToken();
  if (token == null) {
    throw StateError('Device registration is not ready. Please try again.');
  }
  return jsonEncode({
    'endpoint': 'fcm:$token',
    'keys': {'p256dh': '', 'auth': ''},
  });
}

Future<String> disablePush() async {
  if (!_supported || Firebase.apps.isEmpty) return '';
  final messaging = FirebaseMessaging.instance;
  final token = await messaging.getToken();
  await messaging.setAutoInitEnabled(false);
  await messaging.deleteToken();
  return token == null ? '' : 'fcm:$token';
}

Stream<String> get tokenChanges => FirebaseMessaging.instance.onTokenRefresh;

Future<bool> openNotificationSettings() async {
  if (!_supported) return false;
  try {
    final result = await _nativeSettingsChannel.invokeMethod<bool>(
      'openNotificationSettings',
    );
    return result == true;
  } catch (_) {
    return false;
  }
}

Future<bool> openAppInfo() async {
  if (!_supported) return false;
  try {
    final result = await _nativeSettingsChannel.invokeMethod<bool>(
      'openAppInfo',
    );
    return result == true;
  } catch (_) {
    return false;
  }
}
