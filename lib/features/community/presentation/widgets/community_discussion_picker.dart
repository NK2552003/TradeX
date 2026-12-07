import 'dart:async';

import 'package:alphajournal/core/app-ui/app_ui.dart';
import 'package:alphajournal/features/community/data/community_discussions_repository.dart';
import 'package:alphajournal/features/community/models/community_models.dart';
import 'package:flutter/material.dart';

/// Adaptive modal picker allowing traders to browse, filter, and select a
/// Community Topic Discussion to link or embed anywhere (Community Posts,
/// Notes, Journal Entries, Strategy Playbooks, or Copilot).
class CommunityDiscussionPicker extends StatefulWidget {
  const CommunityDiscussionPicker({
    super.key,
    this.repository,
    this.title = 'Link a Community Discussion',
    this.description =
        'Pick a Topic Discussion to attach its live preview (status, votes, consensus, and R:R setup).',
  });

  final CommunityDiscussionsRepository? repository;
  final String title;
  final String description;

  static Future<CommunityDiscussion?> show(
    BuildContext context, {
    CommunityDiscussionsRepository? repository,
    String title = 'Link a Community Discussion',
    String description =
        'Pick a Topic Discussion to attach its live preview (status, votes, consensus, and R:R setup).',
  }) {
    return UiDialog.show<CommunityDiscussion>(
      context,
      maxWidth: 620,
      child: CommunityDiscussionPicker(
        repository: repository,
        title: title,
        description: description,
      ),
    );
  }

  @override
  State<CommunityDiscussionPicker> createState() =>
      _CommunityDiscussionPickerState();
}

class _CommunityDiscussionPickerState extends State<CommunityDiscussionPicker> {
  late final CommunityDiscussionsRepository _repo;
  String _query = '';
  CommunityDiscussionCategory? _category;
  String _statusFilter = 'all';
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _repo =
        widget.repository ??
        CommunityDiscussionsRepositoryScope.ensureActive(autoFetch: false);
    _repo.addListener(_onRepoChanged);
    if (_repo.allDiscussions.isEmpty) {
      unawaited(_reload());
    }
  }

  @override
  void dispose() {
    if (!_repo.isDisposed) {
      _repo.removeListener(_onRepoChanged);
    }
    super.dispose();
  }

  void _onRepoChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _reload() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await _repo.loadDiscussions(force: true);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Could not refresh discussions right now.');
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<CommunityDiscussion> _filtered() {
    final String needle = _query.trim().toLowerCase();
    final List<CommunityDiscussion> list = _repo.allDiscussions
        .where((CommunityDiscussion d) {
          if (d.isHiddenByModeration) return false;
          if (_category != null && d.category != _category) return false;
          if (_statusFilter == 'answered' && !d.isAnswered) return false;
          if (_statusFilter == 'open' &&
              d.status != CommunityDiscussionStatus.open) {
            return false;
          }
          if (_statusFilter == 'pinned' && !d.isPinned) return false;
          if (needle.isEmpty) return true;
          return d.title.toLowerCase().contains(needle) ||
              d.body.toLowerCase().contains(needle) ||
              d.topicName.toLowerCase().contains(needle) ||
              d.author.displayName.toLowerCase().contains(needle) ||
              '#${d.discussionNumber}'.contains(needle) ||
              d.tickers.any((t) => t.toLowerCase().contains(needle));
        })
        .toList();
    list.sort((a, b) {
      if (a.isPinned != b.isPinned) return a.isPinned ? -1 : 1;
      return b.lastActivityAt.compareTo(a.lastActivityAt);
    });
    return list;
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.ui;
    final colors = theme.colors;
    final List<CommunityDiscussion> items = _filtered();

    return UiDialog(
      title: widget.title,
      description: widget.description,
      content: SizedBox(
        height: context.sz(460),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            UiInput.search(
              key: const ValueKey<String>('discussion-picker-search'),
              value: _query,
              hintText: 'Search by title, #number, topic, or \$ticker',
              onChanged: (v) => setState(() => _query = v),
            ),
            UiGap.v(theme.spacing.xs),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: <Widget>[
                  UiBadge(
                    label: 'All',
                    size: UiSize.sm,
                    intent: _category == null
                        ? UiIntent.primary
                        : UiIntent.neutral,
                    variant: _category == null
                        ? UiBadgeVariant.solid
                        : UiBadgeVariant.soft,
                    onTap: () => setState(() => _category = null),
                  ),
                  for (final cat in CommunityDiscussionCategory.values) ...<Widget>[
                    SizedBox(width: context.sp(theme.spacing.xs)),
                    UiBadge(
                      label: '${cat.emoji} ${cat.shortLabel}',
                      size: UiSize.sm,
                      intent: _category == cat ? cat.intent : UiIntent.neutral,
                      variant: _category == cat
                          ? UiBadgeVariant.solid
                          : UiBadgeVariant.soft,
                      onTap: () => setState(() => _category = cat),
                    ),
                  ],
                ],
              ),
            ),
            UiGap.v(theme.spacing.xs),
            Row(
              children: <Widget>[
                Expanded(
                  child: UiSelect<String>(
                    value: _statusFilter,
                    size: UiSize.sm,
                    expand: true,
                    options: const <UiOption<String>>[
                      UiOption<String>(value: 'all', label: 'All statuses'),
                      UiOption<String>(value: 'answered', label: 'Answered'),
                      UiOption<String>(value: 'open', label: 'Open'),
                      UiOption<String>(value: 'pinned', label: 'Pinned'),
                    ],
                    onChanged: (v) => setState(() => _statusFilter = v),
                  ),
                ),
                SizedBox(width: context.sp(theme.spacing.xs)),
                UiIconButton(
                  icon: Icons.refresh_rounded,
                  tooltip: 'Refresh discussions',
                  size: UiSize.sm,
                  variant: UiVariant.outline,
                  onPressed: _loading ? null : _reload,
                ),
              ],
            ),
            if (_error != null) ...<Widget>[
              UiGap.v(theme.spacing.xs),
              UiCallout(
                title: 'Sync notice',
                message: _error!,
                intent: UiIntent.warning,
                action: UiButton(
                  label: 'Retry',
                  size: UiSize.xs,
                  variant: UiVariant.outline,
                  onPressed: _reload,
                ),
              ),
            ],
            UiGap.v(theme.spacing.sm),
            Expanded(
              child: _loading && items.isEmpty
                  ? const Center(child: UiSkeleton(height: 180))
                  : items.isEmpty
                  ? const UiEmptyState(
                      icon: Icons.forum_outlined,
                      title: 'No matching discussions',
                      message:
                          'Try clearing filters or searching another ticker or topic.',
                    )
                  : ListView.separated(
                      itemCount: items.length,
                      separatorBuilder: (_, _) => UiGap.v(theme.spacing.xs),
                      itemBuilder: (BuildContext ctx, int index) {
                        final CommunityDiscussion d = items[index];
                        final AppDiscussionLinkSummary summary =
                            d.toLinkSummary();
                        return AppDiscussionShareCard(
                          key: ValueKey<String>(
                            'discussion-picker-item-${d.id}',
                          ),
                          discussionNumber: summary.discussionNumber,
                          topicLabel: '${summary.topicEmoji} ${summary.topicName}',
                          categoryLabel: summary.categoryLabel,
                          categoryEmoji: summary.categoryEmoji,
                          categoryIntent: summary.categoryIntent,
                          statusLabel: summary.statusLabel,
                          statusIntent: summary.statusIntent,
                          title: summary.title,
                          excerpt: summary.excerpt,
                          authorName: summary.authorName,
                          upvotesCount: summary.upvotesCount,
                          repliesCount: summary.repliesCount,
                          viewsCount: summary.viewsCount,
                          isPinned: summary.isPinned,
                          tickers: summary.tickers,
                          bullVotes: summary.bullVotes,
                          neutralVotes: summary.neutralVotes,
                          bearVotes: summary.bearVotes,
                          setupTicker: summary.setupTicker,
                          setupSide: summary.setupSide,
                          setupEntry: summary.setupEntry,
                          setupStopLoss: summary.setupStopLoss,
                          setupTarget: summary.setupTarget,
                          setupTimeframe: summary.setupTimeframe,
                          pollQuestion: summary.pollQuestion,
                          pollTotalVotes: summary.pollTotalVotes,
                          actionLabel: 'Select →',
                          onTap: () => Navigator.of(context).pop(d),
                        );
                      },
                    ),
            ),
            if (items.isNotEmpty) ...<Widget>[
              UiGap.v(theme.spacing.xs),
              Text(
                'Showing ${items.length} discussion${items.length == 1 ? '' : 's'} — tap any card to attach its live preview.',
                style: context.uiText.caption.copyWith(
                  color: colors.foregroundSubtle,
                ),
              ),
            ],
          ],
        ),
      ),
      actions: <Widget>[
        UiButton(
          label: 'Cancel',
          variant: UiVariant.ghost,
          size: UiSize.sm,
          rounded: true,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}
