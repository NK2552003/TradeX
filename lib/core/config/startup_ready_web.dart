import 'dart:js_interop';

@JS('globalThis.alphajournalReady')
external JSFunction? get _onReady;

@JS('globalThis.alphajournalStartupError')
external JSFunction? get _onStartupError;

bool _startupFinished = false;

bool get isWebStartupFinished => _startupFinished;

void finishWebStartup() {
  _startupFinished = true;
  try {
    _onReady?.callAsFunction();
  } catch (_) {}
}

void reportWebStartupError(String code) {
  if (_startupFinished) return;
  try {
    _onStartupError?.callAsFunction(null, code.toJS);
  } catch (_) {
    // Fallback: never leave #splash-loader masking an active error view.
    finishWebStartup();
  }
}
