import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';

@JS('alphajournalPushSubscription')
external JSPromise<JSString> _subscription();

@JS('alphajournalPushStatus')
external JSPromise<JSString> _status();

@JS('alphajournalPushEnable')
external JSPromise<JSString> _enable(JSString key);

@JS('alphajournalPushDisable')
external JSPromise<JSString> _disable();

@JS('alphajournalPushOnClick')
external void _onClick(JSFunction? callback);

final StreamController<Map<String, dynamic>> _openedMessages =
    StreamController<Map<String, dynamic>>.broadcast();
bool _webListenerWired = false;

String get platformName => 'web';
String get deviceLabel => 'AlphaJournal Web Browser';

bool isPushConfigured(String webPublicKey) => webPublicKey.trim().isNotEmpty;

Future<String> currentSubscription() async =>
    (await _subscription().toDart).toDart;

Future<String> pushStatus() async => (await _status().toDart).toDart;

Future<String> enablePush(String key) async =>
    (await _enable(key.toJS).toDart).toDart;

Future<String> disablePush() async => (await _disable().toDart).toDart;

Stream<String> get tokenChanges => const Stream.empty();

Stream<Map<String, dynamic>> get foregroundMessages => const Stream.empty();

Stream<Map<String, dynamic>> get openedMessages => _openedMessages.stream;

Future<Map<String, dynamic>?> consumeInitialMessage() async => null;

Future<void> registerMessageListeners() async {
  if (_webListenerWired) return;
  _webListenerWired = true;
  try {
    _onClick(
      ((JSString raw) {
        try {
          final decoded = jsonDecode(raw.toDart);
          if (decoded is Map<String, dynamic> && !_openedMessages.isClosed) {
            _openedMessages.add(decoded);
          }
        } catch (_) {}
      }).toJS,
    );
  } catch (_) {
    // Older cached push_notifications.js without click bridge.
  }
}

Future<bool> openNotificationSettings() async => false;

Future<bool> openAppInfo() async => false;
