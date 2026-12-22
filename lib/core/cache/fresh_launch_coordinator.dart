import 'package:flutter/foundation.dart';

import 'fresh_launch_coordinator_stub.dart'
    if (dart.library.js_interop) 'fresh_launch_coordinator_web.dart'
    as impl;
import 'stale_cache_store.dart';

/// Coordinates cold/fresh app & web launches vs. warm resumes from OS Recents,
/// recent windows, or already-open browser tabs.
///
/// Behavior guarantee:
/// - **Fresh launch** (app was NOT in OS Recents / recent windows, or user
///   opened a fresh browser tab/window / reloaded): marks a launch boundary on
///   [StaleCacheStore] so every repository automatically fetches fresh live
///   data once while retaining persisted cache snapshots as instant first-paint
///   and offline fallbacks.
/// - **Warm resume** (returning from OS Recents, recent windows, browser tab
///   switch, or browser `back_forward` history restore): does NOT mark a new
///   boundary, preserving in-memory state, scroll position, and warm caches.
class FreshLaunchCoordinator {
  FreshLaunchCoordinator._();

  static final FreshLaunchCoordinator instance = FreshLaunchCoordinator._();

  bool _initialized = false;
  bool _isFreshLaunch = false;
  DateTime? _freshLaunchAt;

  /// Whether the current process startup represents a fresh open (not restored
  /// from Recents / recent windows / browser back-forward cache).
  bool get isFreshLaunch => _isFreshLaunch;

  /// UTC timestamp of the fresh-launch boundary when [isFreshLaunch] is `true`.
  DateTime? get freshLaunchAt => _freshLaunchAt;

  /// Pure classification helper used on Web (and exposed for unit tests).
  static bool classifyWebLaunch({
    required String? navigationType,
    required bool hasActiveWindowToken,
  }) {
    final String normalized = (navigationType ?? '').trim().toLowerCase();
    if (normalized == 'back_forward') return false;
    if (normalized == 'reload') return true;
    return !hasActiveWindowToken;
  }

  /// Evaluates once during `main()` whether this launch is a fresh open, and if
  /// so, arms [StaleCacheStore.markFreshLaunchBoundary] so every screen/page
  /// automatically loads refreshed live data on its first visit.
  bool initializeForCurrentLaunch({DateTime? now}) {
    if (_initialized) return _isFreshLaunch;
    _initialized = true;
    _isFreshLaunch = impl.detectFreshLaunchForCurrentProcess();
    if (_isFreshLaunch) {
      final DateTime boundary = (now ?? DateTime.now()).toUtc();
      _freshLaunchAt = boundary;
      StaleCacheStore.markFreshLaunchBoundary(at: boundary);
    } else {
      _freshLaunchAt = null;
    }
    return _isFreshLaunch;
  }

  /// Returns `true` when Web should automatically reload to apply [versionKey]
  /// on a fresh open (guarded in `sessionStorage` so it reloads at most once
  /// per target version and never loops).
  bool shouldAutoReloadWebForVersion(String versionKey) {
    if (!kIsWeb || !_isFreshLaunch) return false;
    final String clean = versionKey.trim();
    if (clean.isEmpty) return false;
    return !impl.hasReloadedWebForVersion(clean);
  }

  /// Marks [versionKey] as already reloaded in this browser window session.
  void markAutoReloadedWebForVersion(String versionKey) {
    if (!kIsWeb) return;
    impl.markReloadedWebForVersion(versionKey);
  }

  @visibleForTesting
  void resetForTest({bool? isFreshLaunch, DateTime? freshLaunchAt}) {
    if (isFreshLaunch == null) {
      _initialized = false;
      _isFreshLaunch = false;
      _freshLaunchAt = null;
      StaleCacheStore.clearFreshLaunchBoundaryForTest();
      return;
    }
    _initialized = true;
    _isFreshLaunch = isFreshLaunch;
    if (isFreshLaunch) {
      final DateTime boundary = (freshLaunchAt ?? DateTime.now()).toUtc();
      _freshLaunchAt = boundary;
      StaleCacheStore.markFreshLaunchBoundary(at: boundary);
    } else {
      _freshLaunchAt = null;
      StaleCacheStore.clearFreshLaunchBoundaryForTest();
    }
  }
}
