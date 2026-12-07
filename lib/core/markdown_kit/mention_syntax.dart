import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:alphajournal/core/flutter-ui/flutter_ui.dart';

/// Matches `@handle` mentions in inline markdown while rejecting email
/// addresses (e.g. `user@gmail.com`) and trailing sentence punctuation
/// (e.g. `@john.doe.`).
///
/// Matches the same character rules as backend `private.emit_mentions()`:
/// starts with `[A-Za-z0-9_]`, allows `.` and `-` internally, 1–32 chars.
class MentionInlineSyntax extends md.InlineSyntax {
  MentionInlineSyntax()
    : super(r'(?<![A-Za-z0-9_.\-])@([A-Za-z0-9_][A-Za-z0-9_.\-]{0,31})(?<![.\-])');

  static final RegExp regex = RegExp(
    r'(?<![A-Za-z0-9_.\-])@([A-Za-z0-9_][A-Za-z0-9_.\-]{0,31})(?<![.\-])',
  );

  @override
  RegExp get pattern => regex;

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    final String handle = (match[1] ?? '').trim();
    if (handle.isEmpty) return false;
    final md.Element el = md.Element.text('mention', '@$handle');
    el.attributes['handle'] = handle;
    parser.addNode(el);
    return true;
  }
}

/// Renders a clickable `@handle` mention pill inside [RichMarkdownPreview].
class MentionElementBuilder extends MarkdownElementBuilder {
  MentionElementBuilder({this.onMentionTap});

  final ValueChanged<String>? onMentionTap;

  @override
  Widget? visitElementAfter(md.Element element, TextStyle? preferredStyle) {
    final String handle =
        (element.attributes['handle'] ?? element.textContent)
            .replaceFirst(RegExp(r'^@+'), '')
            .trim();
    if (handle.isEmpty) return null;

    return Builder(
      builder: (BuildContext context) {
        final colors = context.uiColors;
        final double fontSize =
            preferredStyle?.fontSize ?? context.uiText.body.fontSize ?? 14;
        return MouseRegion(
          cursor: onMentionTap != null
              ? SystemMouseCursors.click
              : MouseCursor.defer,
          child: GestureDetector(
            onTap: onMentionTap == null
                ? null
                : () => onMentionTap!('@$handle'),
            child: Container(
              padding: EdgeInsets.symmetric(
                horizontal: context.sp(4),
                vertical: context.sp(1),
              ),
              margin: EdgeInsets.symmetric(horizontal: context.sp(1)),
              decoration: BoxDecoration(
                color: colors.primary.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(context.sz(4)),
              ),
              child: Text(
                '@$handle',
                style: (preferredStyle ?? context.uiText.body).copyWith(
                  fontSize: fontSize,
                  fontWeight: FontWeight.w600,
                  color: colors.primary,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
