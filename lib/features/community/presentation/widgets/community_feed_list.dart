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

/// Renders a Twitter/Threads-grade flat feed timeline with hairline dividers and
/// continuous vertical thread-lines between posts.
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

  /// Wraps the feed column inside a sleek Threads-style rounded outlined inner
  /// frame while preserving full lazy virtualization.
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
  final EdgeInsetsGeometry? padding;
  final Widget? emptyState;

  @override
  Widget build(BuildContext context) {
    final double topEdgeOffset = (padding is EdgeInsets)
        ? (padding as EdgeInsets).top
        : 0.0;
    final bool effectiveLoading =
        isLoading || (repository?.isLoading == true && posts.isEmpty);

    // If loading and no posts yet, render a list of stunning post skeletons below the header!
    if (effectiveLoading && posts.isEmpty) {
      Widget skeletonList = UiLazyList(
        controller: controller,
        padding: padding ?? EdgeInsets.zero,
        headerBuilder: header == null ? null : (_) => header!,
        itemCount: 3,
        itemBuilder: (BuildContext ctx, int index) {
          return Padding(
            padding: EdgeInsets.symmetric(vertical: ctx.sp(ctx.ui.spacing.xs)),
            child: CommunityPostCardSkeleton(hasMedia: index % 2 == 0),
          );
        },
      );
      if (onRefresh != null) {
        skeletonList = RefreshIndicator(
          edgeOffset: topEdgeOffset,
          onRefresh: onRefresh!,
          child: skeletonList,
        );
      }
      return skeletonList;
    }

    if (posts.isEmpty && header == null) {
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

      if (onRefresh != null) {
        return RefreshIndicator(
          edgeOffset: topEdgeOffset,
          onRefresh: onRefresh!,
          child: ListView(
            controller: controller,
            padding: padding,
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
          children: <Widget>[empty, const UiDivider(spacing: 0), previewAd],
        );
      }
      return empty;
    }

    if (posts.isEmpty && header != null) {
      final empty =
          emptyState ??
          const CommunityEmptyState(
            icon: Icons.chat_bubble_outline_rounded,
            title: 'No posts in this feed yet',
            message:
                'Be the first to share a thesis, trade setup or market insight.',
          );

      final emptyContent = ListView(
        controller: controller,
        padding: padding,
        physics: const AlwaysScrollableScrollPhysics(),
        children: <Widget>[
          header!,
          SizedBox(height: context.sp(context.ui.spacing.md)),
          empty,
          if (showAdvertisements) ...<Widget>[
            const UiDivider(spacing: 0),
            const AdSlot(
              placement: AdPlacement.feedInline,
              contentReady: false,
              previewContentReady: true,
            ),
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

    final Widget? footer = repository != null && posts.isNotEmpty
        ? Padding(
            padding: EdgeInsets.symmetric(
              vertical: context.sp(context.ui.spacing.lg),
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
                        UiGap.h(context.ui.spacing.xs),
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
      padding: padding ?? EdgeInsets.zero,
      headerBuilder: header == null ? null : (_) => header!,
      itemCount: posts.length,
      itemBuilder: (BuildContext ctx, int index) {
        final post = posts[index];
        final bool isBoundary = (index + 1) % 5 == 0;
        final bool isShortTail = posts.length < 5 && index == posts.length - 1;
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
        final bool isFirst = index == 0;
        final bool isLast = index == posts.length - 1;
        final UiTheme itemTheme = ctx.ui;
        final Color frameBorderColor = itemTheme.colors.border.withValues(
          alpha: 0.72,
        );
        final double frameRadius = ctx.sz(20);
        final double horizontalInset = framed
            ? ctx.sp(
                ctx.uiRes.isMobile
                    ? itemTheme.spacing.xs
                    : itemTheme.spacing.sm,
              )
            : 0.0;

        Widget postEntry = Column(
          children: [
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
            if (adSlot != null) ...[const UiDivider(spacing: 0), adSlot],
          ],
        );

        if (framed) {
          final BorderRadius itemRadius = BorderRadius.vertical(
            top: isFirst ? Radius.circular(frameRadius) : Radius.zero,
            bottom: isLast ? Radius.circular(frameRadius) : Radius.zero,
          );
          final BorderSide side = BorderSide(
            color: frameBorderColor,
            width: itemTheme.borders.hairline,
          );
          postEntry = Padding(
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
                color: itemTheme.colors.surface,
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
                child: postEntry,
              ),
            ),
          );
        }

        return Column(
          children: <Widget>[
            postEntry,
            if (isLast && footer != null) footer,
          ],
        );
      },
    );

    if (onRefresh != null) {
      list = RefreshIndicator(
        edgeOffset: topEdgeOffset,
        onRefresh: onRefresh!,
        child: list,
      );
    }

    return list;
  }
}
