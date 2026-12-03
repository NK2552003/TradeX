import 'dart:typed_data';
import 'package:flutter/material.dart';

import '../theme/ui_theme.dart';
import 'ui_common.dart';
import 'ui_remote_image.dart';

/// Avatar with initials fallback, presence dot and stacked group variant.
class UiAvatar extends StatelessWidget {
  const UiAvatar({
    super.key,
    this.imageUrl,
    this.imageProvider,
    this.name = '',
    this.child,
    this.size = UiSize.md,
    this.diameter,
    this.online = false,
    this.verified = false,
    this.verifiedColor,
    this.gradient,
    this.backgroundColor,
    this.textStyle,
    this.textColor,
    this.onTap,
  });

  final String? imageUrl;
  final ImageProvider? imageProvider;
  final String name;

  /// Optional content in place of initials, such as a reaction glyph.
  final Widget? child;
  final UiSize size;
  final double? diameter;
  final bool online;
  final bool verified;
  final Color? verifiedColor;
  final Gradient? gradient;
  final Color? backgroundColor;
  final TextStyle? textStyle;
  final Color? textColor;
  final VoidCallback? onTap;

  double _dim(BuildContext context) => diameter ?? size.avatar(context);

  String get _initials {
    final List<String> parts = name
        .trim()
        .split(RegExp(r'\s+'))
        .where((String p) => p.isNotEmpty)
        .toList();
    if (parts.isEmpty) return '?';
    if (parts.length == 1) return parts.first.substring(0, 1).toUpperCase();
    return (parts.first.substring(0, 1) + parts.last.substring(0, 1))
        .toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.ui;
    final double dim = _dim(context);
    final int? targetWidthPx = UiRemoteImage.resolveCacheWidth(
      context,
      logicalWidth: dim,
    );
    final String cleanUrl = imageUrl?.trim() ?? '';
    final bool hasImage = imageProvider != null || cleanUrl.isNotEmpty;
    final Widget fallbackChild =
        child ??
        Text(
          _initials,
          style: (textStyle ?? context.uiText.label).copyWith(
            color:
                textColor ??
                (gradient != null
                    ? Colors.white
                    : theme.colors.foregroundMuted),
            fontWeight: gradient != null ? FontWeight.w700 : null,
          ),
        );

    Widget? resolvedImage;
    if (imageProvider != null) {
      resolvedImage = Image(
        image: imageProvider!,
        width: dim,
        height: dim,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => const SizedBox.shrink(),
      );
    } else if (cleanUrl.isNotEmpty) {
      if (cleanUrl.startsWith('data:image')) {
        final Uint8List? bytes = UiRemoteImage.decodeDataUriBytes(cleanUrl);
        if (bytes != null) {
          resolvedImage = Image.memory(
            bytes,
            width: dim,
            height: dim,
            cacheWidth: targetWidthPx,
            fit: BoxFit.cover,
            gaplessPlayback: true,
            errorBuilder: (_, _, _) => const SizedBox.shrink(),
          );
        }
      } else {
        final String resizedUrl = UiRemoteImage.resizeImageUrl(
          cleanUrl,
          targetWidthPx: targetWidthPx,
        );
        resolvedImage = Image.network(
          resizedUrl,
          width: dim,
          height: dim,
          cacheWidth: targetWidthPx,
          fit: BoxFit.cover,
          gaplessPlayback: true,
          webHtmlElementStrategy: WebHtmlElementStrategy.fallback,
          errorBuilder: (_, _, _) => const SizedBox.shrink(),
        );
      }
    }

    Widget avatar = Container(
      width: dim,
      height: dim,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: gradient == null
            ? backgroundColor ?? theme.colors.surfaceMuted
            : null,
        gradient: gradient,
        border: Border.all(
          color: theme.colors.border,
          width: theme.borders.hairline,
        ),
      ),
      alignment: Alignment.center,
      child: Stack(
        fit: StackFit.expand,
        alignment: Alignment.center,
        children: <Widget>[
          Center(child: fallbackChild),
          if (hasImage && resolvedImage != null)
            ClipOval(child: resolvedImage),
        ],
      ),
    );

    if (online) {
      avatar = Stack(
        clipBehavior: Clip.none,
        children: <Widget>[
          avatar,
          Positioned(
            right: 0,
            bottom: 0,
            child: Container(
              width: dim * 0.3,
              height: dim * 0.3,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: theme.colors.bullish,
                border: Border.all(
                  color: theme.colors.surface,
                  width: theme.borders.thick,
                ),
              ),
            ),
          ),
        ],
      );
    }

    if (onTap == null) return avatar;
    return UiInteractive(onTap: onTap, builder: (_, _) => avatar);
  }
}

/// Overlapping avatar stack ("+12 traders following").
class UiAvatarGroup extends StatelessWidget {
  const UiAvatarGroup({
    super.key,
    required this.avatars,
    int? max,
    int? maxVisible,
    this.size = UiSize.sm,
    this.overlapFraction = 0.35,
  }) : assert(overlapFraction >= 0 && overlapFraction < 1),
       max = maxVisible ?? max ?? 4;

  final List<UiAvatar> avatars;
  final double overlapFraction;
  final int max;
  final UiSize size;

  @override
  Widget build(BuildContext context) {
    final theme = context.ui;
    final List<UiAvatar> shown = avatars.take(max).toList();
    final int overflow = avatars.length - shown.length;
    final double dim = size == UiSize.sm
        ? context.sz(theme.sizes.avatarSm)
        : context.sz(theme.sizes.avatarMd);
    final double overlap = dim * overlapFraction;
    final double totalWidth = shown.isEmpty
        ? 0
        : ((shown.length - 1 + (overflow > 0 ? 1 : 0)) * (dim - overlap) + dim);

    return SizedBox(
      height: dim,
      width: totalWidth,
      child: Stack(
        children: <Widget>[
          for (int i = 0; i < shown.length; i++)
            Positioned(
              left: i * (dim - overlap),
              width: dim,
              height: dim,
              child: Container(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: theme.colors.surface,
                    width: theme.borders.thick,
                  ),
                ),
                child: shown[i],
              ),
            ),
          if (overflow > 0)
            Positioned(
              left: shown.length * (dim - overlap),
              child: Container(
                width: dim,
                height: dim,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: theme.colors.surfaceMuted,
                  border: Border.all(
                    color: theme.colors.surface,
                    width: theme.borders.thick,
                  ),
                ),
                alignment: Alignment.center,
                child: Text(
                  '+$overflow',
                  style: context.uiText.caption.copyWith(
                    color: theme.colors.foregroundMuted,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
