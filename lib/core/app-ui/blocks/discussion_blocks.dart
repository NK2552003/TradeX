import 'package:flutter/material.dart';

import '../../flutter-ui/flutter_ui.dart';

/// Strips common Markdown formatting markers into clean single-line plain text
/// suitable for compact discussion preview cards and row excerpts.
String stripDiscussionMarkdownExcerpt(String raw) {
  if (raw.isEmpty) return '';
  String text = raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  // Remove fenced code block markers while preserving inner content.
  text = text.replaceAll(RegExp(r'^\s*```[a-zA-Z0-9_-]*\s*$', multiLine: true), ' ');
  text = text.replaceAll(RegExp(r'^\s*~~~[a-zA-Z0-9_-]*\s*$', multiLine: true), ' ');
  // Horizontal rules.
  text = text.replaceAll(
    RegExp(r'^\s{0,3}(?:[-*_])(?:\s*[-*_]){2,}\s*$', multiLine: true),
    ' ',
  );
  // Images ![alt](url) -> alt, Links [label](url) -> label.
  text = text.replaceAllMapped(
    RegExp(r'!\[([^\]]*)\]\([^)]+\)'),
    (m) => m.group(1) ?? '',
  );
  text = text.replaceAllMapped(
    RegExp(r'\[([^\]]+)\]\([^)]+\)'),
    (m) => m.group(1) ?? '',
  );
  // ATX headings, blockquotes, task checkboxes, and list prefixes.
  text = text.replaceAll(RegExp(r'^\s{0,3}#{1,6}\s+', multiLine: true), '');
  text = text.replaceAll(RegExp(r'^\s{0,3}>\s?', multiLine: true), '');
  text = text.replaceAll(
    RegExp(r'^\s*[-*+]\s+\[[ xX]\]\s+', multiLine: true),
    '',
  );
  text = text.replaceAll(
    RegExp(r'^\s*(?:[-*+]|\d+[.)])\s+', multiLine: true),
    '',
  );
  // Inline code, emphasis, bold, strikethrough.
  text = text.replaceAllMapped(RegExp(r'`([^`]+)`'), (m) => m.group(1) ?? '');
  text = text.replaceAllMapped(
    RegExp(r'\*\*\*([^*]+)\*\*\*'),
    (m) => m.group(1) ?? '',
  );
  text = text.replaceAllMapped(
    RegExp(r'___([^_]+)___'),
    (m) => m.group(1) ?? '',
  );
  text = text.replaceAllMapped(
    RegExp(r'\*\*([^*]+)\*\*'),
    (m) => m.group(1) ?? '',
  );
  text = text.replaceAllMapped(
    RegExp(r'__([^_]+)__'),
    (m) => m.group(1) ?? '',
  );
  text = text.replaceAllMapped(
    RegExp(r'~~([^~]+)~~'),
    (m) => m.group(1) ?? '',
  );
  text = text.replaceAllMapped(
    RegExp(r'(?<!\w)\*([^*\n]+)\*(?!\w)'),
    (m) => m.group(1) ?? '',
  );
  text = text.replaceAllMapped(
    RegExp(r'(?<!\w)_([^_\n]+)_(?!\w)'),
    (m) => m.group(1) ?? '',
  );
  // Clean up stray unclosed delimiters left by truncated excerpts.
  text = text.replaceAll(RegExp(r'\*{2,}|`+|~~'), '');
  // Drop leftover leading/trailing single asterisks wrapping words.
  text = text.replaceAllMapped(
    RegExp(r'(^|\s)\*+(\S)'),
    (m) => '${m.group(1)}${m.group(2)}',
  );
  text = text.replaceAllMapped(
    RegExp(r'(\S)\*+(\s|$|[.,!?;:])'),
    (m) => '${m.group(1)}${m.group(2)}',
  );
  return text.replaceAll(RegExp(r'\s+'), ' ').trim();
}

/// GitHub Discussions-style upvote button usable in vertical rail (list/header)
/// or compact horizontal pill (replies / mobile rows).
class AppDiscussionUpvoteButton extends StatelessWidget {
  const AppDiscussionUpvoteButton({
    super.key,
    required this.count,
    required this.upvoted,
    this.onTap,
    this.axis = Axis.vertical,
    this.semanticLabel,
  });

  final int count;
  final bool upvoted;
  final VoidCallback? onTap;
  final Axis axis;
  final String? semanticLabel;

  static String _compactCount(int value) {
    if (value >= 1000000) return '${(value / 1000000).toStringAsFixed(1)}M';
    if (value >= 1000) return '${(value / 1000).toStringAsFixed(1)}K';
    return '$value';
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.ui;
    final colors = theme.colors;
    final reduced = MediaQuery.disableAnimationsOf(context);
    final activeColor = colors.primary;
    final fg = upvoted ? activeColor : colors.foregroundMuted;
    final bg = upvoted
        ? activeColor.withValues(alpha: 0.12)
        : colors.surfaceMuted;
    final border = upvoted ? activeColor : colors.border;

    return Semantics(
      button: true,
      selected: upvoted,
      label:
          semanticLabel ??
          '${upvoted ? 'Remove upvote' : 'Upvote'}, $count votes',
      child: UiInteractive(
        onTap: onTap,
        selected: upvoted,
        builder: (ctx, state) {
          final hoveredBg = state.hovered
              ? (upvoted
                    ? activeColor.withValues(alpha: 0.18)
                    : colors.surfaceHover)
              : bg;
          final bool isMobile = ctx.uiRes.isMobile;
          final double horizontalHeight = isMobile
              ? theme.sizes.minTapTarget
              : ctx.sz(theme.sizes.controlHeightSm);
          return AnimatedContainer(
            duration: reduced ? Duration.zero : theme.motion.fast,
            constraints: BoxConstraints(
              minWidth: axis == Axis.vertical ? ctx.sz(46) : ctx.sz(54),
              minHeight: axis == Axis.vertical
                  ? (isMobile ? theme.sizes.minTapTarget : ctx.sz(54))
                  : horizontalHeight,
            ),
            height: axis == Axis.horizontal ? horizontalHeight : null,
            padding: EdgeInsets.symmetric(
              horizontal: ctx.sp(
                axis == Axis.vertical
                    ? theme.spacing.xs
                    : theme.spacing.sm + 2,
              ),
              vertical: axis == Axis.vertical
                  ? ctx.sp(theme.spacing.xs + 2)
                  : 0,
            ),
            decoration: BoxDecoration(
              color: hoveredBg,
              borderRadius: ctx.radius(
                axis == Axis.vertical ? theme.radii.lg : theme.radii.pill,
              ),
              border: Border.all(
                color: upvoted
                    ? activeColor.withValues(alpha: 0.65)
                    : border,
                width: theme.borders.hairline,
              ),
            ),
            child: axis == Axis.vertical
                ? Column(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: <Widget>[
                      Icon(
                        upvoted
                            ? Icons.arrow_drop_up_rounded
                            : Icons.keyboard_arrow_up_rounded,
                        size: ctx.sz(20),
                        color: fg,
                      ),
                      Text(
                        _compactCount(count),
                        style: ctx.uiText.caption.copyWith(
                          color: upvoted ? activeColor : colors.foreground,
                          fontWeight: FontWeight.w700,
                          fontFeatures: const <FontFeature>[
                            FontFeature.tabularFigures(),
                          ],
                        ),
                      ),
                    ],
                  )
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: <Widget>[
                      Icon(
                        upvoted
                            ? Icons.arrow_drop_up_rounded
                            : Icons.keyboard_arrow_up_rounded,
                        size: ctx.sz(18),
                        color: fg,
                      ),
                      SizedBox(width: ctx.sp(2)),
                      Text(
                        _compactCount(count),
                        style: ctx.uiText.label.copyWith(
                          fontSize: ctx.uiText.caption.fontSize,
                          color: upvoted ? activeColor : colors.foreground,
                          fontWeight: FontWeight.w700,
                          fontFeatures: const <FontFeature>[
                            FontFeature.tabularFigures(),
                          ],
                        ),
                      ),
                    ],
                  ),
          );
        },
      ),
    );
  }
}

/// GitHub Discussions-inspired thread row card for Topic Hubs & Global Boards.
class AppDiscussionRowCard extends StatelessWidget {
  const AppDiscussionRowCard({
    super.key,
    required this.discussionNumber,
    required this.title,
    required this.excerpt,
    required this.topicLabel,
    required this.categoryLabel,
    required this.categoryEmoji,
    required this.categoryIntent,
    required this.statusLabel,
    required this.statusIcon,
    required this.statusIntent,
    required this.authorName,
    required this.authorHandle,
    this.authorAvatarUrl,
    this.authorVerified = false,
    this.authorVerifiedColor,
    required this.relativeTime,
    required this.upvotesCount,
    required this.hasUpvoted,
    required this.repliesCount,
    this.sharesCount = 0,
    this.viewsCount = 0,
    this.bookmarksCount = 0,
    this.isBookmarked = false,
    this.isPinned = false,
    this.isAnswered = false,
    this.hasPoll = false,
    this.hasTradeSetup = false,
    this.isHiddenByModeration = false,
    this.reactions = const <String, int>{},
    this.tickers = const <String>[],
    this.tags = const <String>[],
    this.onTap,
    this.onUpvote,
    this.onBookmark,
    this.onShareToFeed,
    this.onTopicTap,
    this.onTagTap,
  });

  final int discussionNumber;
  final String title;
  final String excerpt;
  final String topicLabel;
  final String categoryLabel;
  final String categoryEmoji;
  final UiIntent categoryIntent;
  final String statusLabel;
  final IconData statusIcon;
  final UiIntent statusIntent;
  final String authorName;
  final String authorHandle;
  final String? authorAvatarUrl;
  final bool authorVerified;
  final Color? authorVerifiedColor;
  final String relativeTime;
  final int upvotesCount;
  final bool hasUpvoted;
  final int repliesCount;
  final int sharesCount;
  final int viewsCount;
  final int bookmarksCount;
  final bool isBookmarked;
  final bool isPinned;
  final bool isAnswered;
  final bool hasPoll;
  final bool hasTradeSetup;
  final bool isHiddenByModeration;
  final Map<String, int> reactions;
  final List<String> tickers;
  final List<String> tags;
  final VoidCallback? onTap;
  final VoidCallback? onUpvote;
  final VoidCallback? onBookmark;
  final VoidCallback? onShareToFeed;
  final VoidCallback? onTopicTap;
  final ValueChanged<String>? onTagTap;

  @override
  Widget build(BuildContext context) {
    final theme = context.ui;
    final colors = theme.colors;
    final narrow = MediaQuery.sizeOf(context).width < 460;

    return UiCard(
      onTap: onTap,
      padding: EdgeInsets.all(context.sp(theme.spacing.md)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          if (!narrow) ...<Widget>[
            AppDiscussionUpvoteButton(
              count: upvotesCount,
              upvoted: hasUpvoted,
              onTap: onUpvote,
              axis: Axis.vertical,
            ),
            UiGap.h(theme.spacing.md),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                // Metadata badges on the left, discussion #N anchored right
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: <Widget>[
                    Expanded(
                      child: Wrap(
                        spacing: context.sp(theme.spacing.xs),
                        runSpacing: context.sp(theme.spacing.xxs),
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: <Widget>[
                          if (isPinned)
                            const UiBadge(
                              label: 'Pinned',
                              icon: Icons.push_pin_outlined,
                              intent: UiIntent.primary,
                              variant: UiBadgeVariant.soft,
                              size: UiSize.xs,
                            ),
                          if (isHiddenByModeration)
                            const UiBadge(
                              label: 'Moderation',
                              icon: Icons.shield_outlined,
                              intent: UiIntent.danger,
                              variant: UiBadgeVariant.solid,
                              size: UiSize.xs,
                            ),
                          if (hasPoll)
                            const UiBadge(
                              label: 'Poll',
                              icon: Icons.poll_outlined,
                              intent: UiIntent.info,
                              variant: UiBadgeVariant.soft,
                              size: UiSize.xs,
                            ),
                          if (hasTradeSetup)
                            const UiBadge(
                              label: 'Setup',
                              icon: Icons.candlestick_chart_outlined,
                              intent: UiIntent.bullish,
                              variant: UiBadgeVariant.soft,
                              size: UiSize.xs,
                            ),
                          UiBadge(
                            label: '$categoryEmoji $categoryLabel',
                            intent: categoryIntent,
                            variant: UiBadgeVariant.soft,
                            size: UiSize.xs,
                          ),
                          UiBadge(
                            label: statusLabel,
                            icon: statusIcon,
                            intent: statusIntent,
                            variant: isAnswered
                                ? UiBadgeVariant.solid
                                : UiBadgeVariant.outline,
                            size: UiSize.xs,
                          ),
                          UiInteractive(
                            onTap: onTopicTap,
                            builder: (_, _) => UiBadge(
                              label: topicLabel,
                              variant: UiBadgeVariant.outline,
                              size: UiSize.xs,
                            ),
                          ),
                        ],
                      ),
                    ),
                    SizedBox(width: context.sp(theme.spacing.md)),
                    Container(
                      key: ValueKey<String>(
                        'discussion-row-number-$discussionNumber',
                      ),
                      padding: EdgeInsets.symmetric(
                        horizontal: context.sp(theme.spacing.xs + 2),
                        vertical: context.sp(2),
                      ),
                      decoration: BoxDecoration(
                        color: colors.surfaceMuted.withValues(alpha: 0.72),
                        borderRadius: context.radius(theme.radii.pill),
                        border: Border.all(
                          color: colors.border.withValues(alpha: 0.65),
                          width: theme.borders.hairline,
                        ),
                      ),
                      child: Text(
                        '#$discussionNumber',
                        style: context.uiText.caption.copyWith(
                          color: colors.foregroundMuted,
                          fontWeight: FontWeight.w600,
                          fontFeatures: const <FontFeature>[
                            FontFeature.tabularFigures(),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                UiGap.v(theme.spacing.sm),
                // Title
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: context.uiText.subheading.copyWith(
                    color: colors.foreground,
                    height: 1.3,
                  ),
                ),
                if (stripDiscussionMarkdownExcerpt(excerpt).isNotEmpty) ...<Widget>[
                  UiGap.v(theme.spacing.xxs),
                  Text(
                    stripDiscussionMarkdownExcerpt(excerpt),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: context.uiText.body.copyWith(
                      color: colors.foregroundMuted,
                    ),
                  ),
                ],
                if (tickers.isNotEmpty || tags.isNotEmpty) ...<Widget>[
                  UiGap.v(theme.spacing.xs),
                  Wrap(
                    spacing: context.sp(theme.spacing.xs),
                    runSpacing: context.sp(theme.spacing.xxs),
                    children: <Widget>[
                      for (final ticker in tickers.take(4))
                        UiInteractive(
                          onTap: onTagTap == null
                              ? null
                              : () => onTagTap!('\$$ticker'),
                          builder: (_, _) => UiBadge(
                            label: '\$$ticker',
                            intent: UiIntent.info,
                            variant: UiBadgeVariant.soft,
                            size: UiSize.xs,
                          ),
                        ),
                      for (final tag in tags.take(3))
                        UiInteractive(
                          onTap: onTagTap == null
                              ? null
                              : () => onTagTap!('#$tag'),
                          builder: (_, _) => UiBadge(
                            label: '#$tag',
                            variant: UiBadgeVariant.outline,
                            size: UiSize.xs,
                          ),
                        ),
                    ],
                  ),
                ],
                UiGap.v(theme.spacing.sm + 2),
                // Split Footer: Author + metrics on the left, actions anchored right
                Builder(
                  builder: (BuildContext ctx) {
                    final Widget leftMeta = Wrap(
                      spacing: ctx.sp(theme.spacing.sm),
                      runSpacing: ctx.sp(theme.spacing.xs),
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: <Widget>[
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            UiAvatar(
                              name: authorName,
                              imageUrl: authorAvatarUrl,
                              size: UiSize.xs,
                              verified: authorVerified,
                            ),
                            UiGap.h(theme.spacing.xs),
                            Flexible(
                              child: Text(
                                authorName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: ctx.uiText.caption.copyWith(
                                  color: colors.foreground,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            if (authorVerified) ...<Widget>[
                              SizedBox(width: ctx.sp(2)),
                              Icon(
                                Icons.verified_rounded,
                                size: ctx.sz(13),
                                color: authorVerifiedColor ?? colors.primary,
                              ),
                            ],
                            Text(
                              ' · $relativeTime',
                              style: ctx.uiText.caption.copyWith(
                                color: colors.foregroundSubtle,
                              ),
                            ),
                          ],
                        ),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Icon(
                              Icons.chat_bubble_outline_rounded,
                              size: ctx.sz(14),
                              color: colors.foregroundMuted,
                            ),
                            SizedBox(width: ctx.sp(4)),
                            Text(
                              '$repliesCount',
                              style: ctx.uiText.caption.copyWith(
                                color: colors.foregroundMuted,
                                fontWeight: FontWeight.w600,
                                fontFeatures: const <FontFeature>[
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ],
                        ),
                        if (sharesCount > 0)
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Icon(
                                Icons.repeat_rounded,
                                size: ctx.sz(14),
                                color: colors.foregroundMuted,
                              ),
                              SizedBox(width: ctx.sp(4)),
                              Text(
                                '$sharesCount',
                                style: ctx.uiText.caption.copyWith(
                                  color: colors.foregroundMuted,
                                  fontWeight: FontWeight.w600,
                                  fontFeatures: const <FontFeature>[
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        if (viewsCount > 0)
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Icon(
                                Icons.visibility_outlined,
                                size: ctx.sz(14),
                                color: colors.foregroundMuted,
                              ),
                              SizedBox(width: ctx.sp(4)),
                              Text(
                                AppDiscussionUpvoteButton._compactCount(
                                  viewsCount,
                                ),
                                style: ctx.uiText.caption.copyWith(
                                  color: colors.foregroundMuted,
                                  fontWeight: FontWeight.w600,
                                  fontFeatures: const <FontFeature>[
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        if (reactions.isNotEmpty)
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              for (final entry in reactions.entries.take(3))
                                Padding(
                                  padding: EdgeInsets.only(
                                    right: ctx.sp(theme.spacing.xs),
                                  ),
                                  child: Text(
                                    '${entry.key} ${entry.value}',
                                    style: ctx.uiText.caption.copyWith(
                                      color: colors.foregroundMuted,
                                      fontWeight: FontWeight.w600,
                                      fontFeatures: const <FontFeature>[
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                ),
                            ],
                          ),
                      ],
                    );

                    final bool hasActions =
                        onBookmark != null || onShareToFeed != null;
                    final Widget trailingActions = Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        if (onBookmark != null)
                          UiIconButton(
                            icon: isBookmarked
                                ? Icons.bookmark_rounded
                                : Icons.bookmark_border_rounded,
                            tooltip: isBookmarked
                                ? 'Remove bookmark'
                                : 'Save discussion',
                            size: UiSize.sm,
                            variant: UiVariant.ghost,
                            intent: isBookmarked
                                ? UiIntent.primary
                                : UiIntent.neutral,
                            onPressed: onBookmark,
                          ),
                        if (onBookmark != null && onShareToFeed != null)
                          SizedBox(width: ctx.sp(theme.spacing.xxs)),
                        if (onShareToFeed != null)
                          UiButton(
                            key: ValueKey<String>(
                              'discussion-row-share-$discussionNumber',
                            ),
                            label: narrow ? 'Share' : 'Share to Post',
                            tooltip: 'Share to Post',
                            semanticLabel: 'Share to Post',
                            leadingIcon: Icons.share_outlined,
                            size: UiSize.sm,
                            variant: UiVariant.ghost,
                            rounded: true,
                            onPressed: onShareToFeed,
                          ),
                      ],
                    );

                    if (narrow) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          leftMeta,
                          UiGap.v(theme.spacing.xs),
                          Wrap(
                            alignment: WrapAlignment.spaceBetween,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: ctx.sp(theme.spacing.xs),
                            runSpacing: ctx.sp(theme.spacing.xs),
                            children: <Widget>[
                              AppDiscussionUpvoteButton(
                                count: upvotesCount,
                                upvoted: hasUpvoted,
                                onTap: onUpvote,
                                axis: Axis.horizontal,
                              ),
                              if (hasActions) trailingActions,
                            ],
                          ),
                        ],
                      );
                    }

                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: <Widget>[
                        Expanded(child: leftMeta),
                        if (hasActions) ...<Widget>[
                          SizedBox(width: ctx.sp(theme.spacing.md)),
                          trailingActions,
                        ],
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Embedded live Discussion Reference Card shown inside Community Feed posts,
/// Composer previews, Notes, Journal Entries, Strategy Playbooks, and Copilot
/// pages when linking or citing a Topic Discussion (or Accepted Answer).
class AppDiscussionShareCard extends StatelessWidget {
  const AppDiscussionShareCard({
    super.key,
    required this.discussionNumber,
    required this.topicLabel,
    required this.categoryLabel,
    required this.categoryEmoji,
    required this.categoryIntent,
    required this.statusLabel,
    required this.statusIntent,
    required this.title,
    required this.excerpt,
    required this.authorName,
    required this.upvotesCount,
    required this.repliesCount,
    this.viewsCount = 0,
    this.isPinned = false,
    this.tickers = const <String>[],
    this.bullVotes = 0,
    this.neutralVotes = 0,
    this.bearVotes = 0,
    this.setupTicker,
    this.setupSide,
    this.setupEntry,
    this.setupStopLoss,
    this.setupTarget,
    this.setupTimeframe,
    this.pollQuestion,
    this.pollTotalVotes = 0,
    this.quotedReplyAuthor,
    this.quotedReplyExcerpt,
    this.quotedReplyIsAccepted = false,
    this.actionLabel = 'Join Discussion →',
    this.onTap,
    this.onRemove,
  });

  final int discussionNumber;
  final String topicLabel;
  final String categoryLabel;
  final String categoryEmoji;
  final UiIntent categoryIntent;
  final String statusLabel;
  final UiIntent statusIntent;
  final String title;
  final String excerpt;
  final String authorName;
  final int upvotesCount;
  final int repliesCount;
  final int viewsCount;
  final bool isPinned;
  final List<String> tickers;
  final int bullVotes;
  final int neutralVotes;
  final int bearVotes;
  final String? setupTicker;
  final String? setupSide;
  final double? setupEntry;
  final double? setupStopLoss;
  final double? setupTarget;
  final String? setupTimeframe;
  final String? pollQuestion;
  final int pollTotalVotes;
  final String? quotedReplyAuthor;
  final String? quotedReplyExcerpt;
  final bool quotedReplyIsAccepted;
  final String actionLabel;
  final VoidCallback? onTap;
  final VoidCallback? onRemove;

  String _fmtNum(double v) =>
      v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

  double? _computeRr() {
    if (setupEntry == null || setupStopLoss == null || setupTarget == null) {
      return null;
    }
    final double risk = (setupEntry! - setupStopLoss!).abs();
    final double reward = (setupTarget! - setupEntry!).abs();
    if (risk <= 0 || reward <= 0) return null;
    return reward / risk;
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.ui;
    final colors = theme.colors;
    final int consensusTotal = bullVotes + neutralVotes + bearVotes;
    final bool hasSetup =
        (setupTicker != null && setupTicker!.trim().isNotEmpty) ||
        setupEntry != null ||
        setupStopLoss != null ||
        setupTarget != null;
    final double? rr = _computeRr();
    final bool hasPoll =
        pollQuestion != null && pollQuestion!.trim().isNotEmpty;

    final String cleanExcerpt = stripDiscussionMarkdownExcerpt(excerpt);
    final String cleanQuotedReply = quotedReplyExcerpt == null
        ? ''
        : stripDiscussionMarkdownExcerpt(quotedReplyExcerpt!);
    final String repliesText =
        '$repliesCount ${repliesCount == 1 ? 'reply' : 'replies'}';
    final String viewsText =
        '${AppDiscussionUpvoteButton._compactCount(viewsCount)} '
        '${viewsCount == 1 ? 'view' : 'views'}';

    return UiCard(
      onTap: onTap,
      variant: UiCardVariant.outlined,
      padding: EdgeInsets.all(context.sp(theme.spacing.sm)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[
              Icon(
                Icons.forum_outlined,
                size: context.sz(15),
                color: colors.primary,
              ),
              UiGap.h(theme.spacing.xs),
              Expanded(
                child: Wrap(
                  spacing: context.sp(theme.spacing.xs),
                  runSpacing: context.sp(theme.spacing.xxs),
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: <Widget>[
                    Text(
                      'TOPIC DISCUSSION',
                      style: context.uiText.caption.copyWith(
                        color: colors.primary,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.4,
                      ),
                    ),
                    UiBadge(
                      label: '$categoryEmoji $categoryLabel',
                      intent: categoryIntent,
                      variant: UiBadgeVariant.soft,
                      size: UiSize.xs,
                    ),
                    UiBadge(
                      label: statusLabel,
                      intent: statusIntent,
                      variant: UiBadgeVariant.outline,
                      size: UiSize.xs,
                    ),
                    if (isPinned)
                      const UiBadge(
                        label: 'Pinned',
                        icon: Icons.push_pin_rounded,
                        intent: UiIntent.warning,
                        variant: UiBadgeVariant.soft,
                        size: UiSize.xs,
                      ),
                    UiBadge(
                      label: topicLabel,
                      variant: UiBadgeVariant.outline,
                      size: UiSize.xs,
                    ),
                  ],
                ),
              ),
              if (discussionNumber > 0) ...<Widget>[
                SizedBox(width: context.sp(theme.spacing.sm)),
                Container(
                  key: ValueKey<String>(
                    'discussion-share-number-$discussionNumber',
                  ),
                  padding: EdgeInsets.symmetric(
                    horizontal: context.sp(theme.spacing.xs + 2),
                    vertical: context.sp(2),
                  ),
                  decoration: BoxDecoration(
                    color: colors.surfaceMuted.withValues(alpha: 0.72),
                    borderRadius: context.radius(theme.radii.pill),
                    border: Border.all(
                      color: colors.border.withValues(alpha: 0.65),
                      width: theme.borders.hairline,
                    ),
                  ),
                  child: Text(
                    '#$discussionNumber',
                    style: context.uiText.caption.copyWith(
                      color: colors.foregroundMuted,
                      fontWeight: FontWeight.w600,
                      fontFeatures: const <FontFeature>[
                        FontFeature.tabularFigures(),
                      ],
                    ),
                  ),
                ),
              ],
              if (onRemove != null) ...<Widget>[
                SizedBox(width: context.sp(theme.spacing.xxs)),
                UiIconButton(
                  icon: Icons.close_rounded,
                  tooltip: 'Remove attached discussion',
                  size: UiSize.xs,
                  variant: UiVariant.ghost,
                  onPressed: onRemove,
                ),
              ],
            ],
          ),
          UiGap.v(theme.spacing.xs),
          Text(
            title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: context.uiText.bodyStrong.copyWith(
              color: colors.foreground,
            ),
          ),
          if (cleanQuotedReply.isNotEmpty) ...<Widget>[
            UiGap.v(theme.spacing.xs),
            Container(
              width: double.infinity,
              padding: EdgeInsets.all(context.sp(theme.spacing.xs)),
              decoration: BoxDecoration(
                color: quotedReplyIsAccepted
                    ? colors.success.withValues(alpha: 0.08)
                    : colors.surfaceMuted,
                borderRadius: context.radius(theme.radii.sm),
                border: Border(
                  left: BorderSide(
                    color: quotedReplyIsAccepted
                        ? colors.success
                        : colors.primary,
                    width: 3,
                  ),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    quotedReplyIsAccepted
                        ? 'Accepted Answer · ${quotedReplyAuthor ?? 'Trader'}'
                        : 'Highlighted Reply · ${quotedReplyAuthor ?? 'Trader'}',
                    style: context.uiText.caption.copyWith(
                      color: quotedReplyIsAccepted
                          ? colors.success
                          : colors.primary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  SizedBox(height: context.sp(2)),
                  Text(
                    cleanQuotedReply,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: context.uiText.caption.copyWith(
                      color: colors.foreground,
                    ),
                  ),
                ],
              ),
            ),
          ] else if (cleanExcerpt.isNotEmpty) ...<Widget>[
            UiGap.v(theme.spacing.xxs),
            Text(
              cleanExcerpt,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: context.uiText.caption.copyWith(
                color: colors.foregroundMuted,
              ),
            ),
          ],
          if (hasSetup) ...<Widget>[
            UiGap.v(theme.spacing.xs),
            Container(
              width: double.infinity,
              padding: EdgeInsets.symmetric(
                horizontal: context.sp(theme.spacing.xs) + 2,
                vertical: context.sp(theme.spacing.xxs) + 2,
              ),
              decoration: BoxDecoration(
                color: colors.surfaceMuted,
                borderRadius: context.radius(theme.radii.sm),
                border: Border.all(
                  color: colors.border,
                  width: theme.borders.hairline,
                ),
              ),
              child: Wrap(
                spacing: context.sp(theme.spacing.xs),
                runSpacing: context.sp(theme.spacing.xxs),
                crossAxisAlignment: WrapCrossAlignment.center,
                children: <Widget>[
                  Icon(
                    Icons.candlestick_chart_outlined,
                    size: context.sz(13),
                    color: colors.primary,
                  ),
                  if (setupTicker != null && setupTicker!.trim().isNotEmpty)
                    Text(
                      '\$${setupTicker!.trim().toUpperCase()}',
                      style: context.uiText.caption.copyWith(
                        fontWeight: FontWeight.w700,
                        color: colors.foreground,
                      ),
                    ),
                  if (setupSide != null && setupSide!.trim().isNotEmpty)
                    UiBadge(
                      label: setupSide!.trim().toUpperCase(),
                      intent: setupSide!.trim().toUpperCase() == 'SHORT'
                          ? UiIntent.bearish
                          : UiIntent.bullish,
                      variant: UiBadgeVariant.soft,
                      size: UiSize.xs,
                    ),
                  if (setupTimeframe != null &&
                      setupTimeframe!.trim().isNotEmpty)
                    Text(
                      setupTimeframe!.trim(),
                      style: context.uiText.caption.copyWith(
                        color: colors.foregroundSubtle,
                      ),
                    ),
                  if (setupEntry != null)
                    Text(
                      'Entry ${_fmtNum(setupEntry!)}',
                      style: context.uiText.caption.copyWith(
                        color: colors.foregroundMuted,
                      ),
                    ),
                  if (setupStopLoss != null)
                    Text(
                      'SL ${_fmtNum(setupStopLoss!)}',
                      style: context.uiText.caption.copyWith(
                        color: colors.destructive,
                      ),
                    ),
                  if (setupTarget != null)
                    Text(
                      'Tgt ${_fmtNum(setupTarget!)}',
                      style: context.uiText.caption.copyWith(
                        color: colors.success,
                      ),
                    ),
                  if (rr != null)
                    UiBadge(
                      label: 'R:R 1 : ${rr.toStringAsFixed(2)}',
                      intent: rr >= 2.0 ? UiIntent.bullish : UiIntent.info,
                      variant: UiBadgeVariant.soft,
                      size: UiSize.xs,
                    ),
                ],
              ),
            ),
          ],
          if (consensusTotal > 0) ...<Widget>[
            UiGap.v(theme.spacing.xs),
            Builder(
              builder: (BuildContext ctx) {
                final int bullPct = ((bullVotes / consensusTotal) * 100)
                    .round();
                final int bearPct = ((bearVotes / consensusTotal) * 100)
                    .round();
                final int neutralPct = (100 - bullPct - bearPct).clamp(0, 100);
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    ClipRRect(
                      borderRadius: ctx.radius(theme.radii.pill),
                      child: SizedBox(
                        height: 5,
                        child: Row(
                          children: <Widget>[
                            if (bullVotes > 0)
                              Expanded(
                                flex: bullVotes,
                                child: ColoredBox(color: colors.success),
                              ),
                            if (neutralVotes > 0)
                              Expanded(
                                flex: neutralVotes,
                                child: ColoredBox(
                                  color: colors.foregroundSubtle.withValues(
                                    alpha: 0.45,
                                  ),
                                ),
                              ),
                            if (bearVotes > 0)
                              Expanded(
                                flex: bearVotes,
                                child: ColoredBox(color: colors.destructive),
                              ),
                          ],
                        ),
                      ),
                    ),
                    SizedBox(height: ctx.sp(3)),
                    Wrap(
                      spacing: ctx.sp(theme.spacing.sm),
                      runSpacing: ctx.sp(2),
                      children: <Widget>[
                        Text(
                          '$bullPct% Bull',
                          style: ctx.uiText.caption.copyWith(
                            color: colors.success,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (neutralPct > 0)
                          Text(
                            '$neutralPct% Neutral',
                            style: ctx.uiText.caption.copyWith(
                              color: colors.foregroundSubtle,
                            ),
                          ),
                        Text(
                          '$bearPct% Bear',
                          style: ctx.uiText.caption.copyWith(
                            color: colors.destructive,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          '($consensusTotal ${consensusTotal == 1 ? 'vote' : 'votes'})',
                          style: ctx.uiText.caption.copyWith(
                            color: colors.foregroundSubtle,
                          ),
                        ),
                      ],
                    ),
                  ],
                );
              },
            ),
          ],
          if (hasPoll) ...<Widget>[
            UiGap.v(theme.spacing.xs),
            Row(
              children: <Widget>[
                Icon(
                  Icons.poll_outlined,
                  size: context.sz(14),
                  color: colors.info,
                ),
                SizedBox(width: context.sp(theme.spacing.xxs)),
                Expanded(
                  child: Text(
                    'Poll: ${pollQuestion!.trim()} · $pollTotalVotes ${pollTotalVotes == 1 ? 'vote' : 'votes'}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.uiText.caption.copyWith(
                      color: colors.foregroundMuted,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ],
          UiGap.v(theme.spacing.xs),
          LayoutBuilder(
            builder: (BuildContext ctx, BoxConstraints constraints) {
              final Widget leftMeta = Wrap(
                spacing: ctx.sp(theme.spacing.sm),
                runSpacing: ctx.sp(theme.spacing.xxs),
                crossAxisAlignment: WrapCrossAlignment.center,
                children: <Widget>[
                  Text(
                    'by $authorName',
                    style: ctx.uiText.caption.copyWith(
                      color: colors.foregroundSubtle,
                    ),
                  ),
                  Text(
                    viewsCount > 0
                        ? '▲ $upvotesCount · $repliesText · $viewsText'
                        : '▲ $upvotesCount · $repliesText',
                    style: ctx.uiText.caption.copyWith(
                      color: colors.foregroundMuted,
                      fontWeight: FontWeight.w600,
                      fontFeatures: const <FontFeature>[
                        FontFeature.tabularFigures(),
                      ],
                    ),
                  ),
                  for (final ticker in tickers.take(3))
                    Text(
                      '\$$ticker',
                      style: ctx.uiText.caption.copyWith(
                        color: colors.info,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                ],
              );

              final Widget? cta = onTap == null
                  ? null
                  : Text(
                      actionLabel,
                      key: ValueKey<String>(
                        'discussion-share-cta-$discussionNumber',
                      ),
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                      style: ctx.uiText.caption.copyWith(
                        color: colors.primary,
                        fontWeight: FontWeight.w700,
                      ),
                    );

              if (cta == null) {
                return leftMeta;
              }
              final bool stackFooter =
                  constraints.maxWidth.isFinite && constraints.maxWidth < 340;
              if (stackFooter) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    leftMeta,
                    SizedBox(height: ctx.sp(theme.spacing.xxs + 2)),
                    Align(alignment: Alignment.centerRight, child: cta),
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: <Widget>[
                  Expanded(child: leftMeta),
                  SizedBox(width: ctx.sp(theme.spacing.sm)),
                  cta,
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

/// Interactive Bull / Neutral / Bear community consensus bar for Trade Thesis,
/// Macro Debate, and Catalyst Tracker discussions.
class AppDiscussionConsensusMeter extends StatelessWidget {
  const AppDiscussionConsensusMeter({
    super.key,
    required this.bullCount,
    required this.neutralCount,
    required this.bearCount,
    this.selectedStance,
    this.onSelectBull,
    this.onSelectNeutral,
    this.onSelectBear,
  });

  final int bullCount;
  final int neutralCount;
  final int bearCount;

  /// `'bull'`, `'neutral'`, `'bear'`, or null.
  final String? selectedStance;
  final VoidCallback? onSelectBull;
  final VoidCallback? onSelectNeutral;
  final VoidCallback? onSelectBear;

  @override
  Widget build(BuildContext context) {
    final theme = context.ui;
    final colors = theme.colors;
    final total = bullCount + neutralCount + bearCount;
    final bullPct = total == 0 ? 0 : ((bullCount / total) * 100).round();
    final neutralPct = total == 0 ? 0 : ((neutralCount / total) * 100).round();
    final bearPct = total == 0 ? 0 : (100 - bullPct - neutralPct).clamp(0, 100);

    return UiCard(
      variant: UiCardVariant.outlined,
      padding: EdgeInsets.all(context.sp(theme.spacing.sm)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(
                Icons.poll_outlined,
                size: context.sz(16),
                color: colors.primary,
              ),
              UiGap.h(theme.spacing.xs),
              Expanded(
                child: Text(
                  'Community Consensus',
                  style: context.uiText.bodyStrong,
                ),
              ),
              Text(
                total == 0
                    ? 'Be first to vote'
                    : '$total ${total == 1 ? 'vote' : 'votes'}',
                style: context.uiText.caption.copyWith(
                  color: colors.foregroundSubtle,
                ),
              ),
            ],
          ),
          UiGap.v(theme.spacing.xs),
          ClipRRect(
            borderRadius: context.radius(theme.radii.pill),
            child: SizedBox(
              height: context.sz(8),
              child: total == 0
                  ? Container(color: colors.surfaceMuted)
                  : Row(
                      children: <Widget>[
                        if (bullCount > 0)
                          Expanded(
                            flex: bullCount,
                            child: Container(color: colors.bullish),
                          ),
                        if (neutralCount > 0)
                          Expanded(
                            flex: neutralCount,
                            child: Container(color: colors.foregroundSubtle),
                          ),
                        if (bearCount > 0)
                          Expanded(
                            flex: bearCount,
                            child: Container(color: colors.bearish),
                          ),
                      ],
                    ),
            ),
          ),
          UiGap.v(theme.spacing.sm),
          Wrap(
            spacing: context.sp(theme.spacing.xs),
            runSpacing: context.sp(theme.spacing.xs),
            children: <Widget>[
              UiButton(
                key: const ValueKey<String>('consensus-vote-bull'),
                label: total == 0 ? 'Bullish' : 'Bullish $bullPct%',
                leadingIcon: Icons.trending_up_rounded,
                size: UiSize.sm,
                rounded: true,
                intent: UiIntent.bullish,
                variant: selectedStance == 'bull'
                    ? UiVariant.solid
                    : UiVariant.outline,
                onPressed: onSelectBull,
              ),
              UiButton(
                key: const ValueKey<String>('consensus-vote-neutral'),
                label: total == 0 ? 'Neutral' : 'Neutral $neutralPct%',
                leadingIcon: Icons.drag_handle_rounded,
                size: UiSize.sm,
                rounded: true,
                intent: UiIntent.primary,
                variant: selectedStance == 'neutral'
                    ? UiVariant.primary
                    : UiVariant.outline,
                onPressed: onSelectNeutral,
              ),
              UiButton(
                key: const ValueKey<String>('consensus-vote-bear'),
                label: total == 0 ? 'Bearish' : 'Bearish $bearPct%',
                leadingIcon: Icons.trending_down_rounded,
                size: UiSize.sm,
                rounded: true,
                intent: UiIntent.bearish,
                variant: selectedStance == 'bear'
                    ? UiVariant.solid
                    : UiVariant.outline,
                onPressed: onSelectBear,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Floating Post-style horizontal emoji reaction pill with inline count chips
/// usable on both Discussion bodies and Replies.
class AppDiscussionReactionBar extends StatelessWidget {
  const AppDiscussionReactionBar({
    super.key,
    required this.counts,
    required this.viewerReactions,
    required this.onToggle,
    this.availableEmojis = const <String>['👍', '🚀', '🔥', '🎯', '💡', '👀'],
    this.compact = false,
  });

  final Map<String, int> counts;
  final Set<String> viewerReactions;
  final ValueChanged<String> onToggle;
  final List<String> availableEmojis;
  final bool compact;

  static String labelForEmoji(String emoji) => switch (emoji) {
    '👍' => 'Like',
    '🚀' => 'Bullish',
    '🔥' => 'Fire',
    '🎯' => 'On Target',
    '💡' => 'Insightful',
    '👀' => 'Watching',
    '❤️' || '❤' => 'Love',
    _ => 'React',
  };

  @override
  Widget build(BuildContext context) {
    final theme = context.ui;
    final colors = theme.colors;
    final activeEntries = counts.entries.where((e) => e.value > 0).toList();
    final double trayWidth = (availableEmojis.length * 46.0 + 16.0).clamp(
      180.0,
      320.0,
    );

    return Wrap(
      spacing: context.sp(theme.spacing.xs),
      runSpacing: context.sp(theme.spacing.xs),
      crossAxisAlignment: WrapCrossAlignment.center,
      children: <Widget>[
        for (final entry in activeEntries)
          UiInteractive(
            key: ValueKey<String>('reaction-pill-${entry.key}'),
            semanticLabel:
                '${viewerReactions.contains(entry.key) ? 'Remove ' : ''}${labelForEmoji(entry.key)}, ${entry.value}',
            selected: viewerReactions.contains(entry.key),
            onTap: () => onToggle(entry.key),
            builder: (BuildContext ctx, UiInteractiveState state) {
              final bool mine = viewerReactions.contains(entry.key);
              final Color bg = mine
                  ? colors.primary.withValues(alpha: state.hovered ? 0.2 : 0.14)
                  : (state.hovered ? colors.surfaceHover : colors.surfaceMuted);
              final Color border = mine
                  ? colors.primary.withValues(alpha: 0.6)
                  : colors.border;
              return Container(
                padding: EdgeInsets.symmetric(
                  horizontal: ctx.sp(compact ? theme.spacing.xs + 2 : theme.spacing.sm),
                  vertical: ctx.sp(compact ? 3 : 5),
                ),
                decoration: BoxDecoration(
                  color: bg,
                  borderRadius: ctx.radius(theme.radii.pill),
                  border: Border.all(
                    color: border,
                    width: theme.borders.hairline,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      entry.key,
                      textScaler: TextScaler.noScaling,
                      style: TextStyle(
                        fontSize: ctx.sz(compact ? 12 : 14),
                        height: 1.1,
                      ),
                    ),
                    SizedBox(width: ctx.sp(4)),
                    Text(
                      '${entry.value}',
                      style: ctx.uiText.caption.copyWith(
                        color: mine ? colors.primary : colors.foreground,
                        fontWeight: FontWeight.w700,
                        fontFeatures: const <FontFeature>[
                          FontFeature.tabularFigures(),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        UiDropdownMenu(
          key: const ValueKey<String>('discussion-react-trigger'),
          axis: Axis.horizontal,
          width: context.sz(trayWidth),
          maxHeight: 64,
          size: UiSize.lg,
          semanticLabel: 'Add emoji reaction',
          items: <UiMenuItem>[
            for (final emoji in availableEmojis)
              UiMenuItem(
                label: emoji,
                leading: Text(
                  emoji,
                  textAlign: TextAlign.center,
                  textScaler: TextScaler.noScaling,
                  style: TextStyle(
                    fontSize: context.sz(theme.sizes.iconLg),
                    height: 1,
                  ),
                ),
                description: viewerReactions.contains(emoji)
                    ? 'Remove ${labelForEmoji(emoji)}'
                    : labelForEmoji(emoji),
                selected: viewerReactions.contains(emoji),
                onTap: () => onToggle(emoji),
              ),
          ],
          child: Container(
            padding: EdgeInsets.symmetric(
              horizontal: context.sp(
                activeEntries.isEmpty
                    ? (compact ? theme.spacing.xs + 4 : theme.spacing.sm + 2)
                    : (compact ? theme.spacing.xs + 2 : theme.spacing.sm),
              ),
              vertical: context.sp(compact ? 3 : 5),
            ),
            decoration: BoxDecoration(
              color: colors.surfaceMuted.withValues(alpha: 0.55),
              borderRadius: context.radius(theme.radii.pill),
              border: Border.all(
                color: colors.border,
                width: theme.borders.hairline,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(
                  Icons.add_reaction_outlined,
                  size: context.sz(compact ? 14 : 15),
                  color: colors.foregroundMuted,
                ),
                if (activeEntries.isEmpty) ...<Widget>[
                  SizedBox(width: context.sp(5)),
                  Text(
                    'React',
                    style: context.uiText.caption.copyWith(
                      color: colors.foregroundMuted,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Interactive embedded Poll card for Topic Discussions (e.g. sector votes,
/// expiry targets, or strategy debates).
class AppDiscussionPollCard extends StatelessWidget {
  const AppDiscussionPollCard({
    super.key,
    required this.question,
    required this.options,
    required this.totalVotes,
    this.selectedOptionId,
    this.isClosed = false,
    this.closesLabel,
    this.onVote,
  });

  final String question;
  final List<({String id, String label, int votes})> options;
  final int totalVotes;
  final String? selectedOptionId;
  final bool isClosed;
  final String? closesLabel;
  final ValueChanged<String>? onVote;

  @override
  Widget build(BuildContext context) {
    final theme = context.ui;
    final colors = theme.colors;
    final showResults = selectedOptionId != null || isClosed || totalVotes > 0;

    return UiCard(
      key: const ValueKey<String>('discussion-poll-card'),
      variant: UiCardVariant.outlined,
      padding: EdgeInsets.all(context.sp(theme.spacing.md)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(
                Icons.poll_outlined,
                size: context.sz(16),
                color: colors.info,
              ),
              UiGap.h(theme.spacing.xs),
              Expanded(
                child: Text(
                  question,
                  style: context.uiText.bodyStrong,
                ),
              ),
              if (isClosed)
                const UiBadge(
                  label: 'Closed',
                  size: UiSize.xs,
                  variant: UiBadgeVariant.outline,
                )
              else if (closesLabel != null)
                UiBadge(
                  label: closesLabel!,
                  size: UiSize.xs,
                  intent: UiIntent.info,
                  variant: UiBadgeVariant.soft,
                ),
            ],
          ),
          UiGap.v(theme.spacing.sm),
          for (final opt in options) ...<Widget>[
            Builder(
              builder: (ctx) {
                final bool selected = selectedOptionId == opt.id;
                final double ratio = totalVotes == 0
                    ? 0.0
                    : (opt.votes / totalVotes).clamp(0.0, 1.0);
                final int pct = (ratio * 100).round();
                return Padding(
                  padding: EdgeInsets.only(bottom: ctx.sp(theme.spacing.xs)),
                  child: UiInteractive(
                    enabled: !isClosed && onVote != null,
                    onTap: (!isClosed && onVote != null)
                        ? () => onVote!(opt.id)
                        : null,
                    selected: selected,
                    semanticLabel:
                        '${opt.label}, $pct percent, ${opt.votes} votes',
                    builder: (bCtx, state) => ClipRRect(
                      borderRadius: bCtx.radius(theme.radii.md),
                      child: Container(
                        constraints: const BoxConstraints(minHeight: 44),
                        decoration: BoxDecoration(
                          color: state.hovered
                              ? colors.surfaceHover
                              : colors.surfaceMuted.withValues(alpha: 0.45),
                          borderRadius: bCtx.radius(theme.radii.md),
                          border: Border.all(
                            color: selected ? colors.primary : colors.border,
                            width: selected
                                ? theme.borders.thick
                                : theme.borders.hairline,
                          ),
                        ),
                        child: Stack(
                          children: <Widget>[
                            if (showResults && ratio > 0)
                              Positioned.fill(
                                child: FractionallySizedBox(
                                  alignment: Alignment.centerLeft,
                                  widthFactor: ratio,
                                  child: ColoredBox(
                                    color: (selected
                                            ? colors.primary
                                            : colors.info)
                                        .withValues(alpha: 0.14),
                                  ),
                                ),
                              ),
                            Padding(
                              padding: EdgeInsets.symmetric(
                                horizontal: bCtx.sp(theme.spacing.sm),
                                vertical: bCtx.sp(theme.spacing.xs) + 2,
                              ),
                              child: Row(
                                children: <Widget>[
                                  Icon(
                                    selected
                                        ? Icons.check_circle_rounded
                                        : Icons.radio_button_unchecked_rounded,
                                    size: bCtx.sz(16),
                                    color: selected
                                        ? colors.primary
                                        : colors.foregroundSubtle,
                                  ),
                                  UiGap.h(theme.spacing.xs),
                                  Expanded(
                                    child: Text(
                                      opt.label,
                                      style: bCtx.uiText.body.copyWith(
                                        fontWeight: selected
                                            ? FontWeight.w700
                                            : FontWeight.w500,
                                        color: colors.foreground,
                                      ),
                                    ),
                                  ),
                                  if (showResults)
                                    Text(
                                      '$pct%',
                                      style: bCtx.uiText.caption.copyWith(
                                        fontWeight: FontWeight.w700,
                                        color: selected
                                            ? colors.primary
                                            : colors.foregroundMuted,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ],
          Text(
            '$totalVotes ${totalVotes == 1 ? 'vote' : 'votes'}'
            '${isClosed ? ' · Final results' : ' · Tap an option to vote'}',
            style: context.uiText.caption.copyWith(
              color: colors.foregroundSubtle,
            ),
          ),
        ],
      ),
    );
  }
}

/// Pro-trader structured Trade Setup card with automatic Risk:Reward (`1:X.XR`)
/// and risk/reward percentage calculations from Entry, Stop Loss, and Target.
class AppDiscussionTradeSetupCard extends StatelessWidget {
  const AppDiscussionTradeSetupCard({
    super.key,
    required this.ticker,
    required this.side,
    required this.entry,
    this.stopLoss,
    this.target,
    this.timeframe,
    this.onTickerTap,
  });

  final String ticker;
  final String side;
  final String entry;
  final String? stopLoss;
  final String? target;
  final String? timeframe;
  final VoidCallback? onTickerTap;

  double? _num(String? raw) {
    if (raw == null) return null;
    final clean = raw.replaceAll(RegExp(r'[^0-9.\-]'), '');
    return double.tryParse(clean);
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.ui;
    final colors = theme.colors;
    final bool isLong = side.toUpperCase() != 'SHORT';
    final double? entryVal = _num(entry);
    final double? slVal = _num(stopLoss);
    final double? tgtVal = _num(target);

    double? rr;
    double? riskPct;
    double? rewardPct;
    if (entryVal != null && entryVal > 0 && slVal != null && tgtVal != null) {
      final risk = (entryVal - slVal).abs();
      final reward = (tgtVal - entryVal).abs();
      if (risk > 0) {
        rr = reward / risk;
        riskPct = (risk / entryVal) * 100;
        rewardPct = (reward / entryVal) * 100;
      }
    }

    Widget levelCell(String label, String value, {Color? accent}) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Text(
          label,
          style: context.uiText.caption.copyWith(
            color: colors.foregroundSubtle,
          ),
        ),
        Text(
          value,
          style: context.uiText.bodyStrong.copyWith(
            color: accent ?? colors.foreground,
            fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
          ),
        ),
      ],
    );

    return UiCard(
      variant: UiCardVariant.outlined,
      padding: EdgeInsets.all(context.sp(theme.spacing.sm)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Wrap(
            spacing: context.sp(theme.spacing.xs),
            runSpacing: context.sp(theme.spacing.xxs),
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              UiInteractive(
                onTap: onTickerTap,
                builder: (_, _) => UiBadge(
                  label: '${side.toUpperCase()} \$$ticker',
                  intent: isLong ? UiIntent.bullish : UiIntent.bearish,
                  variant: UiBadgeVariant.solid,
                  size: UiSize.xs,
                ),
              ),
              if (timeframe != null && timeframe!.trim().isNotEmpty)
                UiBadge(
                  label: timeframe!.trim(),
                  icon: Icons.schedule_rounded,
                  variant: UiBadgeVariant.outline,
                  size: UiSize.xs,
                ),
              if (rr != null)
                UiBadge(
                  label: 'R:R 1 : ${rr.toStringAsFixed(2)}',
                  intent: rr >= 2.0 ? UiIntent.bullish : UiIntent.info,
                  variant: UiBadgeVariant.soft,
                  size: UiSize.xs,
                ),
            ],
          ),
          UiGap.v(theme.spacing.sm),
          Wrap(
            spacing: context.sp(theme.spacing.lg),
            runSpacing: context.sp(theme.spacing.xs),
            children: <Widget>[
              levelCell('Entry', entry),
              if (stopLoss != null && stopLoss!.trim().isNotEmpty)
                levelCell(
                  riskPct != null
                      ? 'Stop Loss (-${riskPct.toStringAsFixed(1)}%)'
                      : 'Stop Loss',
                  stopLoss!,
                  accent: colors.bearish,
                ),
              if (target != null && target!.trim().isNotEmpty)
                levelCell(
                  rewardPct != null
                      ? 'Target (+${rewardPct.toStringAsFixed(1)}%)'
                      : 'Target',
                  target!,
                  accent: colors.bullish,
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Compact thread telemetry strip (Views, Participants, Replies, Saved, Shares).
///
/// - On **mobile**, renders compact icon + tabular number only (with tooltips
///   and semantic labels) so all metrics fit neatly on a single row.
/// - On **tablet/desktop**, renders all metrics on a single line when space
///   permits; when 5 metrics must wrap, balances them into a **3:2** two-row
///   layout instead of leaving an orphaned `4:1` row.
class AppDiscussionStatsBar extends StatelessWidget {
  const AppDiscussionStatsBar({
    super.key,
    required this.viewsCount,
    required this.participantsCount,
    required this.repliesCount,
    required this.bookmarksCount,
    required this.sharesCount,
    this.alignment = WrapAlignment.start,
  });

  final int viewsCount;
  final int participantsCount;
  final int repliesCount;
  final int bookmarksCount;
  final int sharesCount;
  final WrapAlignment alignment;

  static String _plural(int count, String singular, String plural) =>
      count == 1 ? singular : plural;

  static double _measureTextWidth(
    String text,
    TextStyle style,
    TextScaler textScaler,
    TextDirection textDirection,
  ) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      maxLines: 1,
      textDirection: textDirection,
      textScaler: textScaler,
    )..layout();
    final double width = painter.width;
    painter.dispose();
    return width;
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.ui;
    final colors = theme.colors;
    final bool compactMobile = context.uiRes.isMobile;
    final double iconSize = context.sz(13);
    final double iconGap = context.sp(4);
    final double unitGap = context.sp(3);
    final double spacing = context.sp(
      compactMobile ? theme.spacing.sm + 2 : theme.spacing.sm + 4,
    );
    final double runSpacing = context.sp(theme.spacing.xs);
    final TextStyle valueStyle = context.uiText.caption.copyWith(
      color: colors.foreground,
      fontWeight: FontWeight.w600,
      fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
    );
    final TextStyle unitStyle = context.uiText.caption.copyWith(
      color: colors.foregroundSubtle,
      fontWeight: FontWeight.w500,
    );

    final List<({String id, IconData icon, String value, String unit})> entries =
        <({String id, IconData icon, String value, String unit})>[
          (
            id: 'views',
            icon: Icons.visibility_outlined,
            value: AppDiscussionUpvoteButton._compactCount(viewsCount),
            unit: _plural(viewsCount, 'view', 'views'),
          ),
          (
            id: 'participants',
            icon: Icons.people_outline_rounded,
            value: AppDiscussionUpvoteButton._compactCount(participantsCount),
            unit: _plural(participantsCount, 'participant', 'participants'),
          ),
          (
            id: 'replies',
            icon: Icons.chat_bubble_outline_rounded,
            value: AppDiscussionUpvoteButton._compactCount(repliesCount),
            unit: _plural(repliesCount, 'reply', 'replies'),
          ),
          (
            id: 'saved',
            icon: Icons.bookmark_border_rounded,
            value: AppDiscussionUpvoteButton._compactCount(bookmarksCount),
            unit: 'saved',
          ),
          if (sharesCount > 0)
            (
              id: 'shares',
              icon: Icons.repeat_rounded,
              value: AppDiscussionUpvoteButton._compactCount(sharesCount),
              unit: _plural(sharesCount, 'share', 'shares'),
            ),
        ];

    Widget buildStat(
      ({String id, IconData icon, String value, String unit}) item, {
      required bool compact,
    }) {
      final String fullLabel = '${item.value} ${item.unit}';
      final Widget content = Row(
        key: ValueKey<String>(
          compact
              ? 'discussion-stat-compact-${item.id}'
              : 'discussion-stat-${item.id}',
        ),
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(item.icon, size: iconSize, color: colors.foregroundSubtle),
          SizedBox(width: iconGap),
          Text(item.value, style: valueStyle),
          if (!compact) ...<Widget>[
            SizedBox(width: unitGap),
            Text(item.unit, style: unitStyle),
          ],
        ],
      );
      if (compact) {
        return Tooltip(
          message: fullLabel,
          child: Semantics(
            label: fullLabel,
            excludeSemantics: true,
            child: content,
          ),
        );
      }
      return Semantics(
        label: fullLabel,
        excludeSemantics: true,
        child: content,
      );
    }

    final AlignmentGeometry blockAlign = switch (alignment) {
      WrapAlignment.end => Alignment.centerRight,
      WrapAlignment.center => Alignment.center,
      _ => Alignment.centerLeft,
    };

    if (compactMobile) {
      return LayoutBuilder(
        builder: (BuildContext ctx, BoxConstraints constraints) {
          final bool expandToRight =
              constraints.maxWidth.isFinite && alignment == WrapAlignment.end;
          return Align(
            alignment: blockAlign,
            widthFactor: expandToRight ? null : 1.0,
            child: Wrap(
              key: const ValueKey<String>('discussion-stats-mobile-compact'),
              alignment: alignment,
              runAlignment: alignment,
              spacing: spacing,
              runSpacing: runSpacing,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: entries
                  .map((e) => buildStat(e, compact: true))
                  .toList(growable: false),
            ),
          );
        },
      );
    }

    if (entries.length != 5) {
      return LayoutBuilder(
        builder: (BuildContext ctx, BoxConstraints constraints) {
          final bool expandToRight =
              constraints.maxWidth.isFinite && alignment == WrapAlignment.end;
          return Align(
            alignment: blockAlign,
            widthFactor: expandToRight ? null : 1.0,
            child: Wrap(
              alignment: alignment,
              runAlignment: alignment,
              spacing: spacing,
              runSpacing: runSpacing,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: entries
                  .map((e) => buildStat(e, compact: false))
                  .toList(growable: false),
            ),
          );
        },
      );
    }

    final TextScaler textScaler = MediaQuery.textScalerOf(context);
    final TextDirection textDirection = Directionality.of(context);
    double singleLineWidth = spacing * (entries.length - 1);
    for (final item in entries) {
      singleLineWidth +=
          iconSize +
          iconGap +
          _measureTextWidth(item.value, valueStyle, textScaler, textDirection) +
          unitGap +
          _measureTextWidth(item.unit, unitStyle, textScaler, textDirection);
    }

    final CrossAxisAlignment columnAlign = switch (alignment) {
      WrapAlignment.end => CrossAxisAlignment.end,
      WrapAlignment.center => CrossAxisAlignment.center,
      _ => CrossAxisAlignment.start,
    };

    return LayoutBuilder(
      builder: (BuildContext ctx, BoxConstraints constraints) {
        final bool hasBoundedWidth = constraints.maxWidth.isFinite;
        final bool fitsSingleRow =
            !hasBoundedWidth || singleLineWidth <= constraints.maxWidth - 2;
        if (fitsSingleRow) {
          final Widget rowWrap = Wrap(
            key: const ValueKey<String>('discussion-stats-single-row'),
            alignment: alignment,
            runAlignment: alignment,
            spacing: spacing,
            runSpacing: runSpacing,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: entries
                .map((e) => buildStat(e, compact: false))
                .toList(growable: false),
          );
          if (!hasBoundedWidth) return rowWrap;
          return SizedBox(
            width: constraints.maxWidth,
            child: Align(alignment: blockAlign, child: rowWrap),
          );
        }
        // Balanced 3:2 split so 5 telemetry items never orphan into 4:1,
        // pinned flush to the requested horizontal edge across the full slot.
        final Widget balanced = Column(
          key: const ValueKey<String>('discussion-stats-balanced-3-2'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: columnAlign,
          children: <Widget>[
            Wrap(
              key: const ValueKey<String>('discussion-stats-row-top'),
              alignment: alignment,
              runAlignment: alignment,
              spacing: spacing,
              runSpacing: runSpacing,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: entries
                  .take(3)
                  .map((e) => buildStat(e, compact: false))
                  .toList(growable: false),
            ),
            SizedBox(height: runSpacing),
            Wrap(
              key: const ValueKey<String>('discussion-stats-row-bottom'),
              alignment: alignment,
              runAlignment: alignment,
              spacing: spacing,
              runSpacing: runSpacing,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: entries
                  .skip(3)
                  .map((e) => buildStat(e, compact: false))
                  .toList(growable: false),
            ),
          ],
        );
        if (!hasBoundedWidth) return balanced;
        return SizedBox(
          width: constraints.maxWidth,
          child: Align(alignment: blockAlign, child: balanced),
        );
      },
    );
  }
}

/// Realistic loading skeleton matching [AppDiscussionRowCard] geometry.
class AppDiscussionRowSkeleton extends StatelessWidget {
  const AppDiscussionRowSkeleton({super.key, this.twoLineExcerpt = true});

  final bool twoLineExcerpt;

  @override
  Widget build(BuildContext context) {
    final theme = context.ui;
    final narrow = MediaQuery.sizeOf(context).width < 460;
    return Semantics(
      label: 'Loading discussion',
      excludeSemantics: true,
      child: UiCard(
        variant: UiCardVariant.outlined,
        padding: EdgeInsets.all(context.sp(theme.spacing.md)),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            if (!narrow) ...<Widget>[
              UiSkeleton(
                width: context.sz(46),
                height: context.sz(54),
                borderRadius: context.radius(theme.radii.lg),
              ),
              UiGap.h(theme.spacing.md),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      UiSkeleton.badge(width: 58, height: 22),
                      UiGap.h(theme.spacing.xs),
                      UiSkeleton.badge(width: 56, height: 22),
                      UiGap.h(theme.spacing.xs),
                      UiSkeleton.badge(width: 88, height: 22),
                      const Spacer(),
                      UiSkeleton.badge(width: 30, height: 20),
                    ],
                  ),
                  UiGap.v(theme.spacing.sm),
                  FractionallySizedBox(
                    widthFactor: 0.78,
                    child: UiSkeleton(
                      height: context.sz(17),
                      borderRadius: context.radius(theme.radii.sm),
                    ),
                  ),
                  UiGap.v(theme.spacing.xs),
                  UiSkeleton.text(
                    height: context.sz(12),
                    lines: twoLineExcerpt ? 2 : 1,
                    spacing: context.sp(6),
                  ),
                  UiGap.v(theme.spacing.sm + 2),
                  Row(
                    children: <Widget>[
                      UiSkeleton.avatar(size: 20),
                      UiGap.h(theme.spacing.xs),
                      UiSkeleton(width: context.sz(88), height: context.sz(12)),
                      UiGap.h(theme.spacing.sm),
                      UiSkeleton(width: context.sz(34), height: context.sz(12)),
                      const Spacer(),
                      UiSkeleton(
                        width: context.sz(26),
                        height: context.sz(26),
                        circle: true,
                      ),
                      if (!narrow) ...<Widget>[
                        UiGap.h(theme.spacing.xs),
                        UiSkeleton.badge(width: 96, height: 28),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Loading skeleton matching a single discussion reply card.
class AppDiscussionReplySkeleton extends StatelessWidget {
  const AppDiscussionReplySkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = context.ui;
    return Semantics(
      label: 'Loading reply',
      excludeSemantics: true,
      child: UiCard(
        variant: UiCardVariant.outlined,
        padding: EdgeInsets.all(context.sp(theme.spacing.md)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                UiSkeleton.avatar(size: 28),
                UiGap.h(theme.spacing.xs),
                UiSkeleton(width: context.sz(110), height: context.sz(13)),
                UiGap.h(theme.spacing.sm),
                UiSkeleton(width: context.sz(56), height: context.sz(11)),
              ],
            ),
            UiGap.v(theme.spacing.sm),
            UiSkeleton.text(
              height: context.sz(12),
              lines: 2,
              spacing: context.sp(6),
            ),
            UiGap.v(theme.spacing.sm),
            Row(
              children: <Widget>[
                UiSkeleton.badge(width: 54, height: 28),
                UiGap.h(theme.spacing.xs),
                UiSkeleton.badge(width: 60, height: 28),
                UiGap.h(theme.spacing.xs),
                UiSkeleton.badge(width: 58, height: 28),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Full loading skeleton matching [CommunityDiscussionDetailView] layout.
class AppDiscussionDetailSkeleton extends StatelessWidget {
  const AppDiscussionDetailSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = context.ui;
    return Semantics(
      label: 'Loading discussion details',
      excludeSemantics: true,
      child: SingleChildScrollView(
        padding: EdgeInsets.all(context.sp(theme.spacing.md)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                UiSkeleton.badge(width: 88, height: 22),
                UiGap.h(theme.spacing.xs),
                UiSkeleton.badge(width: 64, height: 22),
                UiGap.h(theme.spacing.xs),
                UiSkeleton.badge(width: 56, height: 22),
                const Spacer(),
                UiSkeleton.badge(width: 34, height: 20),
              ],
            ),
            UiGap.v(theme.spacing.sm),
            FractionallySizedBox(
              alignment: Alignment.centerLeft,
              widthFactor: 0.85,
              child: UiSkeleton.heading(height: 22),
            ),
            UiGap.v(theme.spacing.sm),
            Row(
              children: <Widget>[
                UiSkeleton.avatar(size: 34),
                UiGap.h(theme.spacing.xs),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    UiSkeleton(width: context.sz(124), height: context.sz(13)),
                    UiGap.v(theme.spacing.xxs),
                    UiSkeleton(width: context.sz(84), height: context.sz(11)),
                  ],
                ),
                const Spacer(),
                UiSkeleton(
                  width: context.sz(30),
                  height: context.sz(30),
                  circle: true,
                ),
              ],
            ),
            UiGap.v(theme.spacing.md),
            UiCard(
              variant: UiCardVariant.outlined,
              padding: EdgeInsets.all(context.sp(theme.spacing.lg)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  UiSkeleton.text(
                    height: context.sz(14),
                    lines: 3,
                    spacing: context.sp(8),
                  ),
                  UiGap.v(theme.spacing.md),
                  Row(
                    children: <Widget>[
                      UiSkeleton.badge(width: 68, height: 26),
                      const Spacer(),
                      UiSkeleton(width: context.sz(140), height: context.sz(12)),
                    ],
                  ),
                  UiDivider(spacing: theme.spacing.md),
                  Wrap(
                    spacing: context.sp(theme.spacing.xs),
                    runSpacing: context.sp(theme.spacing.xs),
                    children: <Widget>[
                      UiSkeleton.badge(width: 58, height: 34),
                      UiSkeleton.badge(width: 72, height: 34),
                      UiSkeleton.badge(width: 88, height: 34),
                      UiSkeleton.badge(width: 108, height: 34),
                      UiSkeleton.badge(width: 82, height: 34),
                    ],
                  ),
                ],
              ),
            ),
            UiGap.v(theme.spacing.md),
            const AppDiscussionReplySkeleton(),
            UiGap.v(theme.spacing.sm),
            const AppDiscussionReplySkeleton(),
          ],
        ),
      ),
    );
  }
}

/// Moderator & Admin governance control strip rendered ONLY for verified admins.
class AppDiscussionAdminModBar extends StatelessWidget {
  const AppDiscussionAdminModBar({
    super.key,
    required this.isPinned,
    required this.isLocked,
    required this.isRemoved,
    required this.onTogglePin,
    required this.onToggleLock,
    required this.onMoveTopic,
    required this.onSetModNote,
    required this.onToggleVisibility,
    this.modLogCount = 0,
    this.onViewModLog,
  });

  final bool isPinned;
  final bool isLocked;
  final bool isRemoved;
  final VoidCallback onTogglePin;
  final VoidCallback onToggleLock;
  final VoidCallback onMoveTopic;
  final VoidCallback onSetModNote;
  final VoidCallback onToggleVisibility;
  final int modLogCount;
  final VoidCallback? onViewModLog;

  @override
  Widget build(BuildContext context) {
    final theme = context.ui;
    final colors = theme.colors;

    return UiCard(
      key: const ValueKey<String>('discussion-admin-mod-bar'),
      variant: UiCardVariant.outlined,
      padding: EdgeInsets.all(context.sp(theme.spacing.sm)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(
                Icons.admin_panel_settings_outlined,
                size: context.sz(16),
                color: colors.warning,
              ),
              UiGap.h(theme.spacing.xs),
              Text(
                'Moderator Controls',
                style: context.uiText.caption.copyWith(
                  color: colors.warning,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const Spacer(),
              if (onViewModLog != null && modLogCount > 0)
                UiButton(
                  label: 'Audit Log ($modLogCount)',
                  size: UiSize.xs,
                  variant: UiVariant.ghost,
                  rounded: true,
                  onPressed: onViewModLog,
                ),
            ],
          ),
          UiGap.v(theme.spacing.xs),
          Wrap(
            spacing: context.sp(theme.spacing.xs),
            runSpacing: context.sp(theme.spacing.xs),
            children: <Widget>[
              UiButton(
                key: const ValueKey<String>('admin-pin-discussion-btn'),
                label: isPinned ? 'Unpin' : 'Pin',
                leadingIcon: Icons.push_pin_outlined,
                size: UiSize.sm,
                rounded: true,
                variant: isPinned ? UiVariant.primary : UiVariant.outline,
                onPressed: onTogglePin,
              ),
              UiButton(
                key: const ValueKey<String>('admin-lock-discussion-btn'),
                label: isLocked ? 'Unlock' : 'Lock',
                leadingIcon: isLocked
                    ? Icons.lock_open_rounded
                    : Icons.lock_outline_rounded,
                size: UiSize.sm,
                rounded: true,
                intent: UiIntent.warning,
                variant: isLocked ? UiVariant.solid : UiVariant.outline,
                onPressed: onToggleLock,
              ),
              UiButton(
                key: const ValueKey<String>('admin-move-discussion-btn'),
                label: 'Move Topic',
                leadingIcon: Icons.drive_file_move_outlined,
                size: UiSize.sm,
                rounded: true,
                variant: UiVariant.outline,
                onPressed: onMoveTopic,
              ),
              UiButton(
                key: const ValueKey<String>('admin-mod-note-btn'),
                label: 'Mod Note',
                leadingIcon: Icons.campaign_outlined,
                size: UiSize.sm,
                rounded: true,
                variant: UiVariant.outline,
                onPressed: onSetModNote,
              ),
              UiButton(
                key: const ValueKey<String>('admin-moderate-visibility-btn'),
                label: isRemoved ? 'Restore' : 'Hide',
                leadingIcon: isRemoved
                    ? Icons.restore_from_trash_outlined
                    : Icons.visibility_off_outlined,
                size: UiSize.sm,
                rounded: true,
                intent: isRemoved ? UiIntent.success : UiIntent.danger,
                variant: UiVariant.outline,
                onPressed: onToggleVisibility,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
