import 'dart:async';
import 'package:flutter/material.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart';
import 'package:alphajournal/features/community/data/community_repository.dart';
import 'package:alphajournal/features/community/models/community_models.dart';

/// Encodes and extracts an optional linked community post reference inside a
/// comment body (`[[post:<id>]]`) so comments can embed quoted posts without
/// requiring a separate schema migration.
class CommunityCommentLinkCodec {
  static final RegExp _tokenPattern = RegExp(
    r'\s*\[\[post:([A-Za-z0-9_\-]+)\]\]\s*',
  );

  static String encode(String body, CommunityPost? linkedPost) {
    final String clean = strip(body);
    if (linkedPost == null) return clean;
    final String marker = '[[post:${linkedPost.id}]]';
    return clean.isEmpty ? marker : '$clean\n$marker';
  }

  static String? extractPostId(String body) {
    final match = _tokenPattern.firstMatch(body);
    return match?.group(1);
  }

  static String strip(String body) => body.replaceAll(_tokenPattern, ' ').trim();
}

/// Result returned by [showCommunityPostLinkPicker].
class CommunityPostLinkPickResult {
  const CommunityPostLinkPickResult({this.post, this.unlink = false});
  final CommunityPost? post;
  final bool unlink;
}

/// Opens a server-backed searchable picker to tag (`@mention`) any trader in a
/// post or comment.
Future<CommunityAuthor?> showCommunityTraderTagPicker(
  BuildContext context, {
  required CommunityRepository repository,
}) async {
  final TextEditingController searchCtrl = TextEditingController();
  Timer? debounce;
  List<CommunityAuthor> remoteMatches = const <CommunityAuthor>[];
  bool searching = false;
  int reqId = 0;

  final CommunityAuthor? picked = await UiDialog.show<CommunityAuthor>(
    context,
    maxWidth: 460,
    child: StatefulBuilder(
      builder: (BuildContext ctx, StateSetter setDialogState) {
        final UiTheme theme = ctx.ui;
        final String q = searchCtrl.text.trim();
        final List<CommunityAuthor> localFiltered = q.isEmpty
            ? repository.allKnownAuthors
            : repository.searchUsers(q);
        final Map<String, CommunityAuthor> merged = <String, CommunityAuthor>{
          for (final a in remoteMatches) a.id: a,
          for (final a in localFiltered) a.id: a,
        };
        final List<CommunityAuthor> filtered = merged.values.toList(
          growable: false,
        );

        void onQueryChanged(String value) {
          setDialogState(() {});
          debounce?.cancel();
          final String trimmed = value.trim();
          if (trimmed.isEmpty) {
            setDialogState(() {
              remoteMatches = const <CommunityAuthor>[];
              searching = false;
            });
            return;
          }
          final int currentReq = ++reqId;
          debounce = Timer(const Duration(milliseconds: 200), () async {
            if (!ctx.mounted || currentReq != reqId) return;
            setDialogState(() => searching = true);
            final results = await repository.searchProfilesRemote(
              trimmed,
              limit: 12,
            );
            if (!ctx.mounted || currentReq != reqId) return;
            setDialogState(() {
              remoteMatches = results;
              searching = false;
            });
          });
        }

        return UiDialog(
          title: 'Tag Someone',
          description: 'Mention any trader with @handle in your post or reply.',
          content: SizedBox(
            width: double.maxFinite,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                UiInput(
                  controller: searchCtrl,
                  autofocus: true,
                  leadingIcon: Icons.alternate_email_rounded,
                  hintText: 'Search traders by name or @handle…',
                  onChanged: onQueryChanged,
                ),
                SizedBox(height: ctx.sp(theme.spacing.sm)),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 320),
                  child: filtered.isEmpty
                      ? Padding(
                          padding: EdgeInsets.symmetric(
                            vertical: ctx.sp(theme.spacing.lg),
                          ),
                          child: Text(
                            searching
                                ? 'Searching traders…'
                                : 'No matching traders found.',
                            textAlign: TextAlign.center,
                            style: ctx.uiText.caption.copyWith(
                              color: theme.colors.foregroundMuted,
                            ),
                          ),
                        )
                      : ListView.separated(
                          shrinkWrap: true,
                          itemCount: filtered.length,
                          separatorBuilder: (_, _) =>
                              SizedBox(height: ctx.sp(theme.spacing.xxs)),
                          itemBuilder: (_, int i) {
                            final CommunityAuthor trader = filtered[i];
                            final Color verifiedColor = trader.verifiedColor(
                              theme,
                            );
                            return InkWell(
                              borderRadius: ctx.radius(theme.radii.md),
                              onTap: () => Navigator.of(ctx).pop(trader),
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(minHeight: 48),
                                child: Padding(
                                  padding: EdgeInsets.symmetric(
                                    horizontal: ctx.sp(theme.spacing.sm),
                                    vertical: ctx.sp(theme.spacing.xs),
                                  ),
                                  child: Row(
                                    children: <Widget>[
                                      UiAvatar(
                                        name: trader.displayName,
                                        imageUrl: trader.avatarUrl,
                                        size: UiSize.sm,
                                        verified: trader.verified,
                                        verifiedColor: verifiedColor,
                                      ),
                                      SizedBox(width: ctx.sp(10)),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: <Widget>[
                                            Row(
                                              children: <Widget>[
                                                Flexible(
                                                  child: Text(
                                                    trader.displayName,
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: ctx.uiText.bodyStrong
                                                        .copyWith(
                                                          fontSize: ctx.fs(13.5),
                                                          color: theme
                                                              .colors
                                                              .foreground,
                                                        ),
                                                  ),
                                                ),
                                                if (trader.verified) ...<Widget>[
                                                  SizedBox(width: ctx.sp(4)),
                                                  Icon(
                                                    Icons.verified_rounded,
                                                    size: ctx.sz(14),
                                                    color: verifiedColor,
                                                  ),
                                                ],
                                              ],
                                            ),
                                            Text(
                                              trader.displayHandle,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: ctx.uiText.caption
                                                  .copyWith(
                                                    color: theme
                                                        .colors
                                                        .foregroundMuted,
                                                  ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      Icon(
                                        Icons.add_rounded,
                                        size: ctx.sz(18),
                                        color: theme.colors.primary,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
          actions: <Widget>[
            UiButton(
              label: 'Cancel',
              variant: UiVariant.outline,
              onPressed: () => Navigator.of(ctx).pop(),
            ),
          ],
        );
      },
    ),
  );
  debounce?.cancel();
  searchCtrl.dispose();
  return picked;
}

/// Opens a searchable picker to select trending `#tags` or create a brand-new
/// `#hashtag` directly in `public.community_tags`.
Future<String?> showCommunityTagPicker(
  BuildContext context, {
  required CommunityRepository repository,
  Set<String> selectedTags = const <String>{},
  int maxTags = 8,
}) async {
  final TextEditingController searchCtrl = TextEditingController();
  Timer? debounce;
  List<CommunityTag> remoteTags = const <CommunityTag>[];
  bool searching = false;
  bool creating = false;
  String? errorMessage;
  int reqId = 0;

  final Set<String> selectedSlugs = selectedTags
      .map(CommunityTag.normalizeSlug)
      .toSet();

  final String? picked = await UiDialog.show<String>(
    context,
    maxWidth: 480,
    child: StatefulBuilder(
      builder: (BuildContext ctx, StateSetter setDialogState) {
        final UiTheme theme = ctx.ui;
        final colors = theme.colors;
        final String rawQ = searchCtrl.text.trim();
        final String sanitized = CommunityTag.sanitizeDisplayName(rawQ);
        final String slugQ = sanitized.toLowerCase();

        final Map<String, CommunityTag> merged = <String, CommunityTag>{
          for (final t in remoteTags) t.slug: t,
        };
        for (final t in repository.trendingTags) {
          if (merged.containsKey(t.slug)) continue;
          if (slugQ.isEmpty ||
              t.slug.contains(slugQ) ||
              t.displayName.toLowerCase().contains(slugQ)) {
            merged[t.slug] = t;
          }
        }
        final List<CommunityTag> filtered = merged.values.toList(
          growable: false,
        );
        final bool exactMatch = filtered.any((t) => t.slug == slugQ);
        final bool atLimit = selectedTags.length >= maxTags;
        final bool canCreate =
            sanitized.length >= 2 &&
            sanitized.length <= 40 &&
            !exactMatch &&
            !atLimit;

        void onQueryChanged(String value) {
          setDialogState(() => errorMessage = null);
          debounce?.cancel();
          final int currentReq = ++reqId;
          debounce = Timer(const Duration(milliseconds: 200), () async {
            if (!ctx.mounted || currentReq != reqId) return;
            setDialogState(() => searching = true);
            final results = await repository.searchTagsRemote(
              value.trim(),
              limit: 20,
            );
            if (!ctx.mounted || currentReq != reqId) return;
            setDialogState(() {
              remoteTags = results;
              searching = false;
            });
          });
        }

        Future<void> createAndSelect() async {
          if (creating || !canCreate) return;
          setDialogState(() {
            creating = true;
            errorMessage = null;
          });
          try {
            final created = await repository.createTag(sanitized);
            if (!ctx.mounted) return;
            Navigator.of(ctx).pop(created.displayName);
          } catch (e) {
            if (!ctx.mounted) return;
            setDialogState(() {
              creating = false;
              errorMessage = e.toString().replaceFirst('Invalid argument(s): ', '');
            });
          }
        }

        return UiDialog(
          title: 'Add or Create #Tag',
          description:
              'Search trending community hashtags or create a new tag (${selectedTags.length}/$maxTags attached).',
          content: SizedBox(
            width: double.maxFinite,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                UiInput(
                  key: const ValueKey<String>('community-tag-picker-input'),
                  controller: searchCtrl,
                  autofocus: true,
                  leadingIcon: Icons.tag_rounded,
                  hintText: 'Type a tag (e.g. Swing-Trade, Nifty50)…',
                  onChanged: onQueryChanged,
                  onSubmitted: (_) {
                    if (canCreate) {
                      createAndSelect();
                    } else if (filtered.isNotEmpty) {
                      Navigator.of(ctx).pop(filtered.first.displayName);
                    }
                  },
                ),
                if (atLimit) ...<Widget>[
                  SizedBox(height: ctx.sp(theme.spacing.xs)),
                  const UiCallout(
                    message: 'Maximum tag limit reached. Remove an existing tag to add another.',
                    intent: UiIntent.warning,
                  ),
                ],
                if (errorMessage != null) ...<Widget>[
                  SizedBox(height: ctx.sp(theme.spacing.xs)),
                  UiCallout(
                    message: errorMessage!,
                    intent: UiIntent.danger,
                  ),
                ],
                SizedBox(height: ctx.sp(theme.spacing.sm)),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 320),
                  child: ListView(
                    shrinkWrap: true,
                    children: <Widget>[
                      if (canCreate) ...<Widget>[
                        InkWell(
                          key: ValueKey<String>('create-new-tag-btn-$slugQ'),
                          borderRadius: ctx.radius(theme.radii.md),
                          onTap: creating ? null : createAndSelect,
                          child: Container(
                            constraints: const BoxConstraints(minHeight: 48),
                            padding: EdgeInsets.symmetric(
                              horizontal: ctx.sp(theme.spacing.sm),
                              vertical: ctx.sp(theme.spacing.xs),
                            ),
                            decoration: BoxDecoration(
                              color: colors.success.withValues(alpha: 0.1),
                              borderRadius: ctx.radius(theme.radii.md),
                              border: Border.all(
                                color: colors.success.withValues(alpha: 0.35),
                              ),
                            ),
                            child: Row(
                              children: <Widget>[
                                Icon(
                                  Icons.add_circle_outline_rounded,
                                  size: ctx.sz(18),
                                  color: colors.success,
                                ),
                                SizedBox(width: ctx.sp(theme.spacing.xs)),
                                Expanded(
                                  child: Text(
                                    creating
                                        ? 'Creating #$sanitized…'
                                        : 'Create new tag #$sanitized',
                                    style: ctx.uiText.bodyStrong.copyWith(
                                      color: colors.success,
                                    ),
                                  ),
                                ),
                                const UiBadge(
                                  label: 'New',
                                  intent: UiIntent.success,
                                  variant: UiBadgeVariant.soft,
                                  size: UiSize.xs,
                                ),
                              ],
                            ),
                          ),
                        ),
                        SizedBox(height: ctx.sp(theme.spacing.xs)),
                      ],
                      if (filtered.isEmpty && !canCreate)
                        Padding(
                          padding: EdgeInsets.symmetric(
                            vertical: ctx.sp(theme.spacing.lg),
                          ),
                          child: Text(
                            searching
                                ? 'Searching tags…'
                                : 'Type at least 2 characters to create a new #tag.',
                            textAlign: TextAlign.center,
                            style: ctx.uiText.caption.copyWith(
                              color: colors.foregroundMuted,
                            ),
                          ),
                        ),
                      for (final tag in filtered)
                        InkWell(
                          borderRadius: ctx.radius(theme.radii.md),
                          onTap: atLimit && !selectedSlugs.contains(tag.slug)
                              ? null
                              : () => Navigator.of(ctx).pop(tag.displayName),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(minHeight: 44),
                            child: Padding(
                              padding: EdgeInsets.symmetric(
                                horizontal: ctx.sp(theme.spacing.sm),
                                vertical: ctx.sp(theme.spacing.xs),
                              ),
                              child: Row(
                                children: <Widget>[
                                  Icon(
                                    Icons.tag_rounded,
                                    size: ctx.sz(16),
                                    color: colors.info,
                                  ),
                                  SizedBox(width: ctx.sp(theme.spacing.xs)),
                                  Expanded(
                                    child: Text(
                                      '#${tag.displayName}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: ctx.uiText.bodyStrong.copyWith(
                                        color: colors.foreground,
                                      ),
                                    ),
                                  ),
                                  if (tag.usageCount > 0) ...<Widget>[
                                    Text(
                                      '${uiCompactNumber(tag.usageCount)} posts',
                                      style: ctx.uiText.caption.copyWith(
                                        color: colors.foregroundMuted,
                                      ),
                                    ),
                                    SizedBox(width: ctx.sp(theme.spacing.xs)),
                                  ],
                                  if (selectedSlugs.contains(tag.slug))
                                    Icon(
                                      Icons.check_circle_rounded,
                                      size: ctx.sz(18),
                                      color: colors.primary,
                                    )
                                  else
                                    Icon(
                                      Icons.add_rounded,
                                      size: ctx.sz(18),
                                      color: colors.foregroundMuted,
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          actions: <Widget>[
            UiButton(
              label: 'Done',
              variant: UiVariant.outline,
              onPressed: () => Navigator.of(ctx).pop(),
            ),
          ],
        );
      },
    ),
  );
  debounce?.cancel();
  searchCtrl.dispose();
  return picked;
}

/// Opens a full custom Topic creation dialog (Name, Emoji, Description,
/// Category, live slug preview) backed by `create_or_get_community_topic`.
Future<CommunityTopic?> showCommunityTopicCreateDialog(
  BuildContext context, {
  required CommunityRepository repository,
  String initialName = '',
}) async {
  final TextEditingController nameCtrl = TextEditingController(
    text: initialName.trim(),
  );
  final TextEditingController descCtrl = TextEditingController();
  const List<String> emojiOptions = <String>[
    '📈',
    '⚡',
    '🪙',
    '🌍',
    '📊',
    '🤖',
    '🧠',
    '🎯',
    '🔥',
    '💬',
    '🏦',
    '🛡️',
  ];
  const List<({String id, String label})> categories =
      <({String id, String label})>[
        (id: 'markets', label: 'Markets'),
        (id: 'options', label: 'Options & F&O'),
        (id: 'crypto', label: 'Crypto'),
        (id: 'macro', label: 'Macro & FX'),
        (id: 'research', label: 'Research'),
        (id: 'quant', label: 'Quant & Algo'),
        (id: 'psychology', label: 'Psychology'),
        (id: 'general', label: 'General'),
      ];

  String selectedEmoji = '📈';
  String selectedCategory = 'markets';
  bool submitting = false;
  String? errorMessage;

  final CommunityTopic? created = await UiDialog.show<CommunityTopic>(
    context,
    maxWidth: 500,
    child: StatefulBuilder(
      builder: (BuildContext ctx, StateSetter setDialogState) {
        final UiTheme theme = ctx.ui;
        final colors = theme.colors;
        final String name = nameCtrl.text.trim();
        final String slugPreview = CommunityTopic.normalizeSlug(name);

        Future<void> handleSubmit() async {
          if (submitting) return;
          if (name.length < 2 || name.length > 48) {
            setDialogState(
              () => errorMessage = 'Enter a topic name between 2 and 48 characters.',
            );
            return;
          }
          setDialogState(() {
            submitting = true;
            errorMessage = null;
          });
          try {
            final topic = await repository.createOrGetTopic(
              name: name,
              emoji: selectedEmoji,
              description: descCtrl.text.trim(),
              category: selectedCategory,
            );
            if (!ctx.mounted) return;
            Navigator.of(ctx).pop(topic);
          } catch (e) {
            if (!ctx.mounted) return;
            setDialogState(() {
              submitting = false;
              errorMessage = '$e'.replaceFirst('PostgrestException(message: ', '');
            });
          }
        }

        return UiDialog(
          title: 'Create Community Topic',
          description:
              'Launch a dedicated hub for a strategy, market segment, or recurring trading theme.',
          content: SizedBox(
            width: double.maxFinite,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  UiInput(
                    key: const ValueKey<String>('create-topic-name-input'),
                    controller: nameCtrl,
                    autofocus: true,
                    label: 'Topic Name',
                    hintText: 'e.g. Nifty Expiry Scalpers',
                    onChanged: (_) => setDialogState(() => errorMessage = null),
                  ),
                  if (name.isNotEmpty) ...<Widget>[
                    SizedBox(height: ctx.sp(4)),
                    Text(
                      'Slug: /topic/$slugPreview',
                      style: ctx.uiText.caption.copyWith(
                        color: colors.foregroundMuted,
                      ),
                    ),
                  ],
                  SizedBox(height: ctx.sp(theme.spacing.sm)),
                  Text(
                    'Icon',
                    style: ctx.uiText.caption.copyWith(
                      fontWeight: FontWeight.w600,
                      color: colors.foregroundMuted,
                    ),
                  ),
                  SizedBox(height: ctx.sp(theme.spacing.xxs)),
                  Wrap(
                    spacing: ctx.sp(theme.spacing.xs),
                    runSpacing: ctx.sp(theme.spacing.xs),
                    children: <Widget>[
                      for (final emoji in emojiOptions)
                        InkWell(
                          borderRadius: ctx.radius(theme.radii.md),
                          onTap: () =>
                              setDialogState(() => selectedEmoji = emoji),
                          child: Container(
                            width: ctx.sz(40),
                            height: ctx.sz(40),
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: selectedEmoji == emoji
                                  ? colors.primary.withValues(alpha: 0.14)
                                  : colors.surfaceMuted,
                              borderRadius: ctx.radius(theme.radii.md),
                              border: Border.all(
                                color: selectedEmoji == emoji
                                    ? colors.primary
                                    : colors.border,
                              ),
                            ),
                            child: Text(
                              emoji,
                              style: TextStyle(fontSize: ctx.fs(18)),
                            ),
                          ),
                        ),
                    ],
                  ),
                  SizedBox(height: ctx.sp(theme.spacing.sm)),
                  Text(
                    'Category',
                    style: ctx.uiText.caption.copyWith(
                      fontWeight: FontWeight.w600,
                      color: colors.foregroundMuted,
                    ),
                  ),
                  SizedBox(height: ctx.sp(theme.spacing.xxs)),
                  Wrap(
                    spacing: ctx.sp(theme.spacing.xs),
                    runSpacing: ctx.sp(theme.spacing.xs),
                    children: <Widget>[
                      for (final cat in categories)
                        UiButton(
                          label: cat.label,
                          size: UiSize.xs,
                          variant: selectedCategory == cat.id
                              ? UiVariant.primary
                              : UiVariant.outline,
                          onPressed: () =>
                              setDialogState(() => selectedCategory = cat.id),
                        ),
                    ],
                  ),
                  SizedBox(height: ctx.sp(theme.spacing.sm)),
                  UiTextarea(
                    controller: descCtrl,
                    label: 'Description (optional)',
                    hintText: 'What setups, rules, or insights belong here?',
                    rows: 2,
                    maxRows: 4,
                    showCounter: false,
                  ),
                  if (errorMessage != null) ...<Widget>[
                    SizedBox(height: ctx.sp(theme.spacing.xs)),
                    UiCallout(
                      message: errorMessage!,
                      intent: UiIntent.danger,
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: <Widget>[
            UiButton(
              label: 'Cancel',
              variant: UiVariant.outline,
              onPressed: submitting ? null : () => Navigator.of(ctx).pop(),
            ),
            UiButton(
              key: const ValueKey<String>('create-topic-submit-btn'),
              label: 'Create Topic',
              variant: UiVariant.primary,
              loading: submitting,
              onPressed: submitting ? null : handleSubmit,
            ),
          ],
        );
      },
    ),
  );
  nameCtrl.dispose();
  descCtrl.dispose();
  return created;
}

/// Opens a searchable picker to link/embed a public community post inside a
/// post or comment.
Future<CommunityPostLinkPickResult?> showCommunityPostLinkPicker(
  BuildContext context, {
  required CommunityRepository repository,
  String? excludePostId,
  String? selectedPostId,
  bool allowUnlink = false,
}) async {
  final Map<String, CommunityPost> unique = <String, CommunityPost>{};
  for (final p in <CommunityPost>[
    ...repository.forYouPosts,
    ...repository.followingPosts,
    ...repository.signalPosts,
    ...repository.bookmarkedPosts,
  ]) {
    if (p.isPublic && p.id != excludePostId) {
      unique.putIfAbsent(p.id, () => p);
    }
  }
  final List<CommunityPost> candidates = unique.values.toList()
    ..sort((a, b) => b.createdAt.compareTo(a.createdAt));

  final TextEditingController searchCtrl = TextEditingController();
  final CommunityPostLinkPickResult? result =
      await UiDialog.show<CommunityPostLinkPickResult>(
        context,
        maxWidth: 560,
        child: StatefulBuilder(
          builder: (BuildContext ctx, StateSetter setDialogState) {
            final UiTheme theme = ctx.ui;
            final String q = searchCtrl.text.trim().toLowerCase();
            final List<CommunityPost> filtered = q.isEmpty
                ? candidates
                : candidates.where((p) {
                    return p.body.toLowerCase().contains(q) ||
                        p.author.displayName.toLowerCase().contains(q) ||
                        p.author.handle.toLowerCase().contains(q) ||
                        p.tickers.any((t) => t.toLowerCase().contains(q)) ||
                        p.tags.any((t) => t.toLowerCase().contains(q));
                  }).toList();

            return UiDialog(
              title: 'Link a Community Post',
              description: 'Embed a public post as a live quote card.',
              content: SizedBox(
                width: double.maxFinite,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    UiInput(
                      controller: searchCtrl,
                      autofocus: true,
                      leadingIcon: Icons.search_rounded,
                      hintText: 'Search by author, @handle, ticker, or text…',
                      onChanged: (_) => setDialogState(() {}),
                    ),
                    SizedBox(height: ctx.sp(theme.spacing.sm)),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 360),
                      child: filtered.isEmpty
                          ? Padding(
                              padding: EdgeInsets.symmetric(
                                vertical: ctx.sp(theme.spacing.lg),
                              ),
                              child: Text(
                                candidates.isEmpty
                                    ? 'No public community posts loaded yet.'
                                    : 'No matching posts found.',
                                textAlign: TextAlign.center,
                                style: ctx.uiText.caption.copyWith(
                                  color: theme.colors.foregroundMuted,
                                ),
                              ),
                            )
                          : ListView.separated(
                              shrinkWrap: true,
                              itemCount: filtered.length,
                              separatorBuilder: (_, _) =>
                                  SizedBox(height: ctx.sp(theme.spacing.xs)),
                              itemBuilder: (_, int i) {
                                final CommunityPost post = filtered[i];
                                final bool isSelected =
                                    selectedPostId == post.id;
                                return InkWell(
                                  borderRadius: ctx.radius(theme.radii.md),
                                  onTap: () => Navigator.of(
                                    ctx,
                                  ).pop(CommunityPostLinkPickResult(post: post)),
                                  child: Container(
                                    padding: EdgeInsets.all(
                                      ctx.sp(theme.spacing.sm),
                                    ),
                                    decoration: BoxDecoration(
                                      color: isSelected
                                          ? theme.colors.primary.withValues(
                                              alpha: 0.1,
                                            )
                                          : theme.colors.surfaceMuted
                                                .withValues(alpha: 0.35),
                                      borderRadius: ctx.radius(theme.radii.md),
                                      border: Border.all(
                                        color: isSelected
                                            ? theme.colors.primary.withValues(
                                                alpha: 0.55,
                                              )
                                            : theme.colors.border,
                                      ),
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: <Widget>[
                                        Row(
                                          children: <Widget>[
                                            UiAvatar(
                                              name: post.author.displayName,
                                              imageUrl: post.author.avatarUrl,
                                              size: UiSize.xs,
                                            ),
                                            SizedBox(width: ctx.sp(8)),
                                            Expanded(
                                              child: Text(
                                                '${post.author.displayName} · ${post.author.displayHandle}',
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: ctx.uiText.caption
                                                    .copyWith(
                                                      fontWeight:
                                                          FontWeight.w600,
                                                      color: theme
                                                          .colors
                                                          .foreground,
                                                    ),
                                              ),
                                            ),
                                            if (isSelected)
                                              Icon(
                                                Icons.check_circle_rounded,
                                                size: ctx.sz(16),
                                                color: theme.colors.primary,
                                              ),
                                          ],
                                        ),
                                        SizedBox(height: ctx.sp(6)),
                                        Text(
                                          post.body,
                                          maxLines: 3,
                                          overflow: TextOverflow.ellipsis,
                                          style: ctx.uiText.caption.copyWith(
                                            color: theme.colors.foregroundMuted,
                                            height: 1.35,
                                          ),
                                        ),
                                        if (post
                                            .tickers
                                            .isNotEmpty) ...<Widget>[
                                          SizedBox(height: ctx.sp(6)),
                                          Wrap(
                                            spacing: ctx.sp(4),
                                            runSpacing: ctx.sp(4),
                                            children: <Widget>[
                                              for (final t in post.tickers.take(
                                                4,
                                              ))
                                                UiBadge(
                                                  label: '\$$t',
                                                  size: UiSize.xs,
                                                  variant: UiBadgeVariant.soft,
                                                ),
                                            ],
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
              actions: <Widget>[
                if (allowUnlink)
                  UiButton(
                    label: 'Unlink Post',
                    variant: UiVariant.ghost,
                    intent: UiIntent.danger,
                    onPressed: () => Navigator.of(
                      ctx,
                    ).pop(const CommunityPostLinkPickResult(unlink: true)),
                  ),
                UiButton(
                  label: 'Cancel',
                  variant: UiVariant.outline,
                  onPressed: () => Navigator.of(ctx).pop(),
                ),
              ],
            );
          },
        ),
      );
  searchCtrl.dispose();
  return result;
}
