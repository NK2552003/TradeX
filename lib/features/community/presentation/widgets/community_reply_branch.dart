import 'package:flutter/material.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart';
// ignore: unnecessary_import
import 'package:alphajournal/core/flutter-ui/flutter_ui.dart';

/// A shared thread guide for existing replies and the editor beneath a comment.
class CommunityReplyBranch extends StatelessWidget {
  const CommunityReplyBranch({
    super.key,
    required this.children,
    this.depth = 0,
  });
  final List<Widget> children;
  final int depth;

  @override
  Widget build(BuildContext context) {
    final UiTheme theme = context.ui;
    return Padding(
      padding: EdgeInsets.only(
        left: context.sp(
          depth < 2 ? theme.spacing.sm : theme.spacing.xxs,
        ),
      ),
      child: Stack(
        children: [
          Positioned(
            top: context.sz(2),
            bottom: context.sz(6),
            left: 0,
            child: Container(
              width: 2,
              decoration: BoxDecoration(
                color: theme.colors.border.withValues(alpha: 0.78),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.only(
              left: context.sp(
                depth < 2 ? theme.spacing.md : theme.spacing.xs,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: children,
            ),
          ),
        ],
      ),
    );
  }
}
