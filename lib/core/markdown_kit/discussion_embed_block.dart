import 'dart:async';
import 'dart:convert';

import 'package:alphajournal/core/app-ui/app_ui.dart';
import 'package:alphajournal/core/linking/discussion_embed_registry.dart';
import 'package:flutter/material.dart';

/// Live interactive Community Discussion preview card rendered inside any
/// `RichMarkdownPreview` (Notes, Journal Entries, Strategy Playbooks, Copilot
/// Pages, Copilot Chat, and Discussion threads).
///
/// Supports both:
/// 1. Standalone discussion links:
///    `[#42 $NVDA breakout](alphajournal://discussion/<id>)` or
///    `https://community.alphajournal.in/community/discussion/<id>`
/// 2. Fenced ```` ```discussion ```` embed blocks with JSON or `key: value`
///    metadata (hydrated live from [AppDiscussionEmbedRegistry] when online and
///    gracefully falling back to embedded snapshot fields when offline).
class DiscussionEmbedBlock extends StatefulWidget {
  const DiscussionEmbedBlock({
    super.key,
    required this.discussionId,
    this.fallbackTitle,
    this.fallbackExcerpt,
    this.fallbackTopic,
    this.fallbackStatus,
    this.onOpenRef,
  });

  factory DiscussionEmbedBlock.fromSpec({
    Key? key,
    required String spec,
    void Function(AppLinkRef ref)? onOpenRef,
  }) {
    final parsed = parseDiscussionSpec(spec);
    return DiscussionEmbedBlock(
      key: key,
      discussionId: parsed.id,
      fallbackTitle: parsed.title,
      fallbackExcerpt: parsed.excerpt,
      fallbackTopic: parsed.topic,
      fallbackStatus: parsed.status,
      onOpenRef: onOpenRef,
    );
  }

  final String discussionId;
  final String? fallbackTitle;
  final String? fallbackExcerpt;
  final String? fallbackTopic;
  final String? fallbackStatus;
  final void Function(AppLinkRef ref)? onOpenRef;

  static ({
    String id,
    String? title,
    String? excerpt,
    String? topic,
    String? status,
  })
  parseDiscussionSpec(String raw) {
    final String trimmed = raw.trim();
    if (trimmed.startsWith('{') && trimmed.endsWith('}')) {
      try {
        final dynamic decoded = jsonDecode(trimmed);
        if (decoded is Map) {
          String? str(String k) {
            final dynamic v = decoded[k];
            if (v == null) return null;
            final String s = v.toString().trim();
            return s.isEmpty ? null : s;
          }

          return (
            id: str('id') ?? str('discussionId') ?? str('discussion_id') ?? '',
            title: str('title'),
            excerpt: str('excerpt') ?? str('summary'),
            topic: str('topic') ?? str('topicName'),
            status: str('status'),
          );
        }
      } catch (_) {
        // Fall through to line-by-line key: value parsing.
      }
    }

    String id = '';
    String? title;
    String? excerpt;
    String? topic;
    String? status;
    for (final String rawLine in trimmed.split('\n')) {
      final String line = rawLine.trim();
      if (line.isEmpty) continue;
      final int colon = line.indexOf(':');
      if (colon <= 0) {
        if (id.isEmpty && !line.contains(' ')) {
          id = line;
        }
        continue;
      }
      final String key = line.substring(0, colon).trim().toLowerCase();
      String val = line.substring(colon + 1).trim();
      if ((val.startsWith('"') && val.endsWith('"')) ||
          (val.startsWith("'") && val.endsWith("'"))) {
        val = val.substring(1, val.length - 1).trim();
      }
      if (val.isEmpty) continue;
      switch (key) {
        case 'id':
        case 'discussion_id':
        case 'discussionid':
          id = val;
        case 'title':
          title = val;
        case 'excerpt':
        case 'summary':
          excerpt = val;
        case 'topic':
        case 'topic_name':
          topic = val;
        case 'status':
          status = val;
      }
    }
    return (
      id: id,
      title: title,
      excerpt: excerpt,
      topic: topic,
      status: status,
    );
  }

  @override
  State<DiscussionEmbedBlock> createState() => _DiscussionEmbedBlockState();
}

class _DiscussionEmbedBlockState extends State<DiscussionEmbedBlock> {
  AppDiscussionLinkSummary? _summary;
  bool _fetching = false;

  @override
  void initState() {
    super.initState();
    _summary = AppDiscussionEmbedRegistry.lookup(widget.discussionId);
    AppDiscussionEmbedRegistry.listenable.addListener(_onRegistryChanged);
    if (_summary == null && widget.discussionId.isNotEmpty) {
      _hydrate();
    }
  }

  @override
  void didUpdateWidget(covariant DiscussionEmbedBlock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.discussionId != widget.discussionId) {
      _summary = AppDiscussionEmbedRegistry.lookup(widget.discussionId);
      if (_summary == null && widget.discussionId.isNotEmpty) {
        _hydrate();
      }
    }
  }

  @override
  void dispose() {
    AppDiscussionEmbedRegistry.listenable.removeListener(_onRegistryChanged);
    super.dispose();
  }

  void _onRegistryChanged() {
    if (!mounted) return;
    final AppDiscussionLinkSummary? latest = AppDiscussionEmbedRegistry.lookup(
      widget.discussionId,
    );
    if (latest != _summary) {
      setState(() => _summary = latest);
    }
  }

  Future<void> _hydrate() async {
    if (_fetching) return;
    _fetching = true;
    try {
      final AppDiscussionLinkSummary? loaded =
          await AppDiscussionEmbedRegistry.fetch(widget.discussionId);
      if (mounted && loaded != null) {
        setState(() => _summary = loaded);
      }
    } catch (_) {
      // Fall back cleanly to embedded snapshot / link metadata when offline.
    } finally {
      _fetching = false;
    }
  }

  void _openDiscussion() {
    final cb = widget.onOpenRef;
    if (cb == null || widget.discussionId.isEmpty) return;
    final AppDiscussionLinkSummary? s = _summary;
    cb(
      AppLinkRef(
        kind: AppLinkKind.communityDiscussion,
        id: widget.discussionId,
        title: s?.title ?? widget.fallbackTitle ?? 'Topic Discussion',
        subtitle: s == null ? 'Community Discussion' : '${s.topicEmoji} ${s.topicName}',
        intent: s?.statusIntent ?? UiIntent.primary,
        icon: Icons.forum_outlined,
        isPublicContext: true,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final AppDiscussionLinkSummary? live = _summary;
    if (live != null) {
      return AppDiscussionShareCard(
        key: ValueKey<String>('discussion-embed-${live.id}'),
        discussionNumber: live.discussionNumber,
        topicLabel: '${live.topicEmoji} ${live.topicName}',
        categoryLabel: live.categoryLabel,
        categoryEmoji: live.categoryEmoji,
        categoryIntent: live.categoryIntent,
        statusLabel: live.statusLabel,
        statusIntent: live.statusIntent,
        title: live.title,
        excerpt: live.excerpt,
        authorName: live.authorName,
        upvotesCount: live.upvotesCount,
        repliesCount: live.repliesCount,
        viewsCount: live.viewsCount,
        isPinned: live.isPinned,
        tickers: live.tickers,
        bullVotes: live.bullVotes,
        neutralVotes: live.neutralVotes,
        bearVotes: live.bearVotes,
        setupTicker: live.setupTicker,
        setupSide: live.setupSide,
        setupEntry: live.setupEntry,
        setupStopLoss: live.setupStopLoss,
        setupTarget: live.setupTarget,
        setupTimeframe: live.setupTimeframe,
        pollQuestion: live.pollQuestion,
        pollTotalVotes: live.pollTotalVotes,
        quotedReplyAuthor: live.acceptedReplyAuthor,
        quotedReplyExcerpt: live.acceptedReplyExcerpt,
        quotedReplyIsAccepted: live.isAnswered && live.acceptedReplyExcerpt != null,
        actionLabel: 'Open Discussion →',
        onTap: widget.onOpenRef == null ? null : _openDiscussion,
      );
    }

    // Graceful cached / offline fallback card while live data hydrates or when
    // rendered in an isolated offline document.
    final String title =
        (widget.fallbackTitle != null && widget.fallbackTitle!.trim().isNotEmpty)
        ? widget.fallbackTitle!.trim()
        : 'Topic Discussion #${widget.discussionId}';
    final String status =
        (widget.fallbackStatus != null &&
            widget.fallbackStatus!.trim().isNotEmpty)
        ? widget.fallbackStatus!.trim()
        : (_fetching ? 'Syncing live status…' : 'Community Discussion');
    return AppDiscussionShareCard(
      key: ValueKey<String>('discussion-embed-fallback-${widget.discussionId}'),
      discussionNumber: 0,
      topicLabel: widget.fallbackTopic?.trim().isNotEmpty == true
          ? widget.fallbackTopic!.trim()
          : '💬 Community',
      categoryLabel: 'Discussion',
      categoryEmoji: '💬',
      categoryIntent: UiIntent.primary,
      statusLabel: status,
      statusIntent: UiIntent.info,
      title: title,
      excerpt:
          widget.fallbackExcerpt ??
          'Linked Community Topic Discussion — tap to view live status, replies, and consensus.',
      authorName: 'AlphaJournal Community',
      upvotesCount: 0,
      repliesCount: 0,
      actionLabel: 'Open Discussion →',
      onTap: widget.onOpenRef == null ? null : _openDiscussion,
    );
  }
}
