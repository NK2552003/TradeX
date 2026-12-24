import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

const String _activeWindowSessionKey = 'aj_active_window_v1';
const String _autoReloadVersionSessionKey = 'aj_web_auto_reload_v1';

/// Reads the PerformanceNavigationTiming `type` (`'navigate'`, `'reload'`,
/// `'back_forward'`, or `'prerender'`) when supported by the browser.
String? readWebNavigationType() {
  try {
    final entries = web.window.performance.getEntriesByType('navigation');
    final list = entries.toDart;
    if (list.isEmpty) return null;
    final first = list.first as JSObject;
    if (!first.has('type')) return null;
    final raw = first.getProperty<JSAny?>('type'.toJS);
    return raw?.dartify()?.toString().trim().toLowerCase();
  } catch (_) {
    return null;
  }
}

/// Returns `true` when the user opened a fresh browser tab/window or explicitly
/// reloaded, and `false` when restoring from recent windows / browser
/// `back_forward` history or an already-active window session.
bool detectFreshLaunchForCurrentProcess() {
  final String? navType = readWebNavigationType();
  bool hasActiveWindowToken = false;
  try {
    final existing = web.window.sessionStorage.getItem(_activeWindowSessionKey);
    hasActiveWindowToken = existing != null && existing.trim().isNotEmpty;
  } catch (_) {
    hasActiveWindowToken = false;
  }

  final bool isFresh = classifyWebLaunchSignal(
    navigationType: navType,
    hasActiveWindowToken: hasActiveWindowToken,
  );

  // Stamp this window's sessionStorage so in-window transitions or bfcache
  // restores are recognized as an already-open window rather than a fresh open.
  try {
    web.window.sessionStorage.setItem(
      _activeWindowSessionKey,
      DateTime.now().toUtc().millisecondsSinceEpoch.toString(),
    );
  } catch (_) {}

  return isFresh;
}

/// Pure helper mirrored by [FreshLaunchCoordinator.classifyWebLaunch].
bool classifyWebLaunchSignal({
  required String? navigationType,
  required bool hasActiveWindowToken,
}) {
  final String normalized = (navigationType ?? '').trim().toLowerCase();
  if (normalized == 'back_forward') return false;
  if (normalized == 'reload') return true;
  return !hasActiveWindowToken;
}

bool hasReloadedWebForVersion(String versionKey) {
  final String clean = versionKey.trim();
  if (clean.isEmpty) return false;
  try {
    return web.window.sessionStorage.getItem(_autoReloadVersionSessionKey) ==
        clean;
  } catch (_) {
    return false;
  }
}

void markReloadedWebForVersion(String versionKey) {
  final String clean = versionKey.trim();
  if (clean.isEmpty) return;
  try {
    web.window.sessionStorage.setItem(_autoReloadVersionSessionKey, clean);
  } catch (_) {}
}
