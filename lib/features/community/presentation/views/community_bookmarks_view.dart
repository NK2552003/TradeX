import 'dart:async' show unawaited;

import 'package:flutter/material.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart' hide CommunityPostCard;
// ignore: unnecessary_import
import 'package:alphajournal/core/flutter-ui/flutter_ui.dart';
import 'package:alphajournal/features/community/data/community_repository.dart';
import 'package:alphajournal/features/community/models/community_models.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_widgets.dart';

/// Private Bookmarks view where saved posts and signals are archived.
/// Uses the exact same unified [CommunityFeedList] + [CommunityPostCardVariant.feed]
/// frame and hairline-separated post cards as the primary Community Feed.
class CommunityBookmarksView extends StatefulWidget {
  const CommunityBookmarksView({
    super.key,
    required this.repository,
    required this.currentUser,
    this.onPostTap,
    this.onAuthorTap,
    this.onOpenRef,
    this.onTagTap,
  });

  final CommunityRepository repository;
  final CommunityAuthor currentUser;
  final ValueChanged<CommunityPost>? onPostTap;
  final ValueChanged<CommunityAuthor>? onAuthorTap;
  final ValueChanged<AppLinkRef>? onOpenRef;
  final ValueChanged<String>? onTagTap;

  @override
  State<CommunityBookmarksView> createState() => _CommunityBookmarksViewState();
}

class _CommunityBookmarksViewState extends State<CommunityBookmarksView> {
  int _selectedFilter =
      0; // 0: All, 1: Setups, 2: Notes, 3: Journal, 4: Strategies

  @override
  void initState() {
    super.initState();
    widget.repository.addListener(_onDataChanged);
    unawaited(widget.repository.ensureBookmarksLoaded());
  }

  @override
  void dispose() {
    widget.repository.removeListener(_onDataChanged);
    super.dispose();
  }

  void _onDataChanged() => setState(() {});

  Future<void> _refresh() async {
    try {
      await widget.repository.ensureBookmarksLoaded(force: true);
    } catch (e) {
      if (mounted) {
        UiToast.error(context, title: 'Refresh failed', message: '$e');
      }
      return;
    }
    if (mounted && widget.repository.refreshError != null) {
      UiToast.error(
        context,
        title: 'Refresh failed',
        message: widget.repository.refreshError!,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final UiTheme theme = context.ui;
    final bool isMobile = context.uiRes.isMobile;
    final List<CommunityPost> bookmarked = widget.repository.bookmarkedPosts;

    if (widget.repository.isLoading && bookmarked.isEmpty) {
      return UiSkeleton.page(
        title: 'Bookmarks',
        subtitle: 'Loading your private saved posts and records',
        showTabs: true,
        cardCount: 4,
      );
    }

    final List<CommunityPost> filtered = bookmarked.where((CommunityPost p) {
      if (_selectedFilter == 1) {
        return p.tradeSetup != null;
      }
      if (_selectedFilter == 2) {
        return p.attachment?.source.title.toLowerCase().contains('note') ??
            false;
      }
      if (_selectedFilter == 3) {
        return p.attachment?.source.title.toLowerCase().contains('journal') ??
            false;
      }
      if (_selectedFilter == 4) {
        return p.attachment?.source.title.toLowerCase().contains('strategy') ??
            false;
      }
      return true;
    }).toList();

    final Widget headerBlock = Padding(
      padding: EdgeInsets.fromLTRB(
        isMobile ? context.sp(theme.spacing.md) : context.sp(theme.spacing.sm),
        context.sp(theme.spacing.sm),
        isMobile ? context.sp(theme.spacing.md) : context.sp(theme.spacing.sm),
        context.sp(theme.spacing.sm),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Row(
            children: <Widget>[
              Text(
                'Bookmarks',
                style: context.uiText.title.copyWith(
                  fontWeight: FontWeight.w800,
                  color: theme.colors.foreground,
                ),
              ),
              const Spacer(),
              if (bookmarked.isNotEmpty)
                UiButton(
                  label: 'Clear all',
                  variant: UiVariant.ghost,
                  size: UiSize.sm,
                  expandOnMobile: false,
                  onPressed: () {
                    for (final CommunityPost p in List<CommunityPost>.from(
                      bookmarked,
                    )) {
                      widget.repository.toggleBookmark(p.id);
                    }
                    UiToast.show(
                      context,
                      title: 'Bookmarks Cleared',
                      message: 'All bookmarked posts were removed.',
                      intent: UiIntent.info,
                    );
                  },
                ),
            ],
          ),
          SizedBox(height: context.sp(theme.spacing.sm)),
          CommunityPillTabBar(
            tabs: <String>[
              'All (${bookmarked.length})',
              'Setups',
              'Notes',
              'Journal',
              'Strategies',
            ],
            selectedIndex: _selectedFilter,
            onChanged: (int idx) => setState(() => _selectedFilter = idx),
          ),
          SizedBox(height: context.sp(theme.spacing.sm)),
          const UiCallout(
            title: 'Private Saves',
            message:
                'Bookmarks are private. Only you can view your saved setups and notes.',
            intent: UiIntent.info,
          ),
        ],
      ),
    );

    final Widget feed = CommunityFeedList(
      key: const ValueKey<String>('community-bookmarks-feed-list'),
      posts: filtered,
      repository: widget.repository,
      currentUser: widget.currentUser,
      framed: true,
      showAdvertisements: false,
      header: headerBlock,
      onRefresh: _refresh,
      onPostTap: widget.onPostTap,
      onAuthorTap: widget.onAuthorTap,
      onOpenRef: widget.onOpenRef,
      onTagTap: widget.onTagTap,
      emptyState: const CommunityEmptyState(
        icon: Icons.bookmark_border_rounded,
        title: 'No bookmarks found',
        message:
            'Tap the bookmark icon on any trade setup or post to save it here for quick reference.',
      ),
    );

    if (isMobile) {
      return feed;
    }

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: context.sz(700)),
        child: feed,
      ),
    );
  }
}
