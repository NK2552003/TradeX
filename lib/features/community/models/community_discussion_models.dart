import 'package:flutter/material.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart';
import 'community_models.dart';

/// Structured GitHub-style discussion categories tailored for AlphaJournal traders.
enum CommunityDiscussionCategory {
  qa(
    slug: 'qa',
    label: 'Q&A',
    shortLabel: 'Q&A',
    emoji: '💡',
    description: 'Ask technical, risk, or options questions and mark an Accepted Answer.',
    supportsAcceptedAnswer: true,
    supportsConsensus: false,
    intent: UiIntent.success,
  ),
  thesis(
    slug: 'thesis',
    label: 'Trade Thesis',
    shortLabel: 'Thesis',
    emoji: '📊',
    description: 'Deep-dive setups, multi-timeframe levels, and Bull/Bear consensus.',
    supportsAcceptedAnswer: false,
    supportsConsensus: true,
    intent: UiIntent.primary,
  ),
  strategyLab(
    slug: 'strategy_lab',
    label: 'Strategy Lab',
    shortLabel: 'Strategy',
    emoji: '🧪',
    description: 'Share playbooks, backtests, or journal executions for peer review.',
    supportsAcceptedAnswer: true,
    supportsConsensus: false,
    intent: UiIntent.info,
  ),
  macroDebate(
    slug: 'macro_debate',
    label: 'Macro Debate',
    shortLabel: 'Debate',
    emoji: '🌍',
    description: 'Structured Bull vs Bear debates on yields, central banks, and regimes.',
    supportsAcceptedAnswer: false,
    supportsConsensus: true,
    intent: UiIntent.warning,
  ),
  catalyst(
    slug: 'catalyst',
    label: 'Catalyst Tracker',
    shortLabel: 'Catalyst',
    emoji: '⚡',
    description: 'Earnings, RBI/Fed decisions, CPI prints, and weekly expiry playbooks.',
    supportsAcceptedAnswer: false,
    supportsConsensus: true,
    intent: UiIntent.danger,
  ),
  ideas(
    slug: 'ideas',
    label: 'Ideas & Desk',
    shortLabel: 'Ideas',
    emoji: '🚀',
    description: 'Workflow ideas, journal templates, indicators, and community AMAs.',
    supportsAcceptedAnswer: true,
    supportsConsensus: false,
    intent: UiIntent.neutral,
  );

  const CommunityDiscussionCategory({
    required this.slug,
    required this.label,
    required this.shortLabel,
    required this.emoji,
    required this.description,
    required this.supportsAcceptedAnswer,
    required this.supportsConsensus,
    required this.intent,
  });

  final String slug;
  final String label;
  final String shortLabel;
  final String emoji;
  final String description;
  final bool supportsAcceptedAnswer;
  final bool supportsConsensus;
  final UiIntent intent;

  /// Category-specific structured Markdown template traders can insert in 1 tap.
  String get templateBody => switch (this) {
    qa =>
      '### Context\nDescribe the market, instrument (\$NIFTY / \$NVDA), and timeframe.\n\n'
          '### What I Tried\nShare the rule, hedge, or setup you already tested.\n\n'
          '### Specific Question\nWhat exact answer or critique are you looking for?',
    thesis =>
      '### Core Trade Thesis\nSummarize the directional edge and key catalyst.\n\n'
          '### Key Levels & Structure\n- Support / Demand:\n- Resistance / Supply:\n- Trigger:\n\n'
          '### Risk & Invalidation\nWhat price action proves this thesis wrong?',
    strategyLab =>
      '### Entry Rules\nDefine setup conditions and filters.\n\n'
          '### Exit & Position Sizing\nStop loss, profit target, and max risk per trade.\n\n'
          '### Sample Results & Questions\nShare backtest / journal stats and what needs peer review.',
    macroDebate =>
      '### Macro Hypothesis\nState the core macro / regime call.\n\n'
          '### Bull Case Drivers\n-\n\n'
          '### Bear Case Risks\n-\n\n'
          '### Instruments Impacted\nList indices, yields, FX, or sectors.',
    catalyst =>
      '### Catalyst Event & Timing\nEarnings / RBI / Fed / CPI / Expiry date.\n\n'
          '### Market Consensus vs Surprise\nWhat is priced in right now?\n\n'
          '### Volatility & Execution Plan\nPre-event hedge or post-release reaction levels.',
    ideas =>
      '### Workflow / Tool Idea\nWhat problem does this solve for traders?\n\n'
          '### Proposed Approach\nOutline steps, templates, or checklist items.',
  };

  static CommunityDiscussionCategory fromSlug(String? raw) {
    final clean = (raw ?? '').trim().toLowerCase();
    for (final cat in values) {
      if (cat.slug == clean || cat.name.toLowerCase() == clean) return cat;
    }
    return CommunityDiscussionCategory.qa;
  }
}

/// Lifecycle status of a topic discussion.
enum CommunityDiscussionStatus {
  open(slug: 'open', label: 'Open', icon: Icons.radio_button_checked_rounded, intent: UiIntent.primary),
  answered(slug: 'answered', label: 'Answered', icon: Icons.check_circle_rounded, intent: UiIntent.success),
  locked(slug: 'locked', label: 'Locked', icon: Icons.lock_outline_rounded, intent: UiIntent.warning),
  closed(slug: 'closed', label: 'Closed', icon: Icons.archive_outlined, intent: UiIntent.neutral);

  const CommunityDiscussionStatus({
    required this.slug,
    required this.label,
    required this.icon,
    required this.intent,
  });

  final String slug;
  final String label;
  final IconData icon;
  final UiIntent intent;

  bool get acceptsReplies => this == open || this == answered;

  static CommunityDiscussionStatus fromSlug(String? raw) {
    final clean = (raw ?? '').trim().toLowerCase();
    for (final status in values) {
      if (status.slug == clean) return status;
    }
    return CommunityDiscussionStatus.open;
  }
}

/// Stance vote / debate tag for Thesis & Macro Debate discussions.
enum CommunityDiscussionStance {
  bull(slug: 'bull', label: 'Bullish', debateLabel: 'Bull Case', intent: UiIntent.bullish),
  neutral(slug: 'neutral', label: 'Neutral', debateLabel: 'Neutral', intent: UiIntent.neutral),
  bear(slug: 'bear', label: 'Bearish', debateLabel: 'Bear Case', intent: UiIntent.bearish),
  counterpoint(
    slug: 'counterpoint',
    label: 'Counterpoint',
    debateLabel: 'Risk / Counterpoint',
    intent: UiIntent.warning,
  );

  const CommunityDiscussionStance({
    required this.slug,
    required this.label,
    required this.debateLabel,
    required this.intent,
  });

  final String slug;
  final String label;
  final String debateLabel;
  final UiIntent intent;

  static CommunityDiscussionStance? tryParse(String? raw) {
    final clean = (raw ?? '').trim().toLowerCase();
    for (final s in values) {
      if (s.slug == clean) return s;
    }
    return null;
  }
}

/// Sort modes for the Discussions board.
enum CommunityDiscussionSort {
  hot(slug: 'hot', label: 'Hot'),
  top(slug: 'top', label: 'Top Voted'),
  mostDiscussed(slug: 'most_discussed', label: 'Most Discussed'),
  newest(slug: 'newest', label: 'Newest');

  const CommunityDiscussionSort({required this.slug, required this.label});
  final String slug;
  final String label;
}

/// Supported GitHub-style quick emoji reactions for Discussions and Replies.
const List<String> kDiscussionReactionEmojis = <String>[
  '👍',
  '🚀',
  '🔥',
  '🎯',
  '💡',
  '👀',
];

/// Reply sorting modes inside a discussion thread.
enum CommunityDiscussionReplySort {
  top(label: 'Top Voted'),
  newest(label: 'Newest'),
  oldest(label: 'Oldest');

  const CommunityDiscussionReplySort({required this.label});
  final String label;
}

/// Server-backed moderation visibility state for a discussion or reply.
enum CommunityDiscussionModerationStatus {
  approved(slug: 'approved', label: 'Approved'),
  pending(slug: 'pending', label: 'Pending Review'),
  removed(slug: 'removed', label: 'Removed');

  const CommunityDiscussionModerationStatus({
    required this.slug,
    required this.label,
  });

  final String slug;
  final String label;

  static CommunityDiscussionModerationStatus fromSlug(String? raw) {
    final clean = (raw ?? '').trim().toLowerCase();
    for (final s in values) {
      if (s.slug == clean) return s;
    }
    return CommunityDiscussionModerationStatus.approved;
  }
}

/// Structured user report reasons aligned with Postgres CHECK constraints.
enum CommunityDiscussionReportReason {
  spam(slug: 'spam', label: 'Spam or self-promotion'),
  financialScam(slug: 'financial_scam', label: 'Pump-and-dump / Financial scam'),
  misinformation(slug: 'misinformation', label: 'Misleading / Fake trade claims'),
  harassment(slug: 'harassment', label: 'Harassment or abusive language'),
  offTopic(slug: 'off_topic', label: 'Off-topic / Wrong category'),
  other(slug: 'other', label: 'Other guideline violation');

  const CommunityDiscussionReportReason({
    required this.slug,
    required this.label,
  });

  final String slug;
  final String label;

  static CommunityDiscussionReportReason fromSlug(String? raw) {
    final clean = (raw ?? '').trim().toLowerCase();
    for (final r in values) {
      if (r.slug == clean) return r;
    }
    return CommunityDiscussionReportReason.other;
  }
}

/// One option inside an embedded Discussion Poll.
@immutable
class CommunityDiscussionPollOption {
  const CommunityDiscussionPollOption({
    required this.id,
    required this.label,
    this.votesCount = 0,
  });

  final String id;
  final String label;
  final int votesCount;

  CommunityDiscussionPollOption copyWith({String? label, int? votesCount}) =>
      CommunityDiscussionPollOption(
        id: id,
        label: label ?? this.label,
        votesCount: votesCount ?? this.votesCount,
      );
}

/// Embedded structured live Poll attached to a [CommunityDiscussion].
@immutable
class CommunityDiscussionPoll {
  const CommunityDiscussionPoll({
    required this.question,
    required this.options,
    this.closesAt,
    this.viewerOptionId,
  });

  final String question;
  final List<CommunityDiscussionPollOption> options;
  final DateTime? closesAt;
  final String? viewerOptionId;

  int get totalVotes =>
      options.fold<int>(0, (int sum, o) => sum + o.votesCount);

  bool get isClosed =>
      closesAt != null && DateTime.now().isAfter(closesAt!);

  static const Object _sentinel = Object();

  CommunityDiscussionPoll copyWith({
    String? question,
    List<CommunityDiscussionPollOption>? options,
    Object? closesAt = _sentinel,
    Object? viewerOptionId = _sentinel,
  }) => CommunityDiscussionPoll(
    question: question ?? this.question,
    options: options ?? this.options,
    closesAt: identical(closesAt, _sentinel)
        ? this.closesAt
        : closesAt as DateTime?,
    viewerOptionId: identical(viewerOptionId, _sentinel)
        ? this.viewerOptionId
        : viewerOptionId as String?,
  );
}

/// Report item surfaced to moderators in the Discussions Moderation Queue.
@immutable
class CommunityDiscussionReport {
  const CommunityDiscussionReport({
    required this.id,
    required this.reporterHandle,
    required this.reason,
    required this.status,
    required this.createdAt,
    this.discussionId,
    this.replyId,
    this.discussionTitle,
    this.details,
    this.resolutionNote,
  });

  final String id;
  final String reporterHandle;
  final String? discussionId;
  final String? replyId;
  final String? discussionTitle;
  final CommunityDiscussionReportReason reason;
  final String? details;
  final String status;
  final String? resolutionNote;
  final DateTime createdAt;

  bool get isOpen => status == 'open';

  CommunityDiscussionReport copyWith({
    String? status,
    String? resolutionNote,
  }) => CommunityDiscussionReport(
    id: id,
    reporterHandle: reporterHandle,
    discussionId: discussionId,
    replyId: replyId,
    discussionTitle: discussionTitle,
    reason: reason,
    details: details,
    status: status ?? this.status,
    resolutionNote: resolutionNote ?? this.resolutionNote,
    createdAt: createdAt,
  );
}

/// Immutable admin moderation audit log entry for a discussion.
@immutable
class CommunityDiscussionModLogEntry {
  const CommunityDiscussionModLogEntry({
    required this.id,
    required this.action,
    required this.actorHandle,
    required this.createdAt,
    this.discussionId,
    this.replyId,
    this.summary,
  });

  final String id;
  final String? discussionId;
  final String? replyId;
  final String actorHandle;
  final String action;
  final String? summary;
  final DateTime createdAt;
}

/// Filter modes for the Discussions board status dropdown.
enum CommunityDiscussionFilterMode {
  all(slug: null, label: 'All discussions'),
  open(slug: 'open', label: 'Open'),
  answered(slug: 'answered', label: 'Answered'),
  unanswered(slug: 'unanswered', label: 'Unanswered Q&A'),
  watching(slug: 'watching', label: 'Watching'),
  saved(slug: 'saved', label: 'Saved'),
  pinned(slug: 'pinned', label: 'Pinned'),
  mine(slug: 'mine', label: 'Started by me'),
  moderationQueue(
    slug: 'moderation_queue',
    label: 'Moderation Queue',
    adminOnly: true,
  );

  const CommunityDiscussionFilterMode({
    required this.slug,
    required this.label,
    this.adminOnly = false,
  });
  final String? slug;
  final String label;
  final bool adminOnly;
}

/// Compact embedded summary used when sharing a Discussion (or standout Answer)
/// inside a Community Feed post (`CommunityPost.quotedDiscussion`).
@immutable
class CommunityDiscussionSummary {
  const CommunityDiscussionSummary({
    required this.id,
    required this.discussionNumber,
    required this.topicSlug,
    required this.topicName,
    this.topicEmoji = '💬',
    required this.category,
    required this.status,
    required this.title,
    required this.excerpt,
    required this.authorName,
    required this.authorHandle,
    this.upvotesCount = 0,
    this.repliesCount = 0,
    this.bullVotesCount = 0,
    this.neutralVotesCount = 0,
    this.bearVotesCount = 0,
    this.tickers = const <String>[],
    this.quotedReplyId,
    this.quotedReplyAuthorName,
    this.quotedReplyExcerpt,
    this.quotedReplyIsAccepted = false,
  });

  final String id;
  final int discussionNumber;
  final String topicSlug;
  final String topicName;
  final String topicEmoji;
  final CommunityDiscussionCategory category;
  final CommunityDiscussionStatus status;
  final String title;
  final String excerpt;
  final String authorName;
  final String authorHandle;
  final int upvotesCount;
  final int repliesCount;
  final int bullVotesCount;
  final int neutralVotesCount;
  final int bearVotesCount;
  final List<String> tickers;
  final String? quotedReplyId;
  final String? quotedReplyAuthorName;
  final String? quotedReplyExcerpt;
  final bool quotedReplyIsAccepted;

  int get totalConsensusVotes =>
      bullVotesCount + neutralVotesCount + bearVotesCount;

  factory CommunityDiscussionSummary.fromDiscussion(
    CommunityDiscussion discussion, {
    CommunityDiscussionReply? quotedReply,
  }) {
    String cleanExcerpt(String raw) {
      final singleLine = stripDiscussionMarkdownExcerpt(raw);
      return singleLine.length > 160
          ? '${singleLine.substring(0, 157)}…'
          : singleLine;
    }

    return CommunityDiscussionSummary(
      id: discussion.id,
      discussionNumber: discussion.discussionNumber,
      topicSlug: discussion.topicSlug,
      topicName: discussion.topicName,
      topicEmoji: discussion.topicEmoji,
      category: discussion.category,
      status: discussion.status,
      title: discussion.title,
      excerpt: cleanExcerpt(discussion.body),
      authorName: discussion.author.displayName,
      authorHandle: discussion.author.displayHandle,
      upvotesCount: discussion.upvotesCount,
      repliesCount: discussion.repliesCount,
      bullVotesCount: discussion.bullVotesCount,
      neutralVotesCount: discussion.neutralVotesCount,
      bearVotesCount: discussion.bearVotesCount,
      tickers: discussion.tickers,
      quotedReplyId: quotedReply?.id,
      quotedReplyAuthorName: quotedReply?.author.displayName,
      quotedReplyExcerpt: quotedReply == null
          ? null
          : cleanExcerpt(quotedReply.body),
      quotedReplyIsAccepted: quotedReply?.isAccepted ?? false,
    );
  }
}

/// A top-level reply or nested reply inside a [CommunityDiscussion].
@immutable
class CommunityDiscussionReply {
  const CommunityDiscussionReply({
    required this.id,
    required this.discussionId,
    required this.author,
    required this.body,
    required this.createdAt,
    this.parentReplyId,
    this.stance,
    this.isAccepted = false,
    this.isPinned = false,
    this.upvotesCount = 0,
    this.hasUpvoted = false,
    this.reactions = const <String, int>{},
    this.viewerReactions = const <String>{},
    this.moderationStatus = CommunityDiscussionModerationStatus.approved,
    this.isEdited = false,
    this.editedAt,
    this.replies = const <CommunityDiscussionReply>[],
  });

  final String id;
  final String discussionId;
  final String? parentReplyId;
  final CommunityAuthor author;
  final String body;
  final DateTime createdAt;
  final CommunityDiscussionStance? stance;
  final bool isAccepted;
  final bool isPinned;
  final int upvotesCount;
  final bool hasUpvoted;
  final Map<String, int> reactions;
  final Set<String> viewerReactions;
  final CommunityDiscussionModerationStatus moderationStatus;
  final bool isEdited;
  final DateTime? editedAt;
  final List<CommunityDiscussionReply> replies;

  bool get isHiddenByModeration =>
      moderationStatus != CommunityDiscussionModerationStatus.approved;

  CommunityDiscussionReply copyWith({
    String? body,
    CommunityDiscussionStance? stance,
    bool clearStance = false,
    bool? isAccepted,
    bool? isPinned,
    int? upvotesCount,
    bool? hasUpvoted,
    Map<String, int>? reactions,
    Set<String>? viewerReactions,
    CommunityDiscussionModerationStatus? moderationStatus,
    bool? isEdited,
    DateTime? editedAt,
    List<CommunityDiscussionReply>? replies,
  }) {
    return CommunityDiscussionReply(
      id: id,
      discussionId: discussionId,
      parentReplyId: parentReplyId,
      author: author,
      body: body ?? this.body,
      createdAt: createdAt,
      stance: clearStance ? null : (stance ?? this.stance),
      isAccepted: isAccepted ?? this.isAccepted,
      isPinned: isPinned ?? this.isPinned,
      upvotesCount: upvotesCount ?? this.upvotesCount,
      hasUpvoted: hasUpvoted ?? this.hasUpvoted,
      reactions: reactions ?? this.reactions,
      viewerReactions: viewerReactions ?? this.viewerReactions,
      moderationStatus: moderationStatus ?? this.moderationStatus,
      isEdited: isEdited ?? this.isEdited,
      editedAt: editedAt ?? this.editedAt,
      replies: replies ?? this.replies,
    );
  }
}

/// Full topic-scoped GitHub-style Community Discussion model.
@immutable
class CommunityDiscussion {
  const CommunityDiscussion({
    required this.id,
    required this.discussionNumber,
    required this.topicSlug,
    required this.topicName,
    this.topicEmoji = '💬',
    required this.author,
    required this.category,
    this.status = CommunityDiscussionStatus.open,
    required this.title,
    required this.body,
    required this.createdAt,
    required this.lastActivityAt,
    this.editedAt,
    this.tickers = const <String>[],
    this.tags = const <String>[],
    this.tradeSetup,
    this.attachment,
    this.imageUrls = const <String>[],
    this.poll,
    this.acceptedReplyId,
    this.isPinned = false,
    this.lockReason,
    this.moderationStatus = CommunityDiscussionModerationStatus.approved,
    this.moderationNote,
    this.upvotesCount = 0,
    this.repliesCount = 0,
    this.sharesCount = 0,
    this.viewsCount = 0,
    this.bookmarksCount = 0,
    this.participantsCount = 1,
    this.bullVotesCount = 0,
    this.neutralVotesCount = 0,
    this.bearVotesCount = 0,
    this.hasUpvoted = false,
    this.isSubscribed = false,
    this.isBookmarked = false,
    this.reactions = const <String, int>{},
    this.viewerReactions = const <String>{},
    this.viewerStance,
  });

  final String id;
  final int discussionNumber;
  final String topicSlug;
  final String topicName;
  final String topicEmoji;
  final CommunityAuthor author;
  final CommunityDiscussionCategory category;
  final CommunityDiscussionStatus status;
  final String title;
  final String body;
  final DateTime createdAt;
  final DateTime lastActivityAt;
  final DateTime? editedAt;
  final List<String> tickers;
  final List<String> tags;
  final CommunityTradeSetup? tradeSetup;
  final AppWritingPostAttachment? attachment;
  final List<String> imageUrls;
  final CommunityDiscussionPoll? poll;
  final String? acceptedReplyId;
  final bool isPinned;
  final String? lockReason;
  final CommunityDiscussionModerationStatus moderationStatus;
  final String? moderationNote;
  final int upvotesCount;
  final int repliesCount;
  final int sharesCount;
  final int viewsCount;
  final int bookmarksCount;
  final int participantsCount;
  final int bullVotesCount;
  final int neutralVotesCount;
  final int bearVotesCount;
  final bool hasUpvoted;
  final bool isSubscribed;
  final bool isBookmarked;
  final Map<String, int> reactions;
  final Set<String> viewerReactions;
  final CommunityDiscussionStance? viewerStance;

  bool get isEdited => editedAt != null;
  bool get isClosed => status == CommunityDiscussionStatus.closed;
  bool get isLocked => status == CommunityDiscussionStatus.locked;
  bool get isAnswered =>
      status == CommunityDiscussionStatus.answered || acceptedReplyId != null;
  bool get isHiddenByModeration =>
      moderationStatus != CommunityDiscussionModerationStatus.approved;
  bool get canReply => status.acceptsReplies && !isHiddenByModeration;
  int get totalConsensusVotes =>
      bullVotesCount + neutralVotesCount + bearVotesCount;

  CommunityDiscussionSummary toSummary({CommunityDiscussionReply? quotedReply}) =>
      CommunityDiscussionSummary.fromDiscussion(this, quotedReply: quotedReply);

  /// Feature-agnostic summary for [AppLinkGraph], Markdown live embed cards,
  /// and Writing Desk backlink panels.
  AppDiscussionLinkSummary toLinkSummary({
    CommunityDiscussionReply? acceptedReply,
  }) {
    final String cleanBody = stripDiscussionMarkdownExcerpt(body);
    final String excerpt = cleanBody.length > 180
        ? '${cleanBody.substring(0, 180)}…'
        : cleanBody;
    final CommunityTradeSetup? setup = tradeSetup;
    final CommunityDiscussionPoll? activePoll = poll;
    final int pollVotes = activePoll == null
        ? 0
        : activePoll.options.fold<int>(0, (sum, o) => sum + o.votesCount);
    return AppDiscussionLinkSummary(
      id: id,
      discussionNumber: discussionNumber,
      title: title,
      excerpt: excerpt,
      topicSlug: topicSlug,
      topicName: topicName,
      topicEmoji: topicEmoji,
      categoryLabel: category.shortLabel,
      categoryEmoji: category.emoji,
      categoryIntent: category.intent,
      statusLabel: status.label,
      statusIntent: status.intent,
      authorName: author.displayName,
      authorHandle: author.cleanHandle,
      upvotesCount: upvotesCount,
      repliesCount: repliesCount,
      viewsCount: viewsCount,
      isPinned: isPinned,
      isAnswered: isAnswered,
      isLocked: isLocked,
      tickers: tickers,
      bullVotes: bullVotesCount,
      neutralVotes: neutralVotesCount,
      bearVotes: bearVotesCount,
      setupTicker: setup?.ticker,
      setupSide: setup?.side,
      setupEntry: setup == null ? null : double.tryParse(setup.entry.trim()),
      setupStopLoss: setup?.stopLoss == null
          ? null
          : double.tryParse(setup!.stopLoss!.trim()),
      setupTarget: setup?.target == null
          ? null
          : double.tryParse(setup!.target!.trim()),
      setupTimeframe: setup?.timeframe,
      pollQuestion: activePoll?.question,
      pollTotalVotes: pollVotes,
      acceptedReplyAuthor: acceptedReply?.author.displayName,
      acceptedReplyExcerpt: acceptedReply == null
          ? null
          : stripDiscussionMarkdownExcerpt(acceptedReply.body),
      updatedAt: lastActivityAt,
    );
  }

  static const Object _sentinel = Object();

  CommunityDiscussion copyWith({
    String? topicSlug,
    String? topicName,
    String? topicEmoji,
    CommunityDiscussionCategory? category,
    CommunityDiscussionStatus? status,
    String? title,
    String? body,
    DateTime? lastActivityAt,
    DateTime? editedAt,
    List<String>? tickers,
    List<String>? tags,
    Object? tradeSetup = _sentinel,
    Object? attachment = _sentinel,
    List<String>? imageUrls,
    Object? poll = _sentinel,
    Object? acceptedReplyId = _sentinel,
    bool? isPinned,
    Object? lockReason = _sentinel,
    CommunityDiscussionModerationStatus? moderationStatus,
    Object? moderationNote = _sentinel,
    int? upvotesCount,
    int? repliesCount,
    int? sharesCount,
    int? viewsCount,
    int? bookmarksCount,
    int? participantsCount,
    int? bullVotesCount,
    int? neutralVotesCount,
    int? bearVotesCount,
    bool? hasUpvoted,
    bool? isSubscribed,
    bool? isBookmarked,
    Map<String, int>? reactions,
    Set<String>? viewerReactions,
    Object? viewerStance = _sentinel,
  }) {
    return CommunityDiscussion(
      id: id,
      discussionNumber: discussionNumber,
      topicSlug: topicSlug ?? this.topicSlug,
      topicName: topicName ?? this.topicName,
      topicEmoji: topicEmoji ?? this.topicEmoji,
      author: author,
      category: category ?? this.category,
      status: status ?? this.status,
      title: title ?? this.title,
      body: body ?? this.body,
      createdAt: createdAt,
      lastActivityAt: lastActivityAt ?? this.lastActivityAt,
      editedAt: editedAt ?? this.editedAt,
      tickers: tickers ?? this.tickers,
      tags: tags ?? this.tags,
      tradeSetup: identical(tradeSetup, _sentinel)
          ? this.tradeSetup
          : tradeSetup as CommunityTradeSetup?,
      attachment: identical(attachment, _sentinel)
          ? this.attachment
          : attachment as AppWritingPostAttachment?,
      imageUrls: imageUrls ?? this.imageUrls,
      poll: identical(poll, _sentinel)
          ? this.poll
          : poll as CommunityDiscussionPoll?,
      acceptedReplyId: identical(acceptedReplyId, _sentinel)
          ? this.acceptedReplyId
          : acceptedReplyId as String?,
      isPinned: isPinned ?? this.isPinned,
      lockReason: identical(lockReason, _sentinel)
          ? this.lockReason
          : lockReason as String?,
      moderationStatus: moderationStatus ?? this.moderationStatus,
      moderationNote: identical(moderationNote, _sentinel)
          ? this.moderationNote
          : moderationNote as String?,
      upvotesCount: upvotesCount ?? this.upvotesCount,
      repliesCount: repliesCount ?? this.repliesCount,
      sharesCount: sharesCount ?? this.sharesCount,
      viewsCount: viewsCount ?? this.viewsCount,
      bookmarksCount: bookmarksCount ?? this.bookmarksCount,
      participantsCount: participantsCount ?? this.participantsCount,
      bullVotesCount: bullVotesCount ?? this.bullVotesCount,
      neutralVotesCount: neutralVotesCount ?? this.neutralVotesCount,
      bearVotesCount: bearVotesCount ?? this.bearVotesCount,
      hasUpvoted: hasUpvoted ?? this.hasUpvoted,
      isSubscribed: isSubscribed ?? this.isSubscribed,
      isBookmarked: isBookmarked ?? this.isBookmarked,
      reactions: reactions ?? this.reactions,
      viewerReactions: viewerReactions ?? this.viewerReactions,
      viewerStance: identical(viewerStance, _sentinel)
          ? this.viewerStance
          : viewerStance as CommunityDiscussionStance?,
    );
  }
}
