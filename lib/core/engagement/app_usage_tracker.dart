import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:alphajournal/core/utils/app_visibility.dart';

/// Immutable snapshot of active foreground usage and version-scoped prompt state
/// for the currently signed-in user.
@immutable
class AppUsageSnapshot {
  const AppUsageSnapshot({
    this.cumulativeActiveSeconds = 0,
    this.sessionCount = 0,
    this.distinctActiveDays = 0,
    this.currentStreakDays = 0,
    this.longestStreakDays = 0,
    this.meaningfulActions = 0,
    this.tradesLogged = 0,
    this.notesSaved = 0,
    this.lastActiveDateKey,
    this.lastFrictionAt,
    this.lastPromptShownAt,
    this.reviewSnoozedUntil,
    this.reviewDismissedAt,
    this.reviewDismissCountForVersion = 0,
    this.reviewDismissVersion,
    this.reviewSubmittedAt,
    this.reviewSubmittedVersion,
    this.reviewOptedOut = false,
    this.pushOptInDismissedAt,
    this.lastSeenWhatsNewVersion,
    this.celebratedMilestones = const <String>[],
  });

  final int cumulativeActiveSeconds;
  final int sessionCount;
  final int distinctActiveDays;
  final int currentStreakDays;
  final int longestStreakDays;
  final int meaningfulActions;
  final int tradesLogged;
  final int notesSaved;
  final String? lastActiveDateKey;
  final DateTime? lastFrictionAt;
  final DateTime? lastPromptShownAt;
  final DateTime? reviewSnoozedUntil;
  final DateTime? reviewDismissedAt;
  final int reviewDismissCountForVersion;
  final String? reviewDismissVersion;
  final DateTime? reviewSubmittedAt;
  final String? reviewSubmittedVersion;
  final bool reviewOptedOut;
  final DateTime? pushOptInDismissedAt;
  final String? lastSeenWhatsNewVersion;
  final List<String> celebratedMilestones;

  int get cumulativeActiveMinutes => cumulativeActiveSeconds ~/ 60;

  /// Human-friendly badge text for the compact rating popup, e.g.
  /// `2h 14m · 6 trades` or `2h 05m · 4 actions`.
  String get summaryBadgeText {
    final hours = cumulativeActiveSeconds ~/ 3600;
    final mins = (cumulativeActiveSeconds % 3600) ~/ 60;
    final timePart = hours > 0
        ? (mins > 0 ? '${hours}h ${mins}m' : '${hours}h')
        : '${mins.clamp(1, 59)}m';
    if (tradesLogged > 0) {
      return '$timePart · $tradesLogged ${tradesLogged == 1 ? 'trade' : 'trades'}';
    }
    if (notesSaved > 0) {
      return '$timePart · $notesSaved ${notesSaved == 1 ? 'note' : 'notes'}';
    }
    if (meaningfulActions > 0) {
      return '$timePart · $meaningfulActions ${meaningfulActions == 1 ? 'action' : 'actions'}';
    }
    return '$timePart active';
  }

  AppUsageSnapshot copyWith({
    int? cumulativeActiveSeconds,
    int? sessionCount,
    int? distinctActiveDays,
    int? currentStreakDays,
    int? longestStreakDays,
    int? meaningfulActions,
    int? tradesLogged,
    int? notesSaved,
    String? lastActiveDateKey,
    DateTime? lastFrictionAt,
    bool clearFriction = false,
    DateTime? lastPromptShownAt,
    DateTime? reviewSnoozedUntil,
    bool clearReviewSnooze = false,
    DateTime? reviewDismissedAt,
    int? reviewDismissCountForVersion,
    String? reviewDismissVersion,
    DateTime? reviewSubmittedAt,
    String? reviewSubmittedVersion,
    bool? reviewOptedOut,
    DateTime? pushOptInDismissedAt,
    String? lastSeenWhatsNewVersion,
    List<String>? celebratedMilestones,
  }) {
    return AppUsageSnapshot(
      cumulativeActiveSeconds:
          cumulativeActiveSeconds ?? this.cumulativeActiveSeconds,
      sessionCount: sessionCount ?? this.sessionCount,
      distinctActiveDays: distinctActiveDays ?? this.distinctActiveDays,
      currentStreakDays: currentStreakDays ?? this.currentStreakDays,
      longestStreakDays: longestStreakDays ?? this.longestStreakDays,
      meaningfulActions: meaningfulActions ?? this.meaningfulActions,
      tradesLogged: tradesLogged ?? this.tradesLogged,
      notesSaved: notesSaved ?? this.notesSaved,
      lastActiveDateKey: lastActiveDateKey ?? this.lastActiveDateKey,
      lastFrictionAt:
          clearFriction ? null : (lastFrictionAt ?? this.lastFrictionAt),
      lastPromptShownAt: lastPromptShownAt ?? this.lastPromptShownAt,
      reviewSnoozedUntil: clearReviewSnooze
          ? null
          : (reviewSnoozedUntil ?? this.reviewSnoozedUntil),
      reviewDismissedAt: reviewDismissedAt ?? this.reviewDismissedAt,
      reviewDismissCountForVersion:
          reviewDismissCountForVersion ?? this.reviewDismissCountForVersion,
      reviewDismissVersion: reviewDismissVersion ?? this.reviewDismissVersion,
      reviewSubmittedAt: reviewSubmittedAt ?? this.reviewSubmittedAt,
      reviewSubmittedVersion:
          reviewSubmittedVersion ?? this.reviewSubmittedVersion,
      reviewOptedOut: reviewOptedOut ?? this.reviewOptedOut,
      pushOptInDismissedAt: pushOptInDismissedAt ?? this.pushOptInDismissedAt,
      lastSeenWhatsNewVersion:
          lastSeenWhatsNewVersion ?? this.lastSeenWhatsNewVersion,
      celebratedMilestones: celebratedMilestones ?? this.celebratedMilestones,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'cumulativeActiveSeconds': cumulativeActiveSeconds,
    'sessionCount': sessionCount,
    'distinctActiveDays': distinctActiveDays,
    'currentStreakDays': currentStreakDays,
    'longestStreakDays': longestStreakDays,
    'meaningfulActions': meaningfulActions,
    'tradesLogged': tradesLogged,
    'notesSaved': notesSaved,
    'lastActiveDateKey': lastActiveDateKey,
    'lastFrictionAt': lastFrictionAt?.toUtc().toIso8601String(),
    'lastPromptShownAt': lastPromptShownAt?.toUtc().toIso8601String(),
    'reviewSnoozedUntil': reviewSnoozedUntil?.toUtc().toIso8601String(),
    'reviewDismissedAt': reviewDismissedAt?.toUtc().toIso8601String(),
    'reviewDismissCountForVersion': reviewDismissCountForVersion,
    'reviewDismissVersion': reviewDismissVersion,
    'reviewSubmittedAt': reviewSubmittedAt?.toUtc().toIso8601String(),
    'reviewSubmittedVersion': reviewSubmittedVersion,
    'reviewOptedOut': reviewOptedOut,
    'pushOptInDismissedAt': pushOptInDismissedAt?.toUtc().toIso8601String(),
    'lastSeenWhatsNewVersion': lastSeenWhatsNewVersion,
    'celebratedMilestones': celebratedMilestones,
  };

  factory AppUsageSnapshot.fromJson(Map<String, dynamic> json) {
    DateTime? parseDt(String key) {
      final raw = json[key]?.toString();
      if (raw == null || raw.isEmpty) return null;
      return DateTime.tryParse(raw)?.toUtc();
    }

    int parseInt(String key) {
      final val = json[key];
      if (val is int) return val < 0 ? 0 : val;
      if (val is num) return val.toInt().clamp(0, 1 << 30);
      return 0;
    }

    final rawMilestones = json['celebratedMilestones'];
    return AppUsageSnapshot(
      cumulativeActiveSeconds: parseInt('cumulativeActiveSeconds'),
      sessionCount: parseInt('sessionCount'),
      distinctActiveDays: parseInt('distinctActiveDays'),
      currentStreakDays: parseInt('currentStreakDays'),
      longestStreakDays: parseInt('longestStreakDays'),
      meaningfulActions: parseInt('meaningfulActions'),
      tradesLogged: parseInt('tradesLogged'),
      notesSaved: parseInt('notesSaved'),
      lastActiveDateKey: json['lastActiveDateKey']?.toString(),
      lastFrictionAt: parseDt('lastFrictionAt'),
      lastPromptShownAt: parseDt('lastPromptShownAt'),
      reviewSnoozedUntil: parseDt('reviewSnoozedUntil'),
      reviewDismissedAt: parseDt('reviewDismissedAt'),
      reviewDismissCountForVersion: parseInt('reviewDismissCountForVersion'),
      reviewDismissVersion: json['reviewDismissVersion']?.toString(),
      reviewSubmittedAt: parseDt('reviewSubmittedAt'),
      reviewSubmittedVersion: json['reviewSubmittedVersion']?.toString(),
      reviewOptedOut: json['reviewOptedOut'] == true,
      pushOptInDismissedAt: parseDt('pushOptInDismissedAt'),
      lastSeenWhatsNewVersion: json['lastSeenWhatsNewVersion']?.toString(),
      celebratedMilestones: rawMilestones is List
          ? rawMilestones.map((e) => e.toString()).toList(growable: false)
          : const <String>[],
    );
  }
}

/// Meaningful user actions counted toward the 2-hour experience prompt gate.
enum AppMeaningfulAction {
  tradeLogged,
  noteSaved,
  strategySaved,
  calculatorRun,
  postPublished,
  watchlistEdited,
  aiInsightViewed,
}

/// Tracks genuine foreground active usage time per signed-in user.
///
/// Pauses immediately when the app/tab loses visibility via [AppVisibility] and
/// caps individual tick deltas to avoid counting OS sleep intervals.
class AppUsageTracker extends ChangeNotifier {
  AppUsageTracker._();

  static final AppUsageTracker instance = AppUsageTracker._();

  static const String _storagePrefix = 'aj_usage_tracker_v1_';
  static const Duration heartbeatInterval = Duration(seconds: 60);
  static const int maxSingleDeltaSeconds = 180;

  DateTime Function() _clock = () => DateTime.now().toUtc();
  String? _userId;
  AppUsageSnapshot _snapshot = const AppUsageSnapshot();
  DateTime? _foregroundStartedAt;
  Timer? _heartbeatTimer;
  bool _visibilityAttached = false;
  bool _isVisible = true;
  bool _loaded = false;

  String? get userId => _userId;
  bool get isLoaded => _loaded;
  AppUsageSnapshot get snapshot => _snapshot;

  /// Live cumulative active seconds including the current unflushed foreground
  /// slice.
  int get liveActiveSeconds {
    final start = _foregroundStartedAt;
    if (!_isVisible || start == null) return _snapshot.cumulativeActiveSeconds;
    final elapsed = _clock()
        .difference(start)
        .inSeconds
        .clamp(0, maxSingleDeltaSeconds);
    return _snapshot.cumulativeActiveSeconds + elapsed;
  }

  static String _dateKey(DateTime dt) {
    final ist = dt.toUtc().add(const Duration(hours: 5, minutes: 30));
    final y = ist.year.toString().padLeft(4, '0');
    final m = ist.month.toString().padLeft(2, '0');
    final d = ist.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  Future<void> startForUser(String userId) async {
    if (userId.isEmpty) return;
    if (_userId == userId && _loaded) return;
    await stop(flush: _userId != null);
    _userId = userId;
    _loaded = false;

    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('$_storagePrefix$userId');
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          _snapshot = AppUsageSnapshot.fromJson(decoded);
        } else {
          _snapshot = const AppUsageSnapshot();
        }
      } else {
        _snapshot = const AppUsageSnapshot();
      }
    } catch (_) {
      _snapshot = const AppUsageSnapshot();
    }

    final now = _clock();
    final todayKey = _dateKey(now);
    final prevKey = _snapshot.lastActiveDateKey;
    int distinctDays = _snapshot.distinctActiveDays;
    int streak = _snapshot.currentStreakDays;
    if (prevKey != todayKey) {
      distinctDays += 1;
      if (prevKey != null) {
        final yesterdayKey = _dateKey(now.subtract(const Duration(days: 1)));
        streak = prevKey == yesterdayKey ? streak + 1 : 1;
      } else {
        streak = 1;
      }
    }
    final longest =
        streak > _snapshot.longestStreakDays ? streak : _snapshot.longestStreakDays;
    _snapshot = _snapshot.copyWith(
      sessionCount: _snapshot.sessionCount + 1,
      distinctActiveDays: distinctDays,
      currentStreakDays: streak,
      longestStreakDays: longest,
      lastActiveDateKey: todayKey,
    );
    _loaded = true;
    _isVisible = AppVisibility.instance.isVisible;
    _foregroundStartedAt = _isVisible ? now : null;

    if (!_visibilityAttached) {
      _visibilityAttached = true;
      AppVisibility.instance.addListener(_onVisibilityChanged);
    }
    _heartbeatTimer?.cancel();
    _heartbeatTimer = Timer.periodic(heartbeatInterval, (_) {
      flushForegroundSlice();
    });
    await _persist();
    notifyListeners();
  }

  void _onVisibilityChanged(bool visible) {
    if (_isVisible == visible) return;
    if (!visible) {
      flushForegroundSlice();
      _isVisible = false;
      _foregroundStartedAt = null;
    } else {
      _isVisible = true;
      _foregroundStartedAt = _clock();
    }
  }

  /// Commits elapsed active foreground seconds since the last flush.
  Future<void> flushForegroundSlice() async {
    final start = _foregroundStartedAt;
    if (!_isVisible || start == null || _userId == null) return;
    final now = _clock();
    final delta = now.difference(start).inSeconds.clamp(0, maxSingleDeltaSeconds);
    _foregroundStartedAt = now;
    if (delta <= 0) return;
    _snapshot = _snapshot.copyWith(
      cumulativeActiveSeconds: _snapshot.cumulativeActiveSeconds + delta,
    );
    await _persist();
    notifyListeners();
  }

  Future<void> recordAction(AppMeaningfulAction action) async {
    if (_userId == null) return;
    _snapshot = _snapshot.copyWith(
      meaningfulActions: _snapshot.meaningfulActions + 1,
      tradesLogged: action == AppMeaningfulAction.tradeLogged
          ? _snapshot.tradesLogged + 1
          : _snapshot.tradesLogged,
      notesSaved: action == AppMeaningfulAction.noteSaved
          ? _snapshot.notesSaved + 1
          : _snapshot.notesSaved,
    );
    await _persist();
    notifyListeners();
  }

  /// Records a crash/payment/network error so rating prompts back off for 24h.
  Future<void> recordFriction() async {
    if (_userId == null) return;
    _snapshot = _snapshot.copyWith(lastFrictionAt: _clock());
    await _persist();
    notifyListeners();
  }

  Future<void> markPromptShown() async {
    if (_userId == null) return;
    _snapshot = _snapshot.copyWith(lastPromptShownAt: _clock());
    await _persist();
  }

  Future<void> markReviewSnoozed({
    Duration duration = const Duration(days: 14),
  }) async {
    if (_userId == null) return;
    final now = _clock();
    _snapshot = _snapshot.copyWith(
      reviewSnoozedUntil: now.add(duration),
      lastPromptShownAt: now,
    );
    await _persist();
    notifyListeners();
  }

  Future<void> markReviewDismissed({required String appVersion}) async {
    if (_userId == null) return;
    final now = _clock();
    final sameVersion = _snapshot.reviewDismissVersion == appVersion;
    _snapshot = _snapshot.copyWith(
      reviewDismissedAt: now,
      reviewDismissVersion: appVersion,
      reviewDismissCountForVersion:
          sameVersion ? _snapshot.reviewDismissCountForVersion + 1 : 1,
      lastPromptShownAt: now,
    );
    await _persist();
    notifyListeners();
  }

  Future<void> markReviewSubmitted({required String appVersion}) async {
    if (_userId == null) return;
    final now = _clock();
    _snapshot = _snapshot.copyWith(
      reviewSubmittedAt: now,
      reviewSubmittedVersion: appVersion,
      clearReviewSnooze: true,
      lastPromptShownAt: now,
    );
    await _persist();
    notifyListeners();
  }

  Future<void> markReviewOptedOut() async {
    if (_userId == null) return;
    _snapshot = _snapshot.copyWith(
      reviewOptedOut: true,
      lastPromptShownAt: _clock(),
    );
    await _persist();
    notifyListeners();
  }

  Future<void> markPushOptInDismissed() async {
    if (_userId == null) return;
    final now = _clock();
    _snapshot = _snapshot.copyWith(
      pushOptInDismissedAt: now,
      lastPromptShownAt: now,
    );
    await _persist();
    notifyListeners();
  }

  Future<void> markWhatsNewSeen(String appVersion) async {
    if (_userId == null) return;
    _snapshot = _snapshot.copyWith(
      lastSeenWhatsNewVersion: appVersion,
      lastPromptShownAt: _clock(),
    );
    await _persist();
    notifyListeners();
  }

  Future<void> markMilestoneCelebrated(String milestoneKey) async {
    if (_userId == null) return;
    if (_snapshot.celebratedMilestones.contains(milestoneKey)) return;
    _snapshot = _snapshot.copyWith(
      celebratedMilestones: <String>[
        ..._snapshot.celebratedMilestones,
        milestoneKey,
      ],
      lastPromptShownAt: _clock(),
    );
    await _persist();
    notifyListeners();
  }

  Future<void> stop({bool flush = true}) async {
    if (flush) {
      await flushForegroundSlice();
    }
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    _foregroundStartedAt = null;
    if (_visibilityAttached) {
      _visibilityAttached = false;
      AppVisibility.instance.removeListener(_onVisibilityChanged);
    }
  }

  /// Detaches tracking and resets in-memory snapshot on sign-out.
  /// Per-user persisted metrics remain keyed by `userId` and cannot bleed across
  /// accounts.
  Future<void> resetForSignOut() async {
    await stop(flush: false);
    _userId = null;
    _loaded = false;
    _snapshot = const AppUsageSnapshot();
    notifyListeners();
  }

  Future<void> _persist() async {
    final id = _userId;
    if (id == null || id.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('$_storagePrefix$id', jsonEncode(_snapshot.toJson()));
    } catch (_) {}
  }

  @visibleForTesting
  void configureForTest({
    DateTime Function()? clock,
    String? userId,
    AppUsageSnapshot? snapshot,
    bool? visible,
  }) {
    if (clock != null) _clock = clock;
    if (userId != null) {
      _userId = userId;
      _loaded = true;
    }
    if (snapshot != null) _snapshot = snapshot;
    if (visible != null) {
      _isVisible = visible;
      _foregroundStartedAt = visible ? _clock() : null;
    }
    notifyListeners();
  }

  @visibleForTesting
  void simulateVisibilityForTest(bool visible) {
    _onVisibilityChanged(visible);
  }
}
