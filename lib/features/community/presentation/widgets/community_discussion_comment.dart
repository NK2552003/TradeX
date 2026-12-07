import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart';
// ignore: unnecessary_import
import 'package:alphajournal/core/flutter-ui/flutter_ui.dart';
import '../../data/community_repository.dart';
import '../../models/community_models.dart';
import 'community_composer_pickers.dart';
import 'community_highlighted_text.dart';
import 'community_quote_card.dart';
import 'community_reactions_dialog.dart';
import 'community_follow_button.dart';
import 'community_emoji_picker.dart';
import 'community_reply_branch.dart';

class CommunityDiscussionComment extends StatefulWidget {
  const CommunityDiscussionComment({
    super.key,
    required this.comment,
    required this.currentUserId,
    required this.onReply,
    this.postAuthorId,
    this.repository,
    this.onLike,
    this.onAuthorTap,
    this.onTagTap,
    this.onPostTap,
    this.replyingTo,
    this.depth = 0,
    this.canReply = true,
    this.replyComposerBuilder,
  });
  final CommunityComment comment;
  final String currentUserId;
  final String? postAuthorId;
  final CommunityRepository? repository;
  final ValueChanged<CommunityComment> onReply;
  final void Function(String id, {String? reaction})? onLike;
  final ValueChanged<CommunityAuthor>? onAuthorTap;
  final ValueChanged<String>? onTagTap;
  final ValueChanged<CommunityPost>? onPostTap;
  final CommunityAuthor? replyingTo;
  final int depth;
  final bool canReply;
  final Widget? Function(CommunityComment)? replyComposerBuilder;

  @override
  State<CommunityDiscussionComment> createState() =>
      _CommunityDiscussionCommentState();
}

class _CommunityDiscussionCommentState
    extends State<CommunityDiscussionComment> {
  bool _expanded = true;
  bool _reacting = false;
  CommunityPost? _fetchedLinkedPost;
  String? _fetchingLinkedPostId;

  @override
  void initState() {
    super.initState();
    _ensureLinkedPostLoaded();
  }

  void _ensureLinkedPostLoaded() {
    final id = _linkedPostId;
    final repo = widget.repository;
    if (id == null || repo == null) return;
    if (repo.findPost(id) != null || _fetchingLinkedPostId == id) return;
    _fetchingLinkedPostId = id;
    unawaited(
      repo.fetchPostById(id).then((post) {
        if (!mounted || post == null) return;
        setState(() => _fetchedLinkedPost = post);
      }),
    );
  }

  Future<void> _handleEditComment() async {
    final repo = widget.repository;
    if (repo == null) return;
    final linkedId = _linkedPostId;
    final linkedPost = linkedId != null
        ? (repo.findPost(linkedId) ?? _fetchedLinkedPost)
        : null;
    final ctrl = TextEditingController(
      text: CommunityCommentLinkCodec.strip(widget.comment.body),
    );
    final String? updated = await UiDialog.show<String>(
      context,
      maxWidth: 480,
      child: UiDialog(
        title: 'Edit comment',
        content: UiTextarea(
          controller: ctrl,
          autofocus: true,
          rows: 3,
          maxRows: 6,
          hintText: 'Update your comment…',
          showCounter: false,
        ),
        actions: <Widget>[
          UiButton(
            label: 'Cancel',
            variant: UiVariant.outline,
            onPressed: () => Navigator.of(context).pop(),
          ),
          UiButton(
            label: 'Save',
            variant: UiVariant.primary,
            onPressed: () => Navigator.of(context).pop(ctrl.text.trim()),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (updated == null || updated.isEmpty || !mounted) return;
    try {
      final encoded = CommunityCommentLinkCodec.encode(updated, linkedPost);
      await repo.editComment(widget.comment.postId, widget.comment.id, encoded);
      if (!mounted) return;
      UiToast.show(
        context,
        title: 'Comment updated',
        intent: UiIntent.success,
      );
    } catch (e) {
      if (!mounted) return;
      UiToast.error(context, title: 'Could not update comment', message: '$e');
    }
  }

  Future<void> _handleDeleteComment() async {
    final repo = widget.repository;
    if (repo == null) return;
    final ok = await UiDialog.confirm(
      context,
      title: 'Delete comment?',
      description: 'This removes the comment and any nested replies.',
      confirmLabel: 'Delete',
      confirmVariant: UiVariant.destructive,
    );
    if (!ok || !mounted) return;
    try {
      await repo.deleteComment(widget.comment.postId, widget.comment.id);
      if (!mounted) return;
      UiToast.show(
        context,
        title: 'Comment deleted',
        intent: UiIntent.neutral,
      );
    } catch (e) {
      if (!mounted) return;
      UiToast.error(context, title: 'Could not delete comment', message: '$e');
    }
  }

  Future<void> _handleTogglePin() async {
    final repo = widget.repository;
    if (repo == null) return;
    try {
      await repo.togglePinComment(widget.comment.postId, widget.comment.id);
      if (!mounted) return;
      UiToast.show(
        context,
        title: widget.comment.isPinned ? 'Comment unpinned' : 'Comment pinned',
        intent: UiIntent.success,
      );
    } catch (e) {
      if (!mounted) return;
      UiToast.error(context, title: 'Could not update pin', message: '$e');
    }
  }

  Future<void> _react([String? reaction]) async {
    if (_reacting) return;
    final repo = widget.repository;
    if (repo == null) {
      widget.onLike?.call(widget.comment.id, reaction: reaction);
      return;
    }
    setState(() => _reacting = true);
    final saved = await repo.likeComment(
      widget.comment.postId,
      widget.comment.id,
      reaction: reaction,
    );
    if (!mounted) return;
    setState(() => _reacting = false);
    if (!saved) {
      UiToast.show(
        context,
        title: 'Reaction not saved',
        message: 'Please sign in and try again.',
        intent: UiIntent.warning,
      );
    }
  }

  int _visibleReplies = 2;

  String? get _linkedPostId =>
      CommunityCommentLinkCodec.extractPostId(widget.comment.body);

  String get _displayBody {
    final CommunityAuthor? parentAuthor = widget.replyingTo;
    final String body = CommunityCommentLinkCodec.strip(widget.comment.body);
    if (parentAuthor == null || body.isEmpty) return body;
    final Set<String> handles = <String>{
      parentAuthor.displayHandle.trim(),
      '@${parentAuthor.handle.replaceFirst('@', '').trim()}',
    }..removeWhere((String value) => value == '@' || value.isEmpty);
    for (final String handle in handles) {
      final RegExp leadingMention = RegExp(
        '^${RegExp.escape(handle)}(?:\\s*[:,—-])?\\s+',
        caseSensitive: false,
      );
      if (leadingMention.hasMatch(body)) {
        return body.replaceFirst(leadingMention, '').trimLeft();
      }
    }
    return body;
  }

  @override
  void didUpdateWidget(CommunityDiscussionComment oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.comment.body != widget.comment.body) {
      _ensureLinkedPostLoaded();
    }
    final added =
        widget.comment.replies.length - oldWidget.comment.replies.length;
    if (added > 0) {
      _visibleReplies += added;
      _expanded = true;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.ui;
    final comment = widget.comment;
    final author = comment.author;
    final repo = widget.repository;
    final replyComposer = widget.replyComposerBuilder?.call(comment);
    final content = Padding(
      padding: EdgeInsets.symmetric(vertical: context.sp(theme.spacing.sm)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              UiAvatar(
                name: author.displayName,
                imageUrl: author.avatarUrl,
                size: UiSize.sm,
                verified: author.verified,
                onTap: widget.onAuthorTap == null
                    ? null
                    : () => widget.onAuthorTap!(author),
              ),
              UiGap.h(theme.spacing.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Wrap(
                                crossAxisAlignment: WrapCrossAlignment.center,
                                spacing: context.sp(theme.spacing.xs),
                                children: [
                                  UiInteractive(
                                    onTap: widget.onAuthorTap == null
                                        ? null
                                        : () => widget.onAuthorTap!(author),
                                    builder: (context, _) => Text(
                                      author.displayName.trim().isNotEmpty
                                          ? author.displayName
                                          : author.displayHandle,
                                      style: context.uiText.bodyStrong,
                                    ),
                                  ),
                                  if (author.verified)
                                    Icon(
                                      Icons.verified_rounded,
                                      color: author.verifiedColor(theme),
                                      size: context.sz(14),
                                    ),
                                  if (author.displayName.trim().isNotEmpty)
                                    Text(
                                      author.displayHandle,
                                      style: context.uiText.caption.copyWith(
                                        color: theme.colors.foregroundMuted,
                                      ),
                                    ),
                                  if (comment.isPinned)
                                    const UiBadge(
                                      label: 'Pinned',
                                      intent: UiIntent.primary,
                                      variant: UiBadgeVariant.soft,
                                      size: UiSize.xs,
                                    ),
                                  if (author.id == widget.postAuthorId)
                                    const UiBadge(
                                      label: 'Author',
                                      size: UiSize.xs,
                                    ),
                                  Text(
                                    AppTokens.relativeTime(comment.createdAt),
                                    style: context.uiText.caption,
                                  ),
                                  if (comment.isEdited)
                                    Text(
                                      '· Edited',
                                      style: context.uiText.caption.copyWith(
                                        color: theme.colors.foregroundMuted,
                                      ),
                                    ),
                                ],
                              ),
                              if (widget.replyingTo != null)
                                Padding(
                                  padding: EdgeInsets.only(
                                    top: context.sp(2),
                                  ),
                                  child: InkWell(
                                    onTap: widget.onAuthorTap == null
                                        ? null
                                        : () => widget.onAuthorTap!(
                                            widget.replyingTo!,
                                          ),
                                    child: Text(
                                      'Replying to ${widget.replyingTo!.displayHandle}',
                                      style: context.uiText.caption.copyWith(
                                        color: theme.colors.primary,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        if (repo != null && author.id != widget.currentUserId)
                          CommunityFollowButton(
                            repository: repo,
                            authorId: author.id,
                            size: UiSize.xs,
                          ),
                      ],
                    ),
                    UiGap.v(theme.spacing.xs),
                    if (_displayBody.isNotEmpty)
                      CommunityHighlightedText(
                        text: _displayBody,
                        style: context.uiText.body,
                        onTagTap: widget.onTagTap,
                      ),
                    if (_linkedPostId != null)
                      Builder(
                        builder: (_) {
                          final linked =
                              repo?.findPost(_linkedPostId!) ??
                              _fetchedLinkedPost;
                          if (linked == null) return const SizedBox.shrink();
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (_displayBody.isNotEmpty)
                                UiGap.v(theme.spacing.xs),
                              CommunityQuoteCard(
                                post: linked,
                                onTap: widget.onPostTap == null
                                    ? null
                                    : () => widget.onPostTap!(linked),
                                onAuthorTap: widget.onAuthorTap,
                                onTagTap: widget.onTagTap,
                              ),
                            ],
                          );
                        },
                      ),
                    UiGap.v(theme.spacing.xs),
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final compact = constraints.maxWidth < context.sz(320);
                        return Row(
                          children: [
                            UiButton(
                              label: comment.liked ? 'Liked' : 'Like',
                              tooltip: comment.liked ? 'Liked' : 'Like',
                              leadingIcon: comment.liked
                                  ? Icons.thumb_up
                                  : Icons.thumb_up_outlined,
                              iconOnly: compact,
                              size: UiSize.sm,
                              variant: UiVariant.ghost,
                              onPressed:
                                  _reacting ||
                                      (widget.onLike == null && repo == null)
                                  ? null
                                  : () => _react(),
                            ),
                            if (widget.canReply)
                              UiButton(
                                label: 'Reply',
                                tooltip: 'Reply',
                                leadingIcon: Icons.chat_bubble_outline,
                                iconOnly: compact,
                                size: UiSize.sm,
                                variant: UiVariant.ghost,
                                onPressed: () {
                                  setState(() => _expanded = true);
                                  widget.onReply(comment);
                                },
                              ),
                            CommunityEmojiPicker(
                              enabled: !_reacting,
                              onSelected: _react,
                            ),
                            if (repo != null)
                              UiDropdownMenu(
                                semanticLabel: 'Comment options',
                                items: <UiMenuItem>[
                                  if (author.id == widget.currentUserId)
                                    UiMenuItem(
                                      label: 'Edit comment',
                                      icon: Icons.edit_outlined,
                                      onTap: _handleEditComment,
                                    ),
                                  if (widget.depth == 0 &&
                                      widget.postAuthorId ==
                                          widget.currentUserId)
                                    UiMenuItem(
                                      label: comment.isPinned
                                          ? 'Unpin comment'
                                          : 'Pin comment',
                                      icon: Icons.push_pin_outlined,
                                      onTap: _handleTogglePin,
                                    ),
                                  UiMenuItem(
                                    label: 'Copy text',
                                    icon: Icons.copy_rounded,
                                    onTap: () {
                                      Clipboard.setData(
                                        ClipboardData(
                                          text: CommunityCommentLinkCodec.strip(
                                            comment.body,
                                          ),
                                        ),
                                      );
                                      UiToast.show(
                                        context,
                                        title: 'Copied to clipboard',
                                        intent: UiIntent.info,
                                      );
                                    },
                                  ),
                                  if (author.id == widget.currentUserId ||
                                      widget.postAuthorId ==
                                          widget.currentUserId)
                                    UiMenuItem(
                                      label: 'Delete comment',
                                      icon: Icons.delete_outline_rounded,
                                      destructive: true,
                                      onTap: _handleDeleteComment,
                                    ),
                                ],
                                child: const UiIconButton(
                                  icon: Icons.more_horiz_rounded,
                                  tooltip: 'Comment options',
                                  size: UiSize.xs,
                                  variant: UiVariant.ghost,
                                ),
                              ),
                            const Spacer(),
                            if (comment.likes > 0)
                              ConstrainedBox(
                                constraints: BoxConstraints(
                                  maxWidth: constraints.maxWidth * .4,
                                ),
                                child: UiButton(
                                  key: ValueKey(
                                    'comment-reactions-${comment.id}',
                                  ),
                                  label:
                                      '${comment.displayReactions.take(3).join(' ')} ${comment.likes}',
                                  variant: UiVariant.ghost,
                                  size: UiSize.xs,
                                  tooltip: 'View comment reactions',
                                  onPressed: repo == null
                                      ? null
                                      : () => CommunityReactionsDialog.show(
                                          context,
                                          repository: repo,
                                          targetId: comment.id,
                                          comment: true,
                                          onAuthorTap: widget.onAuthorTap,
                                        ),
                                ),
                              ),
                          ],
                        );
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (comment.replies.isNotEmpty)
            Align(
              alignment: Alignment.centerLeft,
              child: UiButton(
                label: _expanded
                    ? 'Hide replies'
                    : 'Show ${comment.replies.length} replies',
                variant: UiVariant.ghost,
                size: UiSize.xs,
                leadingIcon: _expanded ? Icons.expand_less : Icons.expand_more,
                onPressed: () => setState(() => _expanded = !_expanded),
              ),
            ),
          UiReveal(
            child:
                ((_expanded && comment.replies.isNotEmpty) ||
                    replyComposer != null)
                ? CommunityReplyBranch(
                    depth: widget.depth,
                    children: [
                      UiReveal(
                        child: _expanded
                            ? Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  for (final reply in comment.replies.take(
                                    _visibleReplies,
                                  ))
                                    CommunityDiscussionComment(
                                      key: ValueKey(reply.id),
                                      comment: reply,
                                      currentUserId: widget.currentUserId,
                                      postAuthorId: widget.postAuthorId,
                                      repository: repo,
                                      onReply: widget.onReply,
                                      onLike: widget.onLike,
                                      onAuthorTap: widget.onAuthorTap,
                                      onTagTap: widget.onTagTap,
                                      onPostTap: widget.onPostTap,
                                      replyingTo: comment.author,
                                      depth: widget.depth + 1,
                                      canReply: widget.canReply,
                                      replyComposerBuilder:
                                          widget.replyComposerBuilder,
                                    ),
                                  if (_visibleReplies < comment.replies.length)
                                    UiButton(
                                      label: 'See more replies',
                                      variant: UiVariant.ghost,
                                      onPressed: () =>
                                          setState(() => _visibleReplies += 5),
                                    ),
                                ],
                              )
                            : null,
                      ),
                      UiReveal(
                        child: replyComposer == null
                            ? null
                            : Padding(
                                padding: EdgeInsets.only(
                                  top: context.sp(theme.spacing.xs),
                                ),
                                child: replyComposer,
                              ),
                      ),
                    ],
                  )
                : null,
          ),
        ],
      ),
    );
    return content;
  }
}
