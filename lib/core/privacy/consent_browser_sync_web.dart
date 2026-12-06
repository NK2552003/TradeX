import 'dart:async';
import 'dart:js_interop';

@JS('globalThis.addEventListener')
external void _listen(JSString name, JSFunction callback);

@JS('globalThis.document.addEventListener')
external void _listenDoc(JSString name, JSFunction callback);

@JS('globalThis.document.visibilityState')
external JSString get _visibilityState;

extension type _StorageChange(JSObject _) implements JSObject {
  external JSString? get key;
}

/// Attached once by the application-scoped controller, never by a dialog.
void watchConsentStorage(void Function() refresh) {
  Timer? debounceTimer;
  void scheduleRefresh() {
    debounceTimer?.cancel();
    debounceTimer = Timer(const Duration(milliseconds: 500), refresh);
  }

  _listen(
    'storage'.toJS,
    ((JSObject event) {
      final key = _StorageChange(event).key?.toDart;
      if (key == null || key.endsWith('alphajournal_consent_v1')) {
        debounceTimer?.cancel();
        refresh();
      }
    }).toJS,
  );
  _listen('focus'.toJS, ((JSObject _) => scheduleRefresh()).toJS);
  _listenDoc(
    'visibilitychange'.toJS,
    ((JSObject _) {
      if (_visibilityState.toDart == 'visible') scheduleRefresh();
    }).toJS,
  );
}
