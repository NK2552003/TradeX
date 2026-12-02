import 'package:flutter/material.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart';
// ignore: unnecessary_import
import 'package:alphajournal/core/flutter-ui/flutter_ui.dart';
import '../../data/community_repository.dart';
import '../../models/community_activity.dart';
import '../../models/community_models.dart';

class CommunityNetworkActivity extends StatefulWidget {
  const CommunityNetworkActivity({
    super.key,
    required this.repository,
    required this.postId,
    this.onAuthorTap,
    this.repostedBy,
  });
  final CommunityRepository repository;
  final String postId;
  final String? repostedBy;
  final ValueChanged<CommunityAuthor>? onAuthorTap;

  @override
  State<CommunityNetworkActivity> createState() =>
      _CommunityNetworkActivityState();
}

class _CommunityNetworkActivityState extends State<CommunityNetworkActivity> {
  late List<CommunityReaction> _activity;
  late List<CommunityAuthor> _reposts;
  late String _signature;

  @override
  void initState() {
    super.initState();
    _syncSnapshot();
    widget.repository.addListener(_onRepoChanged);
  }

  @override
  void didUpdateWidget(covariant CommunityNetworkActivity oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.repository != widget.repository) {
      oldWidget.repository.removeListener(_onRepoChanged);
      widget.repository.addListener(_onRepoChanged);
    }
    if (oldWidget.repository != widget.repository ||
        oldWidget.postId != widget.postId) {
      _syncSnapshot();
    }
  }

  @override
  void dispose() {
    widget.repository.removeListener(_onRepoChanged);
    super.dispose();
  }

  String _computeSignature(
    List<CommunityReaction> activity,
    List<CommunityAuthor> reposts,
  ) {
    final String rxPart = activity.isEmpty
        ? '0'
        : '${activity.length}:${activity.first.author.id}:${activity.first.author.displayName}:${activity.first.activityLabel}';
    final String rpPart = reposts.isEmpty
        ? '0'
        : '${reposts.length}:${reposts.first.id}:${reposts.first.displayName}';
    return '$rxPart|$rpPart';
  }

  void _syncSnapshot() {
    _activity = widget.repository.followedReactionsForPost(widget.postId);
    _reposts = widget.repository.followedRepostsForPost(widget.postId);
    _signature = _computeSignature(_activity, _reposts);
  }

  void _onRepoChanged() {
    if (!mounted) return;
    final nextActivity = widget.repository.followedReactionsForPost(
      widget.postId,
    );
    final nextReposts = widget.repository.followedRepostsForPost(widget.postId);
    final nextSignature = _computeSignature(nextActivity, nextReposts);
    if (nextSignature != _signature) {
      setState(() {
        _activity = nextActivity;
        _reposts = nextReposts;
        _signature = nextSignature;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final bool hasFallbackRepost =
        _reposts.isEmpty && (widget.repostedBy?.trim().isNotEmpty ?? false);
    if (_reposts.isEmpty && !hasFallbackRepost && _activity.isEmpty) {
      return const SizedBox.shrink();
    }
    final first = _activity.firstOrNull;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_reposts.isNotEmpty)
          CommunityActivityRow(
            name: _reposts.first.displayName,
            action: _reposts.length == 1
                ? 'reposted this'
                : 'and ${_reposts.length - 1} others you follow reposted this',
            onTap: widget.onAuthorTap == null
                ? null
                : () => widget.onAuthorTap!(_reposts.first),
          )
        else if (hasFallbackRepost)
          CommunityActivityRow(
            name: widget.repostedBy!.trim(),
            action: 'reposted this',
          ),
        if (_activity.isNotEmpty)
          CommunityActivityRow(
            name: first!.author.displayName,
            action: _activity.length == 1
                ? first.activityLabel
                : 'and ${_activity.length - 1} others you follow reacted to this',
            onTap: widget.onAuthorTap == null
                ? null
                : () => widget.onAuthorTap!(first.author),
          ),
      ],
    );
  }
}

/// Shared attribution spacing and connector for reactions and reposts.
class CommunityActivityRow extends StatelessWidget {
  const CommunityActivityRow({
    super.key,
    required this.name,
    required this.action,
    this.onTap,
  });
  final String name;
  final String action;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = context.ui;
    // The feed already supplies the post separator and top inset. Keep the
    // activity attached to its author header instead of adding a second rule.
    return Padding(
      padding: EdgeInsets.only(bottom: context.sp(theme.spacing.sm)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          ExcludeSemantics(
            child: SizedBox(
              width: context.sz(theme.sizes.avatarMd),
              child: Icon(
                Icons.south_rounded,
                size: context.sz(theme.sizes.iconSm),
                color: theme.colors.foregroundSubtle,
              ),
            ),
          ),
          UiGap.h(theme.spacing.sm),
          Expanded(
            child: UiInteractive(
              onTap: onTap,
              builder: (context, _) => Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: name,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    TextSpan(text: ' $action'),
                  ],
                ),
                style: context.uiText.caption,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
