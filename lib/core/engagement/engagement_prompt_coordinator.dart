import 'package:flutter/foundation.dart';

import 'app_usage_tracker.dart';

/// Priority-ordered engagement sheets coordinated so the user never receives
/// stacked or nagging popups.
enum EngagementPromptKind {
  whatsNew,
  pushOptIn,
  milestone,
  experienceReview,
}

/// Live UI guard context passed to [AppEngagementPromptCoordinator.evaluate].
@immutable
class EngagementScreenContext {
  const EngagementScreenContext({
    required this.appVersion,
    this.isAuthenticated = true,
    this.isKeyboardOpen = false,
    this.isInEditor = false,
    this.isRecordingVoice = false,
    this.isInLiveRoom = false,
    this.isInCheckout = false,
    this.hasOpenModal = false,
    this.hasWhatsNew = false,
    this.pushStatus = 'default',
    this.pushConfigured = true,
    this.pendingMilestoneKey,
    this.experiencePromptsEnabled = true,
    this.milestonesEnabled = true,
  });

  final String appVersion;
  final bool isAuthenticated;
  final bool isKeyboardOpen;
  final bool isInEditor;
  final bool isRecordingVoice;
  final bool isInLiveRoom;
  final bool isInCheckout;
  final bool hasOpenModal;
  final bool hasWhatsNew;
  final String pushStatus;
  final bool pushConfigured;
  final String? pendingMilestoneKey;
  final bool experiencePromptsEnabled;
  final bool milestonesEnabled;

  bool get isBusyOrSensitive =>
      isKeyboardOpen ||
      isInEditor ||
      isRecordingVoice ||
      isInLiveRoom ||
      isInCheckout ||
      hasOpenModal;
}

/// Global coordinator that decides whether (and which single) compact bottom
/// sheet may appear right now.
///
/// Rules:
/// - Maximum **1** proactive prompt per app session.
/// - Minimum **72 hours** between any two proactive prompts.
/// - **24-hour** friction grace period after any recorded crash/payment/network error.
/// - Suppressed while keyboard, editor, voice recording, live room, checkout,
///   or another modal is open.
/// - 2-hour experience rating gate: `>= 7200s` active foreground time,
///   `>= 2` sessions, `>= 3` meaningful actions, respecting `14d` snooze,
///   `30d` dismiss (max 2 per version), `180d` post-submit cooldown, and
///   permanent opt-out.
class AppEngagementPromptCoordinator {
  AppEngagementPromptCoordinator._();

  static final AppEngagementPromptCoordinator instance =
      AppEngagementPromptCoordinator._();

  static const int minReviewActiveSeconds = 7200; // 2 hours
  static const int minReviewSessions = 2;
  static const int minReviewActions = 3;
  static const int maxDismissalsPerVersion = 2;
  static const Duration minGapBetweenPrompts = Duration(hours: 72);
  static const Duration frictionGracePeriod = Duration(hours: 24);
  static const Duration reviewDismissCooldown = Duration(days: 30);
  static const Duration reviewPostSubmitCooldown = Duration(days: 180);
  static const Duration pushOptInCooldown = Duration(days: 14);

  bool _shownThisSession = false;

  bool get shownThisSession => _shownThisSession;

  void markShownInSession() {
    _shownThisSession = true;
  }

  void resetSession() {
    _shownThisSession = false;
  }

  /// Evaluates the next eligible prompt in strict priority order:
  /// `whatsNew` → `pushOptIn` → `milestone` → `experienceReview`.
  EngagementPromptKind? evaluate({
    required AppUsageSnapshot snapshot,
    required EngagementScreenContext screen,
    int? liveActiveSeconds,
    DateTime? now,
  }) {
    if (!screen.isAuthenticated) return null;
    if (_shownThisSession) return null;
    if (screen.isBusyOrSensitive) return null;

    final clock = (now ?? DateTime.now()).toUtc();

    // 24h friction grace period.
    final frictionAt = snapshot.lastFrictionAt;
    if (frictionAt != null && clock.difference(frictionAt) < frictionGracePeriod) {
      return null;
    }

    // 72h global cooldown between any proactive prompts.
    final lastShown = snapshot.lastPromptShownAt;
    if (lastShown != null && clock.difference(lastShown) < minGapBetweenPrompts) {
      return null;
    }

    // 1. What's New (once per version when flagged).
    if (screen.hasWhatsNew &&
        screen.appVersion.isNotEmpty &&
        snapshot.lastSeenWhatsNewVersion != screen.appVersion) {
      return EngagementPromptKind.whatsNew;
    }

    // 2. Push Opt-In soft-ask (only when push is configured and user hasn't
    // already subscribed/denied/recently dismissed, after >= 1 meaningful action).
    if (screen.pushConfigured &&
        screen.pushStatus == 'default' &&
        snapshot.meaningfulActions >= 1) {
      final dismissedAt = snapshot.pushOptInDismissedAt;
      if (dismissedAt == null ||
          clock.difference(dismissedAt) >= pushOptInCooldown) {
        return EngagementPromptKind.pushOptIn;
      }
    }

    // 3. Celebratory Milestone (only once per key).
    final milestone = screen.pendingMilestoneKey;
    if (screen.milestonesEnabled &&
        milestone != null &&
        milestone.isNotEmpty &&
        !snapshot.celebratedMilestones.contains(milestone)) {
      return EngagementPromptKind.milestone;
    }

    // 4. 2-Hour Active-Usage Experience Review sheet.
    if (isExperienceReviewEligible(
      snapshot: snapshot,
      appVersion: screen.appVersion,
      enabled: screen.experiencePromptsEnabled,
      liveActiveSeconds: liveActiveSeconds,
      now: clock,
    )) {
      return EngagementPromptKind.experienceReview;
    }

    return null;
  }

  /// Pure eligibility check for the 2-hour experience rating prompt.
  bool isExperienceReviewEligible({
    required AppUsageSnapshot snapshot,
    required String appVersion,
    bool enabled = true,
    int? liveActiveSeconds,
    DateTime? now,
  }) {
    if (!enabled) return false;
    if (snapshot.reviewOptedOut) return false;

    final activeSeconds = liveActiveSeconds ?? snapshot.cumulativeActiveSeconds;
    if (activeSeconds < minReviewActiveSeconds) return false;
    if (snapshot.sessionCount < minReviewSessions) return false;
    if (snapshot.meaningfulActions < minReviewActions) return false;

    final clock = (now ?? DateTime.now()).toUtc();

    final frictionAt = snapshot.lastFrictionAt;
    if (frictionAt != null && clock.difference(frictionAt) < frictionGracePeriod) {
      return false;
    }

    final snoozedUntil = snapshot.reviewSnoozedUntil;
    if (snoozedUntil != null && clock.isBefore(snoozedUntil)) {
      return false;
    }

    final submittedAt = snapshot.reviewSubmittedAt;
    if (submittedAt != null &&
        clock.difference(submittedAt) < reviewPostSubmitCooldown) {
      return false;
    }
    if (appVersion.isNotEmpty &&
        snapshot.reviewSubmittedVersion == appVersion) {
      return false;
    }

    final dismissedAt = snapshot.reviewDismissedAt;
    if (dismissedAt != null) {
      if (clock.difference(dismissedAt) < reviewDismissCooldown) {
        return false;
      }
      if (appVersion.isNotEmpty &&
          snapshot.reviewDismissVersion == appVersion &&
          snapshot.reviewDismissCountForVersion >= maxDismissalsPerVersion) {
        return false;
      }
    }

    return true;
  }
}
