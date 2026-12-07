import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../engagement/app_experience_reviews_repository.dart';
import '../../engagement/app_usage_tracker.dart';
import '../../flutter-ui/flutter_ui.dart';
import '../brand/app_logo.dart';
import '../shell/app_compact_bottom_sheet.dart';

/// Contextual headline/subtitle tone variants for [AppExperienceReviewSheet].
enum AppReviewCopyVariant {
  afterTradeLog,
  after2hUsage,
  afterStreak,
  afterCommunityWin,
  manualHelp,
}

/// Result returned when [AppExperienceReviewSheet.show] completes.
@immutable
class AppExperienceReviewResult {
  const AppExperienceReviewResult({
    required this.submitted,
    this.rating,
    this.storeLaunched = false,
    this.snoozed = false,
    this.optedOut = false,
  });

  final bool submitted;
  final int? rating;
  final bool storeLaunched;
  final bool snoozed;
  final bool optedOut;
}

/// Callback signature used so widget tests can intercept persistence & store
/// prompt calls cleanly without hitting live Supabase or native channels.
typedef AppReviewSubmitCallback = Future<void> Function({
  required int rating,
  required List<String> tags,
  required String comment,
  required bool launchStore,
});

/// Compact floating Play Store / App Store experience review bottom sheet.
///
/// Policy compliance:
/// - **Zero review gating**: BOTH `Submit & Rate on Play Store / App Store` and
///   `Save privately` are shown with equal prominence for EVERY rating (`1★–5★`).
/// - **Zero incentives**: No rewards, plan credits, or unlocks are promised.
/// - **Zero silent clipboard writes**: Review text is copied only when the user
///   explicitly taps the `"Copy review text"` button on the confirmation step.
class AppExperienceReviewSheet extends StatefulWidget {
  const AppExperienceReviewSheet({
    super.key,
    this.usageSummaryBadge,
    this.variant = AppReviewCopyVariant.after2hUsage,
    this.triggerSource = ReviewTriggerSource.auto2h,
    this.initialRating,
    this.initialTags = const <String>[],
    this.initialComment = '',
    this.storeDisplayName,
    this.appVersion = '',
    this.activeMinutesAtPrompt = 120,
    this.onSubmit,
    this.onLaunchStore,
    this.onSnooze,
    this.onOptOut,
  });

  final String? usageSummaryBadge;
  final AppReviewCopyVariant variant;
  final ReviewTriggerSource triggerSource;
  final int? initialRating;
  final List<String> initialTags;
  final String initialComment;
  final String? storeDisplayName;
  final String appVersion;
  final int activeMinutesAtPrompt;
  final AppReviewSubmitCallback? onSubmit;
  final Future<bool> Function()? onLaunchStore;
  final VoidCallback? onSnooze;
  final VoidCallback? onOptOut;

  static Future<AppExperienceReviewResult?> show(
    BuildContext context, {
    String? usageSummaryBadge,
    AppReviewCopyVariant variant = AppReviewCopyVariant.after2hUsage,
    ReviewTriggerSource triggerSource = ReviewTriggerSource.auto2h,
    int? initialRating,
    List<String> initialTags = const <String>[],
    String initialComment = '',
    String? storeDisplayName,
    String? appVersion,
    int? activeMinutesAtPrompt,
    AppReviewSubmitCallback? onSubmit,
    Future<bool> Function()? onLaunchStore,
  }) async {
    final snapshot = AppUsageTracker.instance.snapshot;
    final resolvedBadge = usageSummaryBadge ??
        (snapshot.cumulativeActiveSeconds >= 60
            ? snapshot.summaryBadgeText
            : null);
    final resolvedMinutes =
        activeMinutesAtPrompt ?? (AppUsageTracker.instance.liveActiveSeconds ~/ 60);
    String resolvedVersion = appVersion ?? '';
    if (resolvedVersion.isEmpty) {
      final (ver, _) =
          await AppExperienceReviewsRepository.instance.resolveBuildIdentity();
      resolvedVersion = ver;
    }
    if (!context.mounted) return null;
    final result = await AppCompactBottomSheet.show<AppExperienceReviewResult>(
      context,
      barrierLabel: 'Close experience rating',
      builder: (sheetContext) => AppExperienceReviewSheet(
        usageSummaryBadge: resolvedBadge,
        variant: variant,
        triggerSource: triggerSource,
        initialRating: initialRating,
        initialTags: initialTags,
        initialComment: initialComment,
        storeDisplayName: storeDisplayName,
        appVersion: resolvedVersion,
        activeMinutesAtPrompt: resolvedMinutes,
        onSubmit: onSubmit,
        onLaunchStore: onLaunchStore,
      ),
    );
    if (result == null &&
        triggerSource == ReviewTriggerSource.auto2h &&
        resolvedVersion.isNotEmpty) {
      await AppUsageTracker.instance
          .markReviewDismissed(appVersion: resolvedVersion);
    }
    return result;
  }

  @override
  State<AppExperienceReviewSheet> createState() =>
      _AppExperienceReviewSheetState();
}

class _AppExperienceReviewSheetState extends State<AppExperienceReviewSheet> {
  static const List<String> _topicChips = <String>[
    'Journal',
    'Calculators',
    'Markets',
    'Community',
    'Messages',
    'AI Copilot',
    'Speed',
    'Notifications',
  ];

  late int _rating;
  late final Set<String> _selectedTags;
  late final TextEditingController _commentController;
  bool _submitting = false;
  bool _submitted = false;
  bool _copied = false;
  bool _storeLaunched = false;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _rating = (widget.initialRating ?? 0).clamp(0, 5);
    _selectedTags = <String>{...widget.initialTags};
    _commentController = TextEditingController(text: widget.initialComment);
  }

  @override
  void dispose() {
    _commentController.dispose();
    super.dispose();
  }

  (String title, String subtitle) get _copy => switch (widget.variant) {
    AppReviewCopyVariant.afterTradeLog => (
      'Clean execution logged',
      'How is AlphaJournal feeling on your desk so far?',
    ),
    AppReviewCopyVariant.afterStreak => (
      'Consistent trading streak',
      'You have been putting in real hours. Share a quick rating.',
    ),
    AppReviewCopyVariant.afterCommunityWin => (
      'Enjoying the community?',
      'Let us know how AlphaJournal supports your trading workflow.',
    ),
    AppReviewCopyVariant.manualHelp => (
      'Rate & review AlphaJournal',
      'Share honest feedback with our team or post a rating on the store.',
    ),
    AppReviewCopyVariant.after2hUsage => (
      'Enjoying AlphaJournal?',
      'You have spent 2+ hours on your desk. How has the experience been?',
    ),
  };

  String _moodLabel(int stars) => switch (stars) {
    1 => 'Needs work',
    2 => 'Rough in spots',
    3 => 'Solid start',
    4 => 'Really helpful',
    5 => 'Loving it',
    _ => 'Tap a star to rate',
  };

  String get _storeName =>
      widget.storeDisplayName ??
      AppExperienceReviewsRepository.instance.storeDisplayName;

  Future<void> _handleSubmit({required bool launchStore}) async {
    if (_submitting || _rating < 1 || _rating > 5) return;
    setState(() {
      _submitting = true;
      _errorText = null;
    });
    final tags = _selectedTags.toList(growable: false);
    final comment = _commentController.text.trim();
    bool launched = false;
    try {
      if (widget.onSubmit != null) {
        await widget.onSubmit!(
          rating: _rating,
          tags: tags,
          comment: comment,
          launchStore: launchStore,
        );
        if (launchStore && widget.onLaunchStore != null) {
          launched = await widget.onLaunchStore!();
        } else {
          launched = launchStore;
        }
      } else {
        if (launchStore) {
          launched = await (widget.onLaunchStore ??
              () => AppExperienceReviewsRepository.instance.launchStoreRating())();
        }
        await AppExperienceReviewsRepository.instance.submitReview(
          rating: _rating,
          tags: tags,
          comment: comment,
          activeMinutesAtPrompt: widget.activeMinutesAtPrompt,
          storePromptLaunched: launched,
          triggerSource: widget.triggerSource,
        );
      }
      if (widget.appVersion.isNotEmpty) {
        await AppUsageTracker.instance
            .markReviewSubmitted(appVersion: widget.appVersion);
      }
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _submitted = true;
        _storeLaunched = launched;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _errorText = 'Could not save right now. You can retry anytime.';
      });
    }
  }

  Future<void> _handleSnooze() async {
    if (widget.onSnooze != null) {
      widget.onSnooze!();
    } else {
      await AppUsageTracker.instance.markReviewSnoozed();
    }
    if (!mounted) return;
    Navigator.of(context).pop(
      const AppExperienceReviewResult(submitted: false, snoozed: true),
    );
  }

  Future<void> _handleOptOut() async {
    if (widget.onOptOut != null) {
      widget.onOptOut!();
    } else {
      await AppUsageTracker.instance.markReviewOptedOut();
    }
    if (!mounted) return;
    Navigator.of(context).pop(
      const AppExperienceReviewResult(submitted: false, optedOut: true),
    );
  }

  Future<void> _copyCommentExplicitly() async {
    final text = _commentController.text.trim();
    if (text.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    setState(() => _copied = true);
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.ui;
    final colors = theme.colors;
    final bool reducedMotion = MediaQuery.disableAnimationsOf(context);
    final (title, subtitle) = _copy;

    return AppCompactBottomSheet(
      tone: _submitted
          ? AppCompactSheetTone.bullish
          : (_rating > 0
                ? AppCompactSheetTone.primary
                : AppCompactSheetTone.neutral),
      semanticLabel: 'AlphaJournal experience review',
      leading: Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          color: colors.surfaceMuted,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: colors.border),
        ),
        alignment: Alignment.center,
        child: const AppLogoMark(size: 20),
      ),
      title: _submitted ? 'Thank you for rating!' : title,
      subtitle: _submitted
          ? 'Your feedback helps make AlphaJournal better for every trader.'
          : subtitle,
      child: _submitted
          ? _buildThankYou(context, colors, theme.spacing)
          : _buildForm(
              context,
              colors,
              theme.spacing,
              reducedMotion,
            ),
    );
  }

  Widget _buildForm(
    BuildContext context,
    UiColors colors,
    UiSpacing spacing,
    bool reducedMotion,
  ) {
    final textStyles = context.uiText;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.usageSummaryBadge != null &&
            widget.usageSummaryBadge!.isNotEmpty) ...[
          Align(
            alignment: Alignment.centerLeft,
            child: UiBadge(
              label: widget.usageSummaryBadge!,
              icon: Icons.schedule_rounded,
              intent: UiIntent.primary,
              variant: UiBadgeVariant.soft,
              size: UiSize.xs,
            ),
          ),
          UiGap.v(spacing.md),
        ] else
          UiGap.v(spacing.xs),

        // Interactive 5-star row with >= 48x48dp touch targets.
        Semantics(
          label: 'Star rating',
          value: _rating == 0 ? 'Not selected' : '$_rating out of 5 stars',
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: List<Widget>.generate(5, (index) {
              final starValue = index + 1;
              final filled = starValue <= _rating;
              return Semantics(
                button: true,
                selected: filled,
                label: 'Rate $starValue out of 5 stars',
                child: InkWell(
                  key: ValueKey<String>('review-star-$starValue'),
                  borderRadius: BorderRadius.circular(999),
                  onTap: _submitting
                      ? null
                      : () {
                          HapticFeedback.selectionClick();
                          setState(() => _rating = starValue);
                        },
                  child: SizedBox(
                    width: 48,
                    height: 48,
                    child: AnimatedScale(
                      duration: reducedMotion
                          ? Duration.zero
                          : const Duration(milliseconds: 160),
                      scale: filled ? 1.12 : 1.0,
                      curve: Curves.easeOutBack,
                      child: Icon(
                        filled ? Icons.star_rounded : Icons.star_outline_rounded,
                        size: 34,
                        color: filled ? colors.warning : colors.foregroundSubtle,
                      ),
                    ),
                  ),
                ),
              );
            }),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          _moodLabel(_rating),
          textAlign: TextAlign.center,
          style: textStyles.caption.copyWith(
            color: _rating > 0 ? colors.foreground : colors.foregroundMuted,
            fontWeight: _rating > 0 ? FontWeight.w600 : FontWeight.w400,
          ),
        ),

        // Smooth expansion once any star (1★..5★) is selected.
        AnimatedSize(
          duration: reducedMotion
              ? Duration.zero
              : const Duration(milliseconds: 240),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: _rating == 0
              ? const SizedBox.shrink()
              : Padding(
                  padding: EdgeInsets.only(top: context.sp(spacing.md)),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'What stood out? (optional)',
                        style: textStyles.caption.copyWith(
                          color: colors.foregroundMuted,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      UiGap.v(spacing.xs),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: _topicChips.map((chip) {
                          final selected = _selectedTags.contains(chip);
                          return UiBadge(
                            label: chip,
                            size: UiSize.sm,
                            intent:
                                selected ? UiIntent.primary : UiIntent.neutral,
                            variant: selected
                                ? UiBadgeVariant.solid
                                : UiBadgeVariant.outline,
                            onTap: _submitting
                                ? null
                                : () {
                                    setState(() {
                                      if (selected) {
                                        _selectedTags.remove(chip);
                                      } else if (_selectedTags.length < 8) {
                                        _selectedTags.add(chip);
                                      }
                                    });
                                  },
                          );
                        }).toList(growable: false),
                      ),
                      UiGap.v(spacing.md),
                      UiTextarea(
                        controller: _commentController,
                        hintText:
                            'Share what works well or what we should improve…',
                        rows: 3,
                        maxRows: 5,
                        maxLength: 500,
                        showCounter: true,
                        enabled: !_submitting,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Never include passwords, broker tokens, or account numbers. Your note is never copied automatically.',
                        style: textStyles.caption.copyWith(
                          fontSize: context.fs(11),
                          color: colors.foregroundSubtle,
                        ),
                      ),
                      if (_errorText != null) ...[
                        UiGap.v(spacing.xs),
                        Text(
                          _errorText!,
                          style: textStyles.caption.copyWith(
                            color: colors.bearish,
                          ),
                        ),
                      ],
                      UiGap.v(spacing.md),
                      // Strictly EQUAL access to Play Store / App Store rating
                      // for EVERY rating 1★–5★ (zero review gating).
                      UiButton(
                        key: const ValueKey<String>('review-submit-store'),
                        label: 'Submit & Rate on $_storeName',
                        leadingIcon: Icons.open_in_new_rounded,
                        variant: UiVariant.primary,
                        expand: true,
                        loading: _submitting,
                        onPressed: _submitting
                            ? null
                            : () => _handleSubmit(launchStore: true),
                      ),
                      UiGap.v(spacing.xs),
                      UiButton(
                        key: const ValueKey<String>('review-save-private'),
                        label: 'Save feedback privately',
                        variant: UiVariant.outline,
                        expand: true,
                        onPressed: _submitting
                            ? null
                            : () => _handleSubmit(launchStore: false),
                      ),
                    ],
                  ),
                ),
        ),

        if (widget.triggerSource != ReviewTriggerSource.manualHelp) ...[
          UiGap.v(spacing.sm),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            children: [
              UiButton(
                key: const ValueKey<String>('review-remind-later'),
                label: 'Remind me later',
                variant: UiVariant.ghost,
                size: UiSize.sm,
                onPressed: _submitting ? null : _handleSnooze,
              ),
              UiButton(
                key: const ValueKey<String>('review-opt-out'),
                label: 'Don’t ask again',
                variant: UiVariant.ghost,
                size: UiSize.sm,
                onPressed: _submitting ? null : _handleOptOut,
              ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _buildThankYou(
    BuildContext context,
    UiColors colors,
    UiSpacing spacing,
  ) {
    final textStyles = context.uiText;
    final hasComment = _commentController.text.trim().isNotEmpty;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        UiGap.v(spacing.xs),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: List<Widget>.generate(
            5,
            (i) => Icon(
              i < _rating ? Icons.star_rounded : Icons.star_outline_rounded,
              color: i < _rating ? colors.warning : colors.foregroundSubtle,
              size: 26,
            ),
          ),
        ),
        UiGap.v(spacing.sm),
        Text(
          _storeLaunched
              ? 'Saved your $_rating★ review and opened $_storeName.'
              : 'Your $_rating★ review has been saved with the AlphaJournal team.',
          textAlign: TextAlign.center,
          style: textStyles.body.copyWith(color: colors.foregroundMuted),
        ),
        if (!_storeLaunched) ...[
          UiGap.v(spacing.md),
          UiButton(
            label: 'Also rate on $_storeName',
            leadingIcon: Icons.open_in_new_rounded,
            variant: UiVariant.outline,
            expand: true,
            onPressed: () async {
              final opened = await (widget.onLaunchStore ??
                  () => AppExperienceReviewsRepository.instance
                      .launchStoreRating())();
              if (mounted && opened) {
                setState(() => _storeLaunched = true);
              }
            },
          ),
        ],
        if (hasComment) ...[
          UiGap.v(spacing.xs),
          UiButton(
            key: const ValueKey<String>('review-copy-text'),
            label: _copied ? 'Review text copied' : 'Copy review text',
            leadingIcon: _copied ? Icons.check_rounded : Icons.copy_rounded,
            variant: UiVariant.ghost,
            expand: true,
            onPressed: _copyCommentExplicitly,
          ),
        ],
        UiGap.v(spacing.sm),
        UiButton(
          label: 'Done',
          variant: UiVariant.primary,
          expand: true,
          onPressed: () => Navigator.of(context).pop(
            AppExperienceReviewResult(
              submitted: true,
              rating: _rating,
              storeLaunched: _storeLaunched,
            ),
          ),
        ),
      ],
    );
  }
}

/// Compact milestone celebration sheet (journal streak, follower milestone, etc.).
class AppMilestoneSheet extends StatelessWidget {
  const AppMilestoneSheet({
    super.key,
    required this.headline,
    required this.body,
    required this.badgeLabel,
    this.icon = Icons.emoji_events_rounded,
    this.primaryLabel = 'Keep going',
    this.secondaryLabel,
    this.onPrimary,
    this.onSecondary,
  });

  final String headline;
  final String body;
  final String badgeLabel;
  final IconData icon;
  final String primaryLabel;
  final String? secondaryLabel;
  final VoidCallback? onPrimary;
  final VoidCallback? onSecondary;

  static Future<void> show(
    BuildContext context, {
    required String headline,
    required String body,
    required String badgeLabel,
    IconData icon = Icons.emoji_events_rounded,
    String primaryLabel = 'Keep going',
    String? secondaryLabel,
    VoidCallback? onPrimary,
    VoidCallback? onSecondary,
  }) {
    return AppCompactBottomSheet.show<void>(
      context,
      builder: (_) => AppMilestoneSheet(
        headline: headline,
        body: body,
        badgeLabel: badgeLabel,
        icon: icon,
        primaryLabel: primaryLabel,
        secondaryLabel: secondaryLabel,
        onPrimary: onPrimary,
        onSecondary: onSecondary,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.ui.colors;
    final spacing = context.ui.spacing;
    return AppCompactBottomSheet(
      tone: AppCompactSheetTone.bullish,
      leading: Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          color: colors.bullish.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Icon(icon, color: colors.bullish, size: 20),
      ),
      title: headline,
      subtitle: badgeLabel,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          UiGap.v(spacing.xs),
          Text(
            body,
            style: context.uiText.body.copyWith(color: colors.foregroundMuted),
          ),
          UiGap.v(spacing.lg),
          UiButton(
            label: primaryLabel,
            variant: UiVariant.primary,
            expand: true,
            onPressed: () {
              Navigator.of(context).maybePop();
              onPrimary?.call();
            },
          ),
          if (secondaryLabel != null) ...[
            UiGap.v(spacing.xs),
            UiButton(
              label: secondaryLabel!,
              variant: UiVariant.outline,
              expand: true,
              onPressed: () {
                Navigator.of(context).maybePop();
                onSecondary?.call();
              },
            ),
          ],
        ],
      ),
    );
  }
}

/// Value-first soft-ask sheet presented before invoking the OS notification
/// permission prompt.
class AppPushOptInSheet extends StatefulWidget {
  const AppPushOptInSheet({
    super.key,
    required this.onEnable,
    this.onNotNow,
    this.isNative = false,
  });

  final Future<void> Function() onEnable;
  final VoidCallback? onNotNow;
  final bool isNative;

  static Future<bool?> show(
    BuildContext context, {
    required Future<void> Function() onEnable,
    VoidCallback? onNotNow,
    bool isNative = false,
  }) {
    return AppCompactBottomSheet.show<bool>(
      context,
      builder: (_) => AppPushOptInSheet(
        onEnable: onEnable,
        onNotNow: onNotNow,
        isNative: isNative,
      ),
    );
  }

  @override
  State<AppPushOptInSheet> createState() => _AppPushOptInSheetState();
}

class _AppPushOptInSheetState extends State<AppPushOptInSheet> {
  bool _busy = false;
  String? _error;

  @override
  Widget build(BuildContext context) {
    final colors = context.ui.colors;
    final spacing = context.ui.spacing;
    final perks = const <(IconData, String)>[
      (Icons.notifications_active_outlined, 'Instant alerts when followed traders post or go live'),
      (Icons.trending_up_rounded, 'Triggered watchlist price alerts & market updates'),
      (Icons.lock_outline_rounded, 'Private E2EE message alerts (never previews message text)'),
    ];
    return AppCompactBottomSheet(
      tone: AppCompactSheetTone.primary,
      leading: Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          color: colors.primary.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Icon(
          Icons.notifications_active_rounded,
          color: colors.primary,
          size: 20,
        ),
      ),
      title: widget.isNative
          ? 'Turn on mobile notifications'
          : 'Turn on desktop & web alerts',
      subtitle: 'Stay ahead without staring at charts all day.',
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          UiGap.v(spacing.xs),
          for (final (icon, text) in perks)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(icon, size: 18, color: colors.primary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      text,
                      style: context.uiText.body.copyWith(
                        fontSize: context.fs(13.5),
                        color: colors.foreground,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (_error != null) ...[
            UiGap.v(spacing.xs),
            Text(
              _error!,
              style: context.uiText.caption.copyWith(color: colors.bearish),
            ),
          ],
          UiGap.v(spacing.md),
          UiButton(
            label: 'Turn on notifications',
            variant: UiVariant.primary,
            expand: true,
            loading: _busy,
            onPressed: _busy
                ? null
                : () async {
                    setState(() {
                      _busy = true;
                      _error = null;
                    });
                    try {
                      await widget.onEnable();
                      if (!context.mounted) return;
                      Navigator.of(context).pop(true);
                    } catch (err) {
                      if (!mounted) return;
                      setState(() {
                        _busy = false;
                        _error = err.toString().replaceFirst('Bad state: ', '');
                      });
                    }
                  },
          ),
          UiGap.v(spacing.xs),
          UiButton(
            label: 'Not now',
            variant: UiVariant.ghost,
            expand: true,
            onPressed: _busy
                ? null
                : () {
                    widget.onNotNow?.call();
                    Navigator.of(context).pop(false);
                  },
          ),
        ],
      ),
    );
  }
}

/// Compact security notice sheet triggered from security push alerts.
class AppSecurityCheckSheet extends StatelessWidget {
  const AppSecurityCheckSheet({
    super.key,
    required this.title,
    required this.body,
    required this.onReviewSecurity,
  });

  final String title;
  final String body;
  final VoidCallback onReviewSecurity;

  static Future<void> show(
    BuildContext context, {
    required String title,
    required String body,
    required VoidCallback onReviewSecurity,
  }) {
    return AppCompactBottomSheet.show<void>(
      context,
      builder: (_) => AppSecurityCheckSheet(
        title: title,
        body: body,
        onReviewSecurity: onReviewSecurity,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.ui.colors;
    final spacing = context.ui.spacing;
    return AppCompactBottomSheet(
      tone: AppCompactSheetTone.bearish,
      leading: Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          color: colors.bearish.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Icon(Icons.shield_outlined, color: colors.bearish, size: 20),
      ),
      title: title,
      subtitle: 'Account security',
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            body,
            style: context.uiText.body.copyWith(color: colors.foregroundMuted),
          ),
          UiGap.v(spacing.lg),
          UiButton(
            label: 'Open Security Settings',
            variant: UiVariant.primary,
            intent: UiIntent.bearish,
            expand: true,
            onPressed: () {
              Navigator.of(context).maybePop();
              onReviewSecurity();
            },
          ),
          UiGap.v(spacing.xs),
          UiButton(
            label: 'This was me',
            variant: UiVariant.outline,
            expand: true,
            onPressed: () => Navigator.of(context).maybePop(),
          ),
        ],
      ),
    );
  }
}

/// Compact What's New release highlight sheet (shown at most once per version).
class AppWhatsNewSheet extends StatelessWidget {
  const AppWhatsNewSheet({
    super.key,
    required this.version,
    required this.highlights,
    this.onReadReleaseNotes,
  });

  final String version;
  final List<String> highlights;
  final VoidCallback? onReadReleaseNotes;

  static Future<void> show(
    BuildContext context, {
    required String version,
    required List<String> highlights,
    VoidCallback? onReadReleaseNotes,
  }) {
    return AppCompactBottomSheet.show<void>(
      context,
      builder: (_) => AppWhatsNewSheet(
        version: version,
        highlights: highlights,
        onReadReleaseNotes: onReadReleaseNotes,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.ui.colors;
    final spacing = context.ui.spacing;
    return AppCompactBottomSheet(
      tone: AppCompactSheetTone.info,
      leading: Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          color: colors.info.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Icon(Icons.auto_awesome_rounded, color: colors.info, size: 20),
      ),
      title: 'What’s new in AlphaJournal',
      subtitle: 'Version $version',
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final item in highlights)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.check_circle_outline_rounded,
                      size: 16, color: colors.bullish),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(item, style: context.uiText.body),
                  ),
                ],
              ),
            ),
          UiGap.v(spacing.md),
          UiButton(
            label: 'Got it',
            variant: UiVariant.primary,
            expand: true,
            onPressed: () => Navigator.of(context).maybePop(),
          ),
          if (onReadReleaseNotes != null) ...[
            UiGap.v(spacing.xs),
            UiButton(
              label: 'Full release notes',
              variant: UiVariant.ghost,
              expand: true,
              onPressed: () {
                Navigator.of(context).maybePop();
                onReadReleaseNotes!();
              },
            ),
          ],
        ],
      ),
    );
  }
}

/// Compact evening follower digest recap sheet.
class AppEveningDigestSheet extends StatelessWidget {
  const AppEveningDigestSheet({
    super.key,
    required this.items,
    required this.onOpenFeed,
  });

  final List<({String title, String subtitle})> items;
  final VoidCallback onOpenFeed;

  static Future<void> show(
    BuildContext context, {
    required List<({String title, String subtitle})> items,
    required VoidCallback onOpenFeed,
  }) {
    return AppCompactBottomSheet.show<void>(
      context,
      builder: (_) => AppEveningDigestSheet(
        items: items,
        onOpenFeed: onOpenFeed,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.ui.colors;
    final spacing = context.ui.spacing;
    return AppCompactBottomSheet(
      tone: AppCompactSheetTone.primary,
      leading: Icon(Icons.nights_stay_outlined, color: colors.primary),
      title: 'Evening Trader Digest',
      subtitle: '${items.length} highlights from traders you follow',
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (items.isEmpty)
            Text(
              'All caught up for today. Check back tomorrow after market close.',
              style: context.uiText.body.copyWith(color: colors.foregroundMuted),
            )
          else
            for (final item in items.take(5))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(item.title, style: context.uiText.bodyStrong),
                    const SizedBox(height: 2),
                    Text(
                      item.subtitle,
                      style: context.uiText.caption
                          .copyWith(color: colors.foregroundMuted),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
          UiGap.v(spacing.md),
          UiButton(
            label: 'Open Following Feed',
            variant: UiVariant.primary,
            expand: true,
            onPressed: () {
              Navigator.of(context).maybePop();
              onOpenFeed();
            },
          ),
        ],
      ),
    );
  }
}
