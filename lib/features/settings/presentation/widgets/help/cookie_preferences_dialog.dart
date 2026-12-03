import 'package:flutter/material.dart';

import 'package:alphajournal/core/app-ui/app_ui.dart';
// ignore: unnecessary_import
import 'package:alphajournal/core/flutter-ui/flutter_ui.dart';
import 'package:alphajournal/core/privacy/consent_preferences.dart';
import 'package:alphajournal/features/affiliate_program/data/affiliate_attribution.dart';
import 'package:alphajournal/features/settings/data/cookie_notice_content.dart';

import 'floating_bottom_drawer.dart';
import 'publication_reader.dart';

enum _Purpose {
  essential(Icons.lock_outline_rounded),
  analytics(Icons.insights_rounded),
  advertising(Icons.campaign_outlined),
  personalizedAds(Icons.tune_rounded),
  affiliate(Icons.link_rounded);

  const _Purpose(this.icon);
  final IconData icon;

  bool allowed(ConsentPreferences prefs) => switch (this) {
    _Purpose.essential => true,
    _Purpose.analytics => prefs.analytics,
    _Purpose.advertising => prefs.advertising,
    _Purpose.personalizedAds => prefs.personalizedAds,
    _Purpose.affiliate => prefs.affiliate,
  };
}

class CookiePreferencesDialog extends StatefulWidget {
  const CookiePreferencesDialog({
    super.key,
    required this.controller,
    this.manage = false,
  });
  final ConsentController controller;
  final bool manage;

  static Future<void> show(
    BuildContext context, {
    bool manage = true,
    ConsentController? controller,
  }) async {
    final consent = controller ?? ConsentController.instance;
    await consent.initialize();
    await consent.refresh();
    if (!context.mounted) return;
    await showFloatingBottomDrawer<void>(
      context,
      maxWidth: 1160,
      blurBackdrop: true,
      barrierLabel: 'Dismiss privacy choices',
      builder: (_) =>
          CookiePreferencesDialog(controller: consent, manage: manage),
    );
  }

  @override
  State<CookiePreferencesDialog> createState() =>
      _CookiePreferencesDialogState();
}

class _CookiePreferencesDialogState extends State<CookiePreferencesDialog> {
  late final Future<CookieNoticeContent> _content = CookieNoticeContent.load();
  late Set<_Purpose>? _draft = widget.manage ? _savedChoices() : null;
  Set<_Purpose> _savedChoices() => {
    for (final purpose in _Purpose.values)
      if (purpose.allowed(widget.controller.value)) purpose,
  };

  Future<void> _save(Set<_Purpose> selected) async {
    final saved = await widget.controller.save(
      ConsentPreferences(
        analytics: selected.contains(_Purpose.analytics),
        advertising: selected.contains(_Purpose.advertising),
        personalizedAds: selected.contains(_Purpose.personalizedAds),
        affiliate: selected.contains(_Purpose.affiliate),
      ),
    );
    if (saved && mounted && ModalRoute.of(context)?.isCurrent == true) {
      Navigator.of(context).pop();
    }
  }

  void _toggle(_Purpose purpose, bool enabled) => setState(() {
    if (enabled) {
      _draft!.add(purpose);
    } else {
      _draft!.remove(purpose);
      if (purpose == _Purpose.advertising) {
        _draft!.remove(_Purpose.personalizedAds);
      }
    }
  });

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _content,
    builder: (context, snapshot) {
      final copy = snapshot.data;
      if (copy == null) {
        return FloatingBottomDrawerShell(
          key: const ValueKey<String>('cookie-preferences-floating-drawer'),
          title: 'Cookie preferences',
          content: snapshot.hasError
              ? UiButton(
                  label: 'Continue with current choices',
                  onPressed: () => Navigator.of(context).pop(),
                )
              : UiSkeleton.text(lines: 3),
        );
      }
      return ListenableBuilder(
        listenable: widget.controller,
        builder: (context, _) => _notice(context, copy),
      );
    },
  );

  Widget _notice(BuildContext context, CookieNoticeContent copy) {
    final theme = context.ui;
    final busy = widget.controller.saving;
    final managing = _draft != null;
    final selected = _draft ?? _savedChoices();
    final int activeOptionalCount = _Purpose.values
        .where((p) => p != _Purpose.essential && selected.contains(p))
        .length;

    return FloatingBottomDrawerShell(
      key: const ValueKey<String>('cookie-preferences-floating-drawer'),
      leading: managing
          ? UiIconButton(
              icon: Icons.arrow_back_rounded,
              tooltip: copy['back'],
              onPressed: busy ? null : () => setState(() => _draft = null),
            )
          : AppLogoMark(size: theme.sizes.iconXl, rounded: true),
      title: copy[managing ? 'manageTitle' : 'summaryTitle'],
      description:
          copy[managing
              ? 'manageIntro'
              : widget.controller.needsChoice
              ? 'firstVisit'
              : 'returnVisit'],
      content: LayoutBuilder(
        builder: (BuildContext ctx, BoxConstraints constraints) {
          final bool enlargedText =
              MediaQuery.textScalerOf(ctx).scale(14.0) > 17.0;
          final bool wideLayout = constraints.maxWidth >= 780 && !enlargedText;

          Widget buildTile(_Purpose purpose, {bool isHero = false}) =>
              _PurposeTileCard(
                purpose: purpose,
                copy: copy,
                selected: selected.contains(purpose),
                advertising: selected.contains(_Purpose.advertising),
                managing: managing,
                isHero: isHero,
                onChanged: busy ? null : (value) => _toggle(purpose, value),
              );

          final Widget summaryPanel = _PrivacySummaryPanel(
            key: const ValueKey<String>('cookie-policy-notice-card'),
            copy: copy,
            managing: managing,
            busy: busy,
            wideLayout: wideLayout,
            activeOptionalCount: activeOptionalCount,
            onOpenPolicy: () => PublicationReader.open(ctx, 'cookies'),
          );

          final Widget? errorBlock = widget.controller.error == null
              ? null
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    UiGap.v(theme.spacing.md),
                    UiCallout(
                      title: copy['error'],
                      message: widget.controller.error!,
                      intent: UiIntent.warning,
                    ),
                    UiButton(
                      label: copy['continue'],
                      variant: UiVariant.ghost,
                      onPressed: busy ? null : () => Navigator.of(ctx).pop(),
                    ),
                  ],
                );

          if (wideLayout) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Expanded(
                        key: const ValueKey<String>(
                          'cookie-preferences-left-grid',
                        ),
                        flex: 7,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            buildTile(_Purpose.essential, isHero: true),
                            UiGap.v(theme.spacing.sm),
                            IntrinsicHeight(
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: <Widget>[
                                  Expanded(
                                    child: buildTile(_Purpose.analytics),
                                  ),
                                  UiGap.h(theme.spacing.sm),
                                  Expanded(
                                    child: buildTile(_Purpose.advertising),
                                  ),
                                ],
                              ),
                            ),
                            UiGap.v(theme.spacing.sm),
                            IntrinsicHeight(
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: <Widget>[
                                  Expanded(
                                    child: buildTile(_Purpose.personalizedAds),
                                  ),
                                  UiGap.h(theme.spacing.sm),
                                  Expanded(
                                    child: buildTile(_Purpose.affiliate),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      UiGap.h(theme.spacing.md),
                      Expanded(flex: 4, child: summaryPanel),
                    ],
                  ),
                ),
                ?errorBlock,
              ],
            );
          }

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              buildTile(_Purpose.essential, isHero: true),
              UiGap.v(theme.spacing.sm),
              for (final purpose in _Purpose.values.where(
                (p) => p != _Purpose.essential,
              )) ...<Widget>[
                buildTile(purpose),
                UiGap.v(theme.spacing.xs),
              ],
              UiGap.v(theme.spacing.xs),
              summaryPanel,
              ?errorBlock,
            ],
          );
        },
      ),
      footer: _CookieActions(
        copy: copy,
        managing: managing,
        busy: busy,
        onReject: () => _save({}),
        onAccept: () => _save(_Purpose.values.toSet()),
        onManageOrSave: () {
          if (managing) {
            _save(selected);
          } else {
            setState(() => _draft = _savedChoices());
          }
        },
      ),
    );
  }
}

/// Sculpted interactive purpose card with a framed icon badge, active accent
/// outline, and clean switch or status badge hierarchy.
class _PurposeTileCard extends StatelessWidget {
  const _PurposeTileCard({
    required this.purpose,
    required this.copy,
    required this.selected,
    required this.advertising,
    required this.managing,
    required this.onChanged,
    this.isHero = false,
  });

  final _Purpose purpose;
  final CookieNoticeContent copy;
  final bool selected;
  final bool advertising;
  final bool managing;
  final bool isHero;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final UiTheme theme = context.ui;
    final UiColors colors = theme.colors;
    final bool isDark = theme.brightness == Brightness.dark;
    final bool reduceMotion = MediaQuery.disableAnimationsOf(context);
    final Map<String, String> fields = copy.purposes[purpose.name]!;
    final bool essential = purpose == _Purpose.essential;
    final bool dependsOnAds = purpose == _Purpose.personalizedAds && !advertising;
    final String description = managing && dependsOnAds
        ? fields['requiresAdvertising']!
        : fields['description']!.replaceAll(
            '{days}',
            AffiliateAttribution.lifetime.inDays.toString(),
          );

    final Color tileBg = isHero
        ? colors.surfaceMuted.withValues(alpha: isDark ? 0.65 : 0.85)
        : colors.surfaceMuted.withValues(alpha: isDark ? 0.42 : 0.65);
    final Color borderColor = selected
        ? colors.primary.withValues(
            alpha: isHero ? (isDark ? 0.36 : 0.28) : (isDark ? 0.54 : 0.42),
          )
        : colors.border.withValues(alpha: isDark ? 0.72 : 0.88);

    final Widget iconEmblem = Container(
      width: context.sz(34),
      height: context.sz(34),
      decoration: BoxDecoration(
        color: selected
            ? colors.primary.withValues(alpha: isDark ? 0.16 : 0.11)
            : colors.surface,
        borderRadius: context.radius(theme.radii.md),
        border: Border.all(
          color: selected
              ? colors.primary.withValues(alpha: isDark ? 0.40 : 0.28)
              : colors.border.withValues(alpha: 0.8),
          width: theme.borders.hairline,
        ),
      ),
      child: Icon(
        purpose.icon,
        size: context.sz(17),
        color: dependsOnAds && managing
            ? colors.foregroundSubtle
            : (selected ? colors.primary : colors.foregroundMuted),
      ),
    );

    return AnimatedContainer(
      duration: reduceMotion ? Duration.zero : theme.motion.fast,
      curve: Curves.easeOutCubic,
      padding: EdgeInsets.symmetric(
        horizontal: context.sp(theme.spacing.md),
        vertical: context.sp(isHero ? theme.spacing.sm + 4 : theme.spacing.sm + 2),
      ),
      decoration: BoxDecoration(
        color: tileBg,
        borderRadius: BorderRadius.circular(context.sz(16)),
        border: Border.all(
          color: borderColor,
          width: selected && !isHero ? 1.15 : theme.borders.hairline,
        ),
      ),
      child: managing && !essential
          ? UiSwitch(
              label: fields['title'],
              description: description,
              leading: iconEmblem,
              enabled: onChanged != null && !dependsOnAds,
              value: selected,
              onChanged: onChanged,
            )
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                iconEmblem,
                SizedBox(width: context.sp(theme.spacing.sm) + 2),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: context.sp(theme.spacing.xs),
                        runSpacing: context.sp(theme.spacing.xxs),
                        children: <Widget>[
                          Text(
                            fields['title']!,
                            style: context.uiText.subheading.copyWith(
                              fontSize: context.fs(14.0),
                              fontWeight: FontWeight.w700,
                              color: colors.foreground,
                            ),
                          ),
                          UiBadge(
                            label:
                                copy[essential
                                    ? 'alwaysOn'
                                    : selected
                                    ? 'on'
                                    : 'off'],
                            variant: selected
                                ? UiBadgeVariant.soft
                                : UiBadgeVariant.outline,
                            intent: selected
                                ? UiIntent.primary
                                : UiIntent.neutral,
                            showDot: selected,
                          ),
                        ],
                      ),
                      SizedBox(height: context.sp(theme.spacing.xxs) + 1),
                      Text(
                        description,
                        style: context.uiText.caption.copyWith(
                          color: colors.foregroundMuted,
                          height: 1.42,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
    );
  }
}

/// Editorial privacy summary & commitments panel that stretches to match the
/// exact vertical height of the left purpose grid on wide screens.
class _PrivacySummaryPanel extends StatelessWidget {
  const _PrivacySummaryPanel({
    super.key,
    required this.copy,
    required this.managing,
    required this.busy,
    required this.wideLayout,
    required this.activeOptionalCount,
    required this.onOpenPolicy,
  });

  final CookieNoticeContent copy;
  final bool managing;
  final bool busy;
  final bool wideLayout;
  final int activeOptionalCount;
  final VoidCallback onOpenPolicy;

  @override
  Widget build(BuildContext context) {
    final UiTheme theme = context.ui;
    final UiColors colors = theme.colors;
    final bool isDark = theme.brightness == Brightness.dark;
    final int activeTotal = 1 + activeOptionalCount;
    final double ratio = activeTotal / _Purpose.values.length;
    final String postureLabel = switch (activeOptionalCount) {
      0 => 'Strict · Essential only',
      4 => 'Full experience enabled',
      _ => 'Custom · $activeOptionalCount optional active',
    };

    return Container(
      padding: EdgeInsets.all(context.sp(theme.spacing.md) + 2),
      decoration: BoxDecoration(
        color: colors.surfaceMuted.withValues(alpha: isDark ? 0.48 : 0.72),
        borderRadius: BorderRadius.circular(context.sz(16)),
        border: Border.all(
          color: colors.borderStrong.withValues(alpha: isDark ? 0.55 : 0.75),
          width: theme.borders.hairline,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: wideLayout ? MainAxisSize.max : MainAxisSize.min,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: context.sz(36),
                height: context.sz(36),
                decoration: BoxDecoration(
                  color: colors.primary.withValues(alpha: isDark ? 0.16 : 0.10),
                  borderRadius: context.radius(theme.radii.md),
                  border: Border.all(
                    color: colors.primary.withValues(
                      alpha: isDark ? 0.36 : 0.25,
                    ),
                    width: theme.borders.hairline,
                  ),
                ),
                child: Icon(
                  Icons.shield_outlined,
                  size: context.sz(18),
                  color: colors.primary,
                ),
              ),
              SizedBox(width: context.sp(theme.spacing.sm)),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      'Privacy summary',
                      style: context.uiText.subheading.copyWith(
                        fontSize: context.fs(14.5),
                        fontWeight: FontWeight.w700,
                        color: colors.foreground,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      postureLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.uiText.caption.copyWith(
                        fontSize: context.fs(11.5),
                        color: colors.foregroundSubtle,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          SizedBox(height: context.sp(theme.spacing.md)),
          // Live consent coverage meter
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 2,
            children: <Widget>[
              Text(
                'Active categories',
                style: context.uiText.caption.copyWith(
                  fontSize: context.fs(11.2),
                  fontWeight: FontWeight.w600,
                  color: colors.foregroundMuted,
                ),
              ),
              Text(
                '$activeTotal of ${_Purpose.values.length}',
                style: context.uiText.caption.copyWith(
                  fontSize: context.fs(11.2),
                  fontWeight: FontWeight.w700,
                  color: colors.foreground,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(99),
            child: Container(
              height: 5,
              color: colors.border.withValues(alpha: isDark ? 0.65 : 0.8),
              alignment: Alignment.centerLeft,
              child: FractionallySizedBox(
                widthFactor: ratio.clamp(0.15, 1.0),
                child: Container(
                  decoration: BoxDecoration(
                    color: colors.primary,
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
              ),
            ),
          ),
          if (wideLayout) ...<Widget>[
            SizedBox(height: context.sp(theme.spacing.md)),
            const _TrustCommitmentRow(
              icon: Icons.verified_user_outlined,
              title: 'Zero data brokering',
              detail: 'Optional storage stays disabled unless you opt in.',
            ),
            SizedBox(height: context.sp(theme.spacing.sm)),
            const _TrustCommitmentRow(
              icon: Icons.devices_rounded,
              title: 'Unified across AlphaJournal',
              detail: 'Remembered on this device across *.alphajournal.in.',
            ),
            SizedBox(height: context.sp(theme.spacing.sm)),
            const _TrustCommitmentRow(
              icon: Icons.history_toggle_off_rounded,
              title: 'Reversible anytime',
              detail: 'Adjust or withdraw optional categories from Help.',
            ),
            const Spacer(),
          ] else
            SizedBox(height: context.sp(theme.spacing.sm) + 2),
          UiDivider(spacing: theme.spacing.sm),
          Text(
            managing
                ? copy['retention'].replaceAll(
                    '{days}',
                    ConsentPreferences.lifetime.inDays.toString(),
                  )
                : copy['closeNotice'],
            style: context.uiText.caption.copyWith(
              fontSize: context.fs(11.5),
              color: colors.foregroundMuted,
              height: 1.45,
            ),
          ),
          SizedBox(height: context.sp(theme.spacing.sm) + 2),
          UiButton(
            label: copy['policy'],
            variant: UiVariant.outline,
            size: UiSize.sm,
            expand: true,
            leadingIcon: Icons.description_outlined,
            trailingIcon: Icons.arrow_forward_rounded,
            onPressed: busy ? null : onOpenPolicy,
          ),
        ],
      ),
    );
  }
}

class _TrustCommitmentRow extends StatelessWidget {
  const _TrustCommitmentRow({
    required this.icon,
    required this.title,
    required this.detail,
  });

  final IconData icon;
  final String title;
  final String detail;

  @override
  Widget build(BuildContext context) {
    final UiColors colors = context.ui.colors;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.only(top: 1.5),
          child: Icon(
            icon,
            size: context.sz(14.5),
            color: colors.foregroundMuted,
          ),
        ),
        const SizedBox(width: 9),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                title,
                style: context.uiText.caption.copyWith(
                  fontSize: context.fs(12.0),
                  fontWeight: FontWeight.w600,
                  color: colors.foreground,
                ),
              ),
              Text(
                detail,
                style: context.uiText.caption.copyWith(
                  fontSize: context.fs(11.2),
                  color: colors.foregroundSubtle,
                  height: 1.35,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _CookieActions extends StatelessWidget {
  const _CookieActions({
    required this.copy,
    required this.managing,
    required this.busy,
    required this.onAccept,
    required this.onReject,
    required this.onManageOrSave,
  });
  final CookieNoticeContent copy;
  final bool managing, busy;
  final VoidCallback onAccept, onReject, onManageOrSave;

  @override
  Widget build(BuildContext context) {
    final UiSpacing spacing = context.ui.spacing;
    final bool enlargedText =
        MediaQuery.textScalerOf(context).scale(14.0) > 17.0;

    return LayoutBuilder(
      builder: (BuildContext ctx, BoxConstraints constraints) {
        final bool stacked = constraints.maxWidth < 460 || enlargedText;
        final bool wide = constraints.maxWidth >= 820 && !enlargedText;

        final Widget manageOrSaveBtn = UiButton(
          label: copy[managing ? 'save' : 'manage'],
          variant: managing ? UiVariant.primary : UiVariant.ghost,
          rounded: false,
          expand: !wide,
          alignment: Alignment.center,
          size: UiSize.md,
          loading: managing && busy,
          onPressed: busy ? null : onManageOrSave,
        );
        final Widget rejectBtn = UiButton(
          label: copy['reject'],
          variant: UiVariant.soft,
          rounded: false,
          expand: !wide,
          alignment: Alignment.center,
          size: UiSize.md,
          onPressed: busy ? null : onReject,
        );
        final Widget acceptBtn = UiButton(
          label: copy['accept'],
          variant: managing ? UiVariant.outline : UiVariant.primary,
          rounded: false,
          expand: !wide,
          alignment: Alignment.center,
          size: UiSize.md,
          onPressed: busy ? null : onAccept,
        );

        if (wide) {
          return Row(
            children: <Widget>[
              if (!managing)
                manageOrSaveBtn
              else
                Expanded(
                  child: Text(
                    'Changes apply across AlphaJournal immediately.',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: ctx.uiText.caption.copyWith(
                      color: ctx.ui.colors.foregroundSubtle,
                    ),
                  ),
                ),
              if (!managing) const Spacer(),
              rejectBtn,
              SizedBox(width: ctx.sp(spacing.sm)),
              acceptBtn,
              if (managing) ...<Widget>[
                SizedBox(width: ctx.sp(spacing.sm)),
                manageOrSaveBtn,
              ],
            ],
          );
        }

        if (stacked) {
          final bool singleColumn = enlargedText || constraints.maxWidth < 360;
          if (singleColumn) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                if (managing) manageOrSaveBtn else acceptBtn,
                SizedBox(height: ctx.sp(spacing.xs)),
                rejectBtn,
                SizedBox(height: ctx.sp(spacing.xs)),
                if (managing) acceptBtn else manageOrSaveBtn,
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (managing) manageOrSaveBtn else acceptBtn,
              SizedBox(height: ctx.sp(spacing.xs)),
              Row(
                children: <Widget>[
                  Expanded(child: rejectBtn),
                  SizedBox(width: ctx.sp(spacing.xs) + 2),
                  Expanded(child: managing ? acceptBtn : manageOrSaveBtn),
                ],
              ),
            ],
          );
        }

        return Row(
          children: <Widget>[
            if (!managing) ...<Widget>[
              Expanded(child: manageOrSaveBtn),
              SizedBox(width: ctx.sp(spacing.sm)),
            ],
            Expanded(child: rejectBtn),
            SizedBox(width: ctx.sp(spacing.sm)),
            Expanded(child: acceptBtn),
            if (managing) ...<Widget>[
              SizedBox(width: ctx.sp(spacing.sm)),
              Expanded(child: manageOrSaveBtn),
            ],
          ],
        );
      },
    );
  }
}
