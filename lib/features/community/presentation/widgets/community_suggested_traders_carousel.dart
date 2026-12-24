import 'package:flutter/material.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart';
// ignore: unnecessary_import
import 'package:alphajournal/core/flutter-ui/flutter_ui.dart';
import 'package:alphajournal/features/community/data/community_repository.dart';
import 'package:alphajournal/features/community/models/community_models.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_trader_card.dart';

/// Horizontal Threads-style "Suggested for you" trader discovery carousel
/// injected inline inside the Community For You feed after the opening posts.
class CommunitySuggestedTradersCarousel extends StatefulWidget {
  const CommunitySuggestedTradersCarousel({
    super.key,
    required this.repository,
    this.onAuthorTap,
    this.maxItems = 12,
  });

  final CommunityRepository repository;
  final ValueChanged<CommunityAuthor>? onAuthorTap;
  final int maxItems;

  @override
  State<CommunitySuggestedTradersCarousel> createState() =>
      _CommunitySuggestedTradersCarouselState();
}

class _CommunitySuggestedTradersCarouselState
    extends State<CommunitySuggestedTradersCarousel> {
  final List<String> _sessionOrder = <String>[];
  final Set<String> _savingIds = <String>{};

  @override
  void initState() {
    super.initState();
    _syncSessionCandidates();
  }

  @override
  void didUpdateWidget(covariant CommunitySuggestedTradersCarousel oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncSessionCandidates();
  }

  void _syncSessionCandidates() {
    final String currentUid = widget.repository.currentAuthor.id;
    final List<CommunityAuthor> pool = widget.repository.feedSuggestedTraders;
    final Set<String> validIds = <String>{};
    for (final CommunityAuthor author in pool) {
      if (author.id.isEmpty || author.id == currentUid) continue;
      validIds.add(author.id);
    }

    // Remove dismissed / blocked / vanished traders from the active session.
    _sessionOrder.removeWhere((String id) => !validIds.contains(id));

    // Append unfollowed suggestions not yet tracked in this session so tapping
    // "Follow" keeps the card visible in place with a "Following" state rather
    // than abruptly vanishing under the user's pointer.
    for (final CommunityAuthor author in pool) {
      if (_sessionOrder.length >= widget.maxItems) break;
      if (author.id.isEmpty || author.id == currentUid) continue;
      if (_sessionOrder.contains(author.id)) continue;
      if (widget.repository.isFollowing(author.id)) continue;
      _sessionOrder.add(author.id);
    }
  }

  Future<void> _handleToggleFollow(CommunityAuthor author) async {
    if (_savingIds.contains(author.id)) return;
    setState(() => _savingIds.add(author.id));
    final bool saved = await widget.repository.toggleFollow(author.id);
    if (!mounted) return;
    setState(() => _savingIds.remove(author.id));
    if (!saved) {
      UiToast.show(
        context,
        title: 'Could not update follow',
        message: 'Please sign in and try again.',
        intent: UiIntent.warning,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.repository,
      builder: (BuildContext context, Widget? _) {
        _syncSessionCandidates();
        final Map<String, CommunityAuthor> byId = <String, CommunityAuthor>{
          for (final CommunityAuthor a
              in widget.repository.feedSuggestedTraders)
            a.id: a,
        };
        final List<CommunityAuthor> cards = <CommunityAuthor>[
          for (final String id in _sessionOrder)
            if (byId.containsKey(id)) byId[id]!,
        ];
        if (cards.isEmpty) {
          return const SizedBox.shrink();
        }

        final UiTheme theme = context.ui;
        final UiColors colors = theme.colors;
        final double horizontalPad = context.sp(theme.spacing.md);
        final double cardWidth = context.sz(164);
        final double textScaleHeight = MediaQuery.textScalerOf(
          context,
        ).scale(72);
        final double listHeight = context.sz(184) + textScaleHeight;

        return RepaintBoundary(
          child: Semantics(
            container: true,
            label: 'Suggested for you',
            child: Column(
              key: const ValueKey<String>('community-suggested-for-you'),
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                const UiDivider(spacing: 0),
                Padding(
                  padding: EdgeInsets.symmetric(
                    vertical: context.sp(theme.spacing.md),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: horizontalPad,
                        ),
                        child: Text(
                          'Suggested for you',
                          style: context.uiText.subheading.copyWith(
                            fontWeight: FontWeight.w700,
                            color: colors.foreground,
                          ),
                        ),
                      ),
                      SizedBox(height: context.sp(theme.spacing.sm)),
                      SizedBox(
                        height: listHeight,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          physics: const BouncingScrollPhysics(
                            parent: AlwaysScrollableScrollPhysics(),
                          ),
                          padding: EdgeInsets.symmetric(
                            horizontal: horizontalPad,
                          ),
                          itemCount: cards.length,
                          separatorBuilder: (_, _) =>
                              SizedBox(width: context.sp(theme.spacing.sm)),
                          itemBuilder: (BuildContext ctx, int index) {
                            final CommunityAuthor author = cards[index];
                            final bool isFollowing = widget.repository
                                .isFollowing(author.id);
                            final bool isSaving = _savingIds.contains(
                              author.id,
                            );
                            return _SuggestedTraderCard(
                              key: ValueKey<String>(
                                'suggested-card-${author.id}',
                              ),
                              author: author,
                              knownAuthors: widget.repository.allKnownAuthors,
                              width: cardWidth,
                              isFollowing: isFollowing,
                              isSaving: isSaving,
                              onTap: () => widget.onAuthorTap?.call(author),
                              onDismiss: () {
                                widget.repository.dismissSuggestedTrader(
                                  author.id,
                                );
                              },
                              onFollowTap: () => _handleToggleFollow(author),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _SuggestedTraderCard extends StatelessWidget {
  const _SuggestedTraderCard({
    super.key,
    required this.author,
    required this.knownAuthors,
    required this.width,
    required this.isFollowing,
    required this.isSaving,
    required this.onTap,
    required this.onDismiss,
    required this.onFollowTap,
  });

  final CommunityAuthor author;
  final List<CommunityAuthor> knownAuthors;
  final double width;
  final bool isFollowing;
  final bool isSaving;
  final VoidCallback onTap;
  final VoidCallback onDismiss;
  final VoidCallback onFollowTap;

  @override
  Widget build(BuildContext context) {
    final UiTheme theme = context.ui;
    final UiColors colors = theme.colors;
    final bool isDark = Theme.of(context).brightness == Brightness.dark;
    final Color cardFill = isDark ? colors.surfaceMuted : colors.surface;
    final BorderRadius cardRadius = context.radius(theme.radii.xl);
    final double avatarSize = context.sz(76);
    final String cleanHandle = author.cleanHandle;

    return SizedBox(
      width: width,
      child: Material(
        color: cardFill,
        shape: RoundedRectangleBorder(
          borderRadius: cardRadius,
          side: BorderSide(
            color: colors.border.withValues(alpha: isDark ? 0.68 : 0.85),
            width: theme.borders.hairline,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          children: <Widget>[
            InkWell(
              onTap: onTap,
              borderRadius: cardRadius,
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  context.sp(theme.spacing.sm),
                  context.sp(theme.spacing.md),
                  context.sp(theme.spacing.sm),
                  context.sp(theme.spacing.sm),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: <Widget>[
                    Stack(
                      clipBehavior: Clip.none,
                      children: <Widget>[
                        UiAvatar(
                          name: author.displayName,
                          imageUrl: author.avatarUrl,
                          diameter: avatarSize,
                          backgroundColor: isDark
                              ? colors.surfaceHover
                              : colors.surfaceMuted,
                        ),
                        if (author.verified)
                          Positioned(
                            left: 0,
                            bottom: 0,
                            child: Container(
                              padding: const EdgeInsets.all(2),
                              decoration: BoxDecoration(
                                color: cardFill,
                                shape: BoxShape.circle,
                              ),
                              child: Icon(
                                Icons.verified_rounded,
                                size: context.sz(20),
                                color: author.verifiedColor(theme),
                              ),
                            ),
                          ),
                      ],
                    ),
                    SizedBox(height: context.sp(theme.spacing.sm)),
                    Text(
                      author.displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: context.uiText.bodyStrong.copyWith(
                        fontWeight: FontWeight.w700,
                        color: colors.foreground,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      cleanHandle.isNotEmpty ? cleanHandle : author.handle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: context.uiText.caption.copyWith(
                        color: colors.foregroundMuted,
                      ),
                    ),
                    if (author.mutualFollowers.isNotEmpty) ...<Widget>[
                      SizedBox(height: context.sp(theme.spacing.xs)),
                      CommunityMutualFollowersRow(
                        names: author.mutualFollowers,
                        knownAuthors: knownAuthors,
                        avatarSize: 18,
                      ),
                    ],
                    const Spacer(),
                    SizedBox(height: context.sp(theme.spacing.xs)),
                    UiButton(
                      key: ValueKey<String>('suggested-follow-${author.id}'),
                      label: isFollowing ? 'Following' : 'Follow',
                      variant: isFollowing
                          ? UiVariant.outline
                          : UiVariant.primary,
                      size: UiSize.sm,
                      expand: true,
                      loading: isSaving,
                      alignment: Alignment.center,
                      onPressed: isSaving ? null : onFollowTap,
                    ),
                  ],
                ),
              ),
            ),
            Positioned(
              top: 0,
              right: 0,
              child: Semantics(
                button: true,
                label: 'Dismiss ${author.displayName}',
                child: Tooltip(
                  message: 'Dismiss',
                  child: InkResponse(
                    key: ValueKey<String>('suggested-dismiss-${author.id}'),
                    onTap: onDismiss,
                    radius: 22,
                    child: SizedBox(
                      width: 44,
                      height: 44,
                      child: Align(
                        alignment: const Alignment(0.25, -0.25),
                        child: Icon(
                          Icons.close_rounded,
                          size: context.sz(15),
                          color: colors.foregroundSubtle,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
