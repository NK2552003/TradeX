import 'package:flutter/material.dart';
import 'package:alphajournal/core/ads/ad_config.dart';
import 'package:alphajournal/core/ads/ad_slot.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart' hide CommunityPostCard;
// ignore: unnecessary_import
import 'package:alphajournal/core/flutter-ui/flutter_ui.dart';
import 'package:alphajournal/features/community/data/community_repository.dart';
import 'package:alphajournal/features/community/models/community_models.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_design.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_post_card.dart';

/// Renders a Threads-grade feed timeline inside a transparent outlined frame:
/// - Optional [header] (e.g. composer trigger card) renders cleanly ABOVE the
///   rounded container and smoothly collapses as the user scrolls down.
/// - The top arch of the outlined container stays pinned while posts scroll
///   inside it; short feeds shrink tightly to their content height, and tall
///   feeds animate the bottom rounded border closed when reaching the end.
class CommunityFeedList extends StatelessWidget {
  const CommunityFeedList({
    super.key,
    required this.posts,
    this.header,
    this.controller,
    this.repository,
    this.currentUser,
    this.isLoading = false,
    this.showAdvertisements = false,
    this.framed = true,
    this.onPostTap,
    this.onLike,
    this.onRepost,
    this.onBookmark,
    this.onAuthorTap,
    this.onTagTap,
    this.onOpenRef,
    this.onQuote,
    this.onRefresh,
    this.onScrolledPastHeaderChanged,
    this.inlineCarouselBuilder,
    this.inlineCarouselAfterIndex = 1,
    this.padding,
    this.emptyState,
  });

  final List<CommunityPost> posts;
  final Widget? header;
  final ScrollController? controller;
  final CommunityRepository? repository;
  final CommunityAuthor? currentUser;
  final bool isLoading;
  final bool showAdvertisements;

  /// Wraps the feed inside the Threads-style outlined scroll frame.
  final bool framed;
  final ValueChanged<CommunityPost>? onPostTap;
  final ValueChanged<String>? onLike;
  final ValueChanged<String>? onRepost;
  final ValueChanged<String>? onBookmark;
  final ValueChanged<CommunityAuthor>? onAuthorTap;
  final ValueChanged<String>? onTagTap;
  final ValueChanged<AppLinkRef>? onOpenRef;
  final ValueChanged<CommunityPost>? onQuote;
  final Future<void> Function()? onRefresh;

  /// Fires when the feed scrolls down past the top header threshold (`true`) or
  /// returns back to the top (`false`). Used on desktop to reveal the floating
  /// `+` Create Post button while the top composer starter collapses away.
  final ValueChanged<bool>? onScrolledPastHeaderChanged;

  /// Optional inline discovery carousel (e.g. "Suggested for you") injected
  /// after [inlineCarouselAfterIndex] (or after the final post if fewer exist).
  final WidgetBuilder? inlineCarouselBuilder;
  final int inlineCarouselAfterIndex;
  final EdgeInsetsGeometry? padding;
  final Widget? emptyState;

  double _resolveFramedBottomInset(BuildContext context, UiTheme theme) {
    final bool isMobile = context.uiRes.isMobile;
    final EdgeInsets mediaPad = MediaQuery.paddingOf(context);
    return mediaPad.bottom +
        context.sp(isMobile ? theme.spacing.md : theme.spacing.lg);
  }

  Widget _buildFramedShell(
    BuildContext context, {
    required UiTheme theme,
    required double maxHeight,
    required double bottomInset,
    required bool shrinkToContent,
    required Widget? outerHeader,
    required Widget innerScrollable,
  }) {
    final bool isMobile = context.uiRes.isMobile;
    final EdgeInsets resolvedPad =
        padding?.resolve(Directionality.of(context)) ?? EdgeInsets.zero;
    final EdgeInsets mediaPad = MediaQuery.paddingOf(context);
    final double topOffset = mediaPad.top + resolvedPad.top;
    // On mobile screens, attach the feed edge-to-edge full width with clean
    // horizontal hairline dividers rather than framing inside side margins.
    final double leftInset = isMobile
        ? 0.0
        : (resolvedPad.left > 0
              ? resolvedPad.left
              : context.sp(theme.spacing.sm));
    final double rightInset = isMobile
        ? 0.0
        : (resolvedPad.right > 0
              ? resolvedPad.right
              : context.sp(theme.spacing.sm));

    return _CollapsibleHeaderFramedShell(
      topOffset: topOffset,
      leftInset: leftInset,
      rightInset: rightInset,
      bottomInset: bottomInset,
      maxHeight: maxHeight,
      shrinkToContent: shrinkToContent,
      header: outerHeader,
      onScrolledPastHeaderChanged: onScrolledPastHeaderChanged,
      innerScrollable: innerScrollable,
    );
  }

  @override
  Widget build(BuildContext context) {
    final UiTheme theme = context.ui;
    final bool isMobile = context.uiRes.isMobile;
    final EdgeInsets resolvedPad =
        padding?.resolve(Directionality.of(context)) ?? EdgeInsets.zero;
    final EdgeInsets mediaPad = MediaQuery.paddingOf(context);
    final double topEdgeOffset = mediaPad.top + resolvedPad.top;
    final double unframedBottomInset =
        mediaPad.bottom +
        (resolvedPad.bottom > 0
            ? resolvedPad.bottom
            : context.sp(theme.spacing.xl));
    final bool effectiveLoading =
        isLoading || (repository?.isLoading == true && posts.isEmpty);

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        // On mobile screens, never use a sticky/clipped scroll frame: let the
        // entire feed (tabs, composer, posts) scroll freely behind the floating
        // translucent header and bottom dock.
        final bool useStickyFrame =
            !isMobile &&
            framed &&
            constraints.hasBoundedHeight &&
            constraints.maxHeight > 220;
        final bool showHeaderAboveFrame =
            useStickyFrame && header != null && constraints.maxHeight >= 340;
        final double framedBottomInset = useStickyFrame
            ? _resolveFramedBottomInset(context, theme)
            : 0.0;
        final EdgeInsetsGeometry innerScrollPadding = useStickyFrame
            ? EdgeInsets.only(bottom: framedBottomInset)
            : (isMobile
                  ? EdgeInsets.only(
                      top: topEdgeOffset,
                      bottom: unframedBottomInset,
                    )
                  : EdgeInsets.fromLTRB(
                      resolvedPad.left,
                      topEdgeOffset,
                      resolvedPad.right,
                      unframedBottomInset,
                    ));
        // UiLazyList wraps its sliver content in SliverSafeArea, so adding the
        // media top inset here would place the same inset twice.
        final EdgeInsetsGeometry lazyListPadding = !useStickyFrame
            ? (isMobile
                  ? EdgeInsets.only(
                      top: resolvedPad.top,
                      bottom: unframedBottomInset,
                    )
                  : EdgeInsets.fromLTRB(
                      resolvedPad.left,
                      resolvedPad.top,
                      resolvedPad.right,
                      unframedBottomInset,
                    ))
            : innerScrollPadding;

        // 1. Loading skeletons
        if (effectiveLoading && posts.isEmpty) {
          Widget skeletonList = UiLazyList(
            controller: controller,
            shrinkWrap: useStickyFrame,
            padding: lazyListPadding,
            headerBuilder: (!showHeaderAboveFrame && header != null)
                ? (_) => header!
                : null,
            itemCount: 3,
            itemBuilder: (BuildContext ctx, int index) {
              return Column(
                children: <Widget>[
                  if (index > 0) const UiDivider(spacing: 0),
                  Padding(
                    padding: EdgeInsets.symmetric(
                      vertical: ctx.sp(ctx.ui.spacing.xs),
                    ),
                    child: CommunityPostCardSkeleton(hasMedia: index % 2 == 0),
                  ),
                ],
              );
            },
          );
          if (onRefresh != null) {
            skeletonList = RefreshIndicator(
              edgeOffset: useStickyFrame ? 0 : topEdgeOffset,
              onRefresh: onRefresh!,
              child: skeletonList,
            );
          }
          if (useStickyFrame) {
            return _buildFramedShell(
              context,
              theme: theme,
              maxHeight: constraints.maxHeight,
              bottomInset: framedBottomInset,
              shrinkToContent: true,
              outerHeader: showHeaderAboveFrame ? header : null,
              innerScrollable: skeletonList,
            );
          }
          return skeletonList;
        }

        // 2. Empty feed
        if (posts.isEmpty) {
          final empty =
              emptyState ??
              const CommunityEmptyState(
                icon: Icons.chat_bubble_outline_rounded,
                title: 'No posts in this feed yet',
                message:
                    'Be the first to share a thesis, trade setup or market insight.',
              );
          final Widget? previewAd = showAdvertisements
              ? const AdSlot(
                  placement: AdPlacement.feedInline,
                  contentReady: false,
                  previewContentReady: true,
                )
              : null;

          if (useStickyFrame) {
            Widget emptyScrollable = ListView(
              controller: controller,
              shrinkWrap: true,
              padding: EdgeInsets.only(bottom: framedBottomInset),
              physics: const AlwaysScrollableScrollPhysics(),
              children: <Widget>[
                if (!showHeaderAboveFrame && header != null) header!,
                empty,
                if (previewAd != null) ...<Widget>[
                  const UiDivider(spacing: 0),
                  previewAd,
                ],
              ],
            );
            if (onRefresh != null) {
              emptyScrollable = RefreshIndicator(
                edgeOffset: 0,
                onRefresh: onRefresh!,
                child: emptyScrollable,
              );
            }
            return _buildFramedShell(
              context,
              theme: theme,
              maxHeight: constraints.maxHeight,
              bottomInset: framedBottomInset,
              shrinkToContent: true,
              outerHeader: showHeaderAboveFrame ? header : null,
              innerScrollable: emptyScrollable,
            );
          }

          if (header == null) {
            if (onRefresh != null) {
              return RefreshIndicator(
                edgeOffset: topEdgeOffset,
                onRefresh: onRefresh!,
                child: ListView(
                  controller: controller,
                  padding: innerScrollPadding,
                  physics: const AlwaysScrollableScrollPhysics(),
                  children: <Widget>[
                    empty,
                    if (previewAd != null) ...<Widget>[
                      const UiDivider(spacing: 0),
                      previewAd,
                    ],
                  ],
                ),
              );
            }
            if (previewAd != null) {
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  empty,
                  const UiDivider(spacing: 0),
                  previewAd,
                ],
              );
            }
            return empty;
          }

          final emptyContent = ListView(
            controller: controller,
            padding: innerScrollPadding,
            physics: const AlwaysScrollableScrollPhysics(),
            children: <Widget>[
              header!,
              SizedBox(height: context.sp(theme.spacing.md)),
              empty,
              if (previewAd != null) ...<Widget>[
                const UiDivider(spacing: 0),
                previewAd,
              ],
            ],
          );

          if (onRefresh != null) {
            return RefreshIndicator(
              edgeOffset: topEdgeOffset,
              onRefresh: onRefresh!,
              child: emptyContent,
            );
          }
          return emptyContent;
        }

        // 3. Populated feed
        // Only hug content height for very short feeds (1–3 items). Larger
        // feeds fill the viewport and must keep viewport virtualization active
        // instead of forcing eager layout via shrinkWrap.
        final bool shrinkToContent = useStickyFrame && posts.length <= 3;
        final Widget? footer = repository != null && posts.isNotEmpty
            ? Padding(
                padding: EdgeInsets.symmetric(
                  vertical: context.sp(theme.spacing.lg),
                ),
                child: Center(
                  child: repository!.isLoadingMore
                      ? Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            SizedBox(
                              width: context.sz(16),
                              height: context.sz(16),
                              child: const UiSkeleton(width: 16, height: 16),
                            ),
                            UiGap.h(theme.spacing.xs),
                            Text(
                              'Loading older threads...',
                              style: context.uiText.caption.copyWith(
                                color: context.uiColors.foregroundMuted,
                              ),
                            ),
                          ],
                        )
                      : (!repository!.hasMorePosts
                            ? Text(
                                "You're all caught up",
                                style: context.uiText.caption.copyWith(
                                  color: context.uiColors.foregroundSubtle,
                                  fontWeight: FontWeight.w500,
                                ),
                              )
                            : const SizedBox.shrink()),
                ),
              )
            : null;

        Widget list = UiLazyList(
          controller: controller,
          shrinkWrap: shrinkToContent,
          padding: lazyListPadding,
          headerBuilder: (!showHeaderAboveFrame && header != null)
              ? (_) => header!
              : null,
          itemCount: posts.length,
          itemBuilder: (BuildContext ctx, int index) {
            final post = posts[index];
            final bool isFirst = index == 0;
            final bool isLast = index == posts.length - 1;
            final bool isBoundary = (index + 1) % 5 == 0;
            final bool isShortTail = posts.length < 5 && isLast;
            Widget? adSlot;
            if (showAdvertisements && isBoundary) {
              final int occurrence = (index + 1) ~/ 5;
              final slice = posts.sublist(index - 4, index + 1);
              final bool sliceReady = slice.every(
                (p) =>
                    p.isPublic &&
                    p.moderationStatus.trim().toLowerCase() == 'approved',
              );
              adSlot = AdSlot(
                key: ValueKey<String>('feed-ad-$occurrence'),
                placement: occurrence.isOdd
                    ? AdPlacement.feedInline
                    : AdPlacement.feedFooter,
                occurrence: occurrence,
                contentReady: sliceReady,
                previewContentReady: true,
              );
            } else if (showAdvertisements && isShortTail) {
              adSlot = const AdSlot(
                placement: AdPlacement.feedInline,
                contentReady: false,
                previewContentReady: true,
              );
            }

            final int effectiveCarouselIndex = posts.isEmpty
                ? -1
                : inlineCarouselAfterIndex.clamp(0, posts.length - 1);
            final Widget? inlineCarousel =
                inlineCarouselBuilder != null &&
                    index == effectiveCarouselIndex
                ? inlineCarouselBuilder!(ctx)
                : null;

            final Widget postEntry = Column(
              children: <Widget>[
                if (!isFirst) const UiDivider(spacing: 0),
                CommunityPostCard(
                  key: ValueKey<String>(post.id),
                  post: post,
                  variant: CommunityPostCardVariant.feed,
                  repository: repository,
                  currentUser: currentUser,
                  onTap: () => onPostTap?.call(post),
                  onLike: () => onLike?.call(post.id),
                  onRepost: () => onRepost?.call(post.id),
                  onBookmark: () => onBookmark?.call(post.id),
                  onAuthorTap: onAuthorTap,
                  onTagTap: onTagTap,
                  onOpenRef: onOpenRef,
                  onQuote: onQuote,
                ),
                ?inlineCarousel,
                if (adSlot != null) ...<Widget>[
                  const UiDivider(spacing: 0),
                  adSlot,
                ],
                if (isLast && footer != null) footer,
              ],
            );

            // Fallback per-item border only when inside an unbounded parent.
            if (framed && !useStickyFrame) {
              final UiTheme itemTheme = ctx.ui;
              final Color frameBorderColor = itemTheme.colors.border.withValues(
                alpha: 0.72,
              );
              final BorderSide side = BorderSide(
                color: frameBorderColor,
                width: itemTheme.borders.hairline,
              );
              if (ctx.uiRes.isMobile) {
                return DecoratedBox(
                  key: isFirst
                      ? const ValueKey<String>('community-feed-inner-frame')
                      : null,
                  decoration: BoxDecoration(
                    color: Colors.transparent,
                    border: Border(
                      top: isFirst ? side : BorderSide.none,
                    ),
                  ),
                  child: postEntry,
                );
              }
              final double frameRadius = ctx.sz(20);
              final double horizontalInset = ctx.sp(itemTheme.spacing.sm);
              final BorderRadius itemRadius = BorderRadius.vertical(
                top: isFirst ? Radius.circular(frameRadius) : Radius.zero,
                bottom: isLast ? Radius.circular(frameRadius) : Radius.zero,
              );
              return Padding(
                padding: EdgeInsets.only(
                  left: horizontalInset,
                  right: horizontalInset,
                  top: isFirst ? ctx.sp(itemTheme.spacing.xs) : 0,
                ),
                child: DecoratedBox(
                  key: isFirst
                      ? const ValueKey<String>('community-feed-inner-frame')
                      : null,
                  decoration: BoxDecoration(
                    color: Colors.transparent,
                    borderRadius: itemRadius,
                    border: Border(
                      left: side,
                      right: side,
                      top: isFirst ? side : BorderSide.none,
                      bottom: isLast ? side : BorderSide.none,
                    ),
                  ),
                  child: ClipRRect(
                    borderRadius: itemRadius,
                    clipBehavior: Clip.hardEdge,
                    child: postEntry,
                  ),
                ),
              );
            }

            return postEntry;
          },
        );

        if (onRefresh != null) {
          list = RefreshIndicator(
            edgeOffset: useStickyFrame ? 0 : topEdgeOffset,
            onRefresh: onRefresh!,
            child: list,
          );
        }

        if (useStickyFrame) {
          return _buildFramedShell(
            context,
            theme: theme,
            maxHeight: constraints.maxHeight,
            bottomInset: framedBottomInset,
            shrinkToContent: shrinkToContent,
            outerHeader: showHeaderAboveFrame ? header : null,
            innerScrollable: list,
          );
        }

        if (onScrolledPastHeaderChanged != null) {
          return NotificationListener<ScrollNotification>(
            onNotification: (ScrollNotification n) {
              if (n.depth == 0 && n.metrics.axis == Axis.vertical) {
                onScrolledPastHeaderChanged!(n.metrics.pixels > 44);
              }
              return false;
            },
            child: list,
          );
        }

        return list;
      },
    );
  }
}

/// Keeps [header] outside & above the rounded outlined container at the top of
/// the feed, smoothly collapses it away when the user scrolls down past the
/// threshold (with hysteresis to avoid bounce), and notifies the parent so
/// desktop views can display the floating `+` create-post button.
class _CollapsibleHeaderFramedShell extends StatefulWidget {
  const _CollapsibleHeaderFramedShell({
    required this.topOffset,
    required this.leftInset,
    required this.rightInset,
    required this.bottomInset,
    required this.maxHeight,
    required this.shrinkToContent,
    required this.header,
    required this.onScrolledPastHeaderChanged,
    required this.innerScrollable,
  });

  final double topOffset;
  final double leftInset;
  final double rightInset;
  final double bottomInset;
  final double maxHeight;
  final bool shrinkToContent;
  final Widget? header;
  final ValueChanged<bool>? onScrolledPastHeaderChanged;
  final Widget innerScrollable;

  @override
  State<_CollapsibleHeaderFramedShell> createState() =>
      _CollapsibleHeaderFramedShellState();
}

class _CollapsibleHeaderFramedShellState
    extends State<_CollapsibleHeaderFramedShell> {
  bool _scrolledDown = false;

  void _handleScrollMetrics(ScrollMetrics metrics) {
    if (metrics.axis != Axis.vertical) return;
    final double minScrollableExtent = widget.header != null ? 140.0 : 60.0;
    if (!_scrolledDown) {
      if (metrics.maxScrollExtent >= minScrollableExtent &&
          metrics.pixels > 44) {
        if (mounted) {
          setState(() => _scrolledDown = true);
          widget.onScrolledPastHeaderChanged?.call(true);
        }
      }
    } else if (metrics.pixels <= 8) {
      if (mounted) {
        setState(() => _scrolledDown = false);
        widget.onScrolledPastHeaderChanged?.call(false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final UiTheme theme = context.ui;
    final Duration duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 160);
    final double availableHeight = (widget.maxHeight - widget.topOffset).clamp(
      120.0,
      double.infinity,
    );

    final Widget frame = RepaintBoundary(
      child: NotificationListener<ScrollNotification>(
        onNotification: (ScrollNotification n) {
          if (n.depth == 0) _handleScrollMetrics(n.metrics);
          return false;
        },
        child: CommunityScrollFramedContainer(
          frameKey: const ValueKey<String>('community-feed-inner-frame'),
          bottomInsetWhenClosed: widget.bottomInset,
          initiallyClosedBottom: widget.shrinkToContent,
          child: MediaQuery.removePadding(
            context: context,
            removeTop: true,
            removeBottom: true,
            child: widget.innerScrollable,
          ),
        ),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        if (widget.topOffset > 0) SizedBox(height: widget.topOffset),
        if (widget.header != null)
          RepaintBoundary(
            child: ClipRect(
              child: AnimatedAlign(
                alignment: Alignment.topCenter,
                duration: duration,
                curve: Curves.easeOutCubic,
                heightFactor: _scrolledDown ? 0.0 : 1.0,
                child: AnimatedOpacity(
                  duration: duration,
                  curve: Curves.easeOutCubic,
                  opacity: _scrolledDown ? 0.0 : 1.0,
                  child: Padding(
                    padding: EdgeInsets.only(
                      left: widget.leftInset,
                      right: widget.rightInset,
                      bottom: context.sp(theme.spacing.xs),
                    ),
                    child: widget.header!,
                  ),
                ),
              ),
            ),
          ),
        if (widget.shrinkToContent)
          Flexible(
            fit: FlexFit.loose,
            child: Padding(
              padding: EdgeInsets.only(
                left: widget.leftInset,
                right: widget.rightInset,
              ),
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: availableHeight),
                child: frame,
              ),
            ),
          )
        else
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(
                left: widget.leftInset,
                right: widget.rightInset,
              ),
              child: frame,
            ),
          ),
      ],
    );
  }
}
