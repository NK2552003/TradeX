import 'package:flutter/material.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart';
import 'package:alphajournal/features/community/models/community_models.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_design.dart';

/// Link preview card for external article and resource links in community posts.
///
/// Renders the real OpenGraph preview image when available (via [UiRemoteImage]),
/// falling back to a clean domain header card without placeholder map icons.
class CommunityLinkPreviewTile extends StatelessWidget {
  const CommunityLinkPreviewTile({
    super.key,
    required this.preview,
    this.onTap,
  });

  final CommunityLinkPreview preview;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final UiTheme theme = context.ui;
    final colors = theme.colors;
    final String? img = preview.imageUrl?.trim();
    final bool hasImage = img != null && img.startsWith('https://');

    return CommunityTile(
      onTap: onTap,
      background: colors.surfaceMuted,
      padding: EdgeInsets.zero,
      child: ClipRRect(
        borderRadius: context.radius(theme.radii.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            if (hasImage)
              SizedBox(
                height: context.sz(148),
                width: double.infinity,
                child: UiRemoteImage(
                  url: img,
                  fit: BoxFit.cover,
                  semanticLabel: preview.title,
                ),
              ),
            Padding(
              padding: EdgeInsets.all(context.sp(theme.spacing.sm)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Icon(
                        Icons.link_rounded,
                        size: context.sz(13),
                        color: colors.primary,
                      ),
                      SizedBox(width: context.sp(theme.spacing.xxs)),
                      Expanded(
                        child: Text(
                          preview.domain,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.uiText.caption.copyWith(
                            color: colors.foregroundSubtle,
                            fontSize: context.fs(11),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      Icon(
                        Icons.open_in_new_rounded,
                        size: context.sz(13),
                        color: colors.foregroundSubtle,
                      ),
                    ],
                  ),
                  SizedBox(height: context.sp(theme.spacing.xxs)),
                  Text(
                    preview.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: context.uiText.bodyStrong.copyWith(
                      color: colors.foreground,
                      fontSize: context.fs(13.5),
                    ),
                  ),
                  if (preview.description != null &&
                      preview.description!.trim().isNotEmpty) ...<Widget>[
                    SizedBox(height: context.sp(theme.spacing.xxs)),
                    Text(
                      preview.description!.trim(),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: context.uiText.caption.copyWith(
                        color: colors.foregroundMuted,
                        fontSize: context.fs(12),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
