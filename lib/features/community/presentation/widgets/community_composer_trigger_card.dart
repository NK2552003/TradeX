import 'package:flutter/material.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart';
import 'package:alphajournal/core/flutter-ui/flutter_ui.dart';
import 'package:alphajournal/features/community/models/community_models.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_composer_card.dart';

/// A clean, Threads-style inline composer starter for the Community timeline.
///
/// Pairs the trader's avatar and subtle thread-starter rail with an inviting
/// prompt line, theme-token quick-attach pills, and a crisp Post action.
/// Tapping any control opens the rich composer in an overlay sheet or drawer.
class CommunityComposerTriggerCard extends StatelessWidget {
  const CommunityComposerTriggerCard({
    super.key,
    required this.onTap,
    this.currentUser,
    this.placeholder = 'Start a post, share a setup, or ask the community...',
  });

  /// Called when the user activates the prompt or any quick-attach option.
  final void Function(ComposerMode mode) onTap;

  /// Optional current trader profile to render the Threads-style avatar rail.
  final CommunityAuthor? currentUser;

  /// Placeholder prompt text.
  final String placeholder;

  @override
  Widget build(BuildContext context) {
    final UiTheme theme = context.ui;
    final UiColors colors = theme.colors;
    final bool isMobile = context.uiRes.isMobile;
    final CommunityAuthor? user = currentUser;
    final String authorLabel = user != null && user.handle.trim().isNotEmpty
        ? user.handle.replaceFirst('@', '')
        : (user?.displayName ?? '');

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Padding(
          padding: EdgeInsets.symmetric(
            vertical: context.sp(theme.spacing.sm),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              if (user != null) ...<Widget>[
                // Left avatar + subtle Threads-style starter stub
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    UiAvatar(
                      name: user.displayName,
                      imageUrl: user.avatarUrl,
                      size: UiSize.md,
                      verified: user.verified,
                      verifiedColor: user.verifiedColor(theme),
                    ),
                    SizedBox(height: context.sp(theme.spacing.xs)),
                    Container(
                      width: 2,
                      height: context.sz(22),
                      decoration: BoxDecoration(
                        color: colors.border.withValues(alpha: 0.75),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ],
                ),
                UiGap.h(theme.spacing.sm),
              ],

              // Right prompt + quick-attach row
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: <Widget>[
                        Expanded(
                          child: Semantics(
                            button: true,
                            label: 'Start a thread',
                            child: InkWell(
                              borderRadius: context.radius(theme.radii.md),
                              hoverColor: Colors.transparent,
                              highlightColor: Colors.transparent,
                              splashColor: Colors.transparent,
                              onTap: () => onTap(ComposerMode.post),
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  minHeight: 44,
                                ),
                                child: Padding(
                                  padding: EdgeInsets.symmetric(
                                    vertical: context.sp(theme.spacing.xxs),
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: <Widget>[
                                      if (authorLabel.isNotEmpty) ...<Widget>[
                                        Text(
                                          authorLabel,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: context.uiText.bodyStrong
                                              .copyWith(
                                                fontSize: context.fs(14),
                                                fontWeight: FontWeight.w700,
                                              ),
                                        ),
                                        SizedBox(height: context.sz(2)),
                                      ],
                                      Text(
                                        placeholder,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: context.uiText.body.copyWith(
                                          fontSize: context.fs(14),
                                          color: colors.foregroundMuted,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        if (!isMobile) ...<Widget>[
                          UiGap.h(theme.spacing.xs),
                          UiButton(
                            label: 'Post',
                            size: UiSize.xs,
                            variant: UiVariant.outline,
                            intent: UiIntent.primary,
                            rounded: true,
                            onPressed: () => onTap(ComposerMode.post),
                          ),
                        ],
                      ],
                    ),
                    SizedBox(height: context.sp(theme.spacing.xs)),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      physics: const BouncingScrollPhysics(),
                      child: Row(
                        children: <Widget>[
                          _TriggerOption(
                            icon: Icons.candlestick_chart_rounded,
                            label: 'Trade Setup',
                            iconColor: colors.success,
                            onTap: () => onTap(ComposerMode.tradeSetup),
                          ),
                          UiGap.h(theme.spacing.xs),
                          _TriggerOption(
                            icon: Icons.trending_up_rounded,
                            label: 'Market Thesis',
                            iconColor: colors.primary,
                            onTap: () => onTap(ComposerMode.post),
                          ),
                          UiGap.h(theme.spacing.xs),
                          _TriggerOption(
                            icon: Icons.photo_outlined,
                            label: 'Chart / Media',
                            iconColor: colors.warning,
                            onTap: () => onTap(ComposerMode.chart),
                          ),
                          UiGap.h(theme.spacing.xs),
                          _TriggerOption(
                            icon: Icons.article_outlined,
                            label: 'Write Article',
                            iconColor: colors.info,
                            onTap: () => onTap(ComposerMode.attachment),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _TriggerOption extends StatelessWidget {
  const _TriggerOption({
    required this.icon,
    required this.label,
    required this.iconColor,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final Color iconColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final UiTheme theme = context.ui;
    final UiColors colors = theme.colors;

    return Semantics(
      button: true,
      label: label,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: context.radius(theme.radii.pill),
          hoverColor: Colors.transparent,
          highlightColor: Colors.transparent,
          splashColor: Colors.transparent,
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 34),
            padding: EdgeInsets.symmetric(
              horizontal: context.sp(theme.spacing.sm),
              vertical: context.sp(theme.spacing.xxs) + 2,
            ),
            decoration: BoxDecoration(
              color: colors.surfaceMuted.withValues(alpha: 0.55),
              borderRadius: context.radius(theme.radii.pill),
              border: Border.all(
                color: colors.border.withValues(alpha: 0.6),
                width: theme.borders.hairline,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(icon, size: context.sz(15), color: iconColor),
                UiGap.h(theme.spacing.xxs),
                Text(
                  label,
                  style: context.uiText.caption.copyWith(
                    fontWeight: FontWeight.w600,
                    color: colors.foreground.withValues(alpha: 0.88),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
