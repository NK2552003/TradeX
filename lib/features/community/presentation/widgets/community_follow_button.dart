import 'package:flutter/material.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart';
import 'package:alphajournal/core/notifications/push_service.dart';
// ignore: unnecessary_import
import 'package:alphajournal/core/flutter-ui/flutter_ui.dart';
import '../../data/community_repository.dart';

class CommunityFollowButton extends StatefulWidget {
  const CommunityFollowButton({
    super.key,
    required this.repository,
    required this.authorId,
    this.displayName = '',
    this.handle = '',
    this.avatarUrl,
    this.size = UiSize.sm,
    this.showBellSplit = true,
    this.iconOnlyOnMobile = true,
    this.outlinedFollow = false,
  });

  final CommunityRepository repository;
  final String authorId;
  final String displayName;
  final String handle;
  final String? avatarUrl;
  final UiSize size;
  final bool showBellSplit;
  final bool iconOnlyOnMobile;
  final bool outlinedFollow;

  @override
  State<CommunityFollowButton> createState() => _CommunityFollowButtonState();
}

class _CommunityFollowButtonState extends State<CommunityFollowButton> {
  bool _saving = false;

  Future<void> _toggleFollow() async {
    if (_saving) return;
    setState(() => _saving = true);
    final saved = await widget.repository.toggleFollow(widget.authorId);
    if (!mounted) return;
    setState(() => _saving = false);
    if (!saved) {
      UiToast.show(
        context,
        title: 'Could not update follow',
        message: 'Please sign in and try again.',
        intent: UiIntent.warning,
      );
    }
  }

  Future<void> _openNotifySheet() async {
    final loaded = await widget.repository.loadTraderNotifyPreference(
      widget.authorId,
      displayName: widget.displayName,
      handle: widget.handle,
      avatarUrl: widget.avatarUrl,
    );
    if (!mounted) return;
    await AppTraderNotifySheet.show(
      context,
      initial: loaded,
      pushDisabledHint:
          PushService.instance.isConfigured &&
          PushService.instance.status != 'subscribed',
      onEnablePush: PushService.instance.enable,
      onSave: widget.repository.setTraderNotifyPreference,
      onUnfollow: _toggleFollow,
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.repository,
    builder: (context, _) {
      final following = widget.repository.isFollowing(widget.authorId);
      final pref = widget.repository.traderNotifyPreferenceFor(
        widget.authorId,
        displayName: widget.displayName,
        handle: widget.handle,
        avatarUrl: widget.avatarUrl,
      );
      final cleanHandle = widget.handle.trim().isNotEmpty
          ? '@${widget.handle.trim().replaceFirst(RegExp(r'^@+'), '')}'
          : (widget.displayName.trim().isNotEmpty
                ? widget.displayName.trim()
                : 'trader');
      return AppFollowBellSplitButton(
        isFollowing: following,
        handleLabel: cleanHandle,
        size: widget.size,
        loading: _saving,
        outlinedFollow: widget.outlinedFollow,
        iconOnlyOnMobile: widget.iconOnlyOnMobile,
        preference: pref,
        onFollowTap: _saving ? null : _toggleFollow,
        onNotifyTap: widget.showBellSplit ? _openNotifySheet : null,
      );
    },
  );
}
