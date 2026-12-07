import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:alphajournal/core/flutter-ui/flutter_ui.dart';

/// Matches inline `#hashtag` tokens (e.g. `#Breakout`, `#Swing-Trade`,
/// `#Nifty50`) without colliding with Markdown ATX headings (`# Heading`)
/// or URL fragments (`https://site.com#anchor`).
class HashtagInlineSyntax extends md.InlineSyntax {
  HashtagInlineSyntax()
    : super(r'(?<![A-Za-z0-9_#/])#([A-Za-z][A-Za-z0-9_\-]{0,39})(?<![\-])');

  static final RegExp regex = RegExp(
    r'(?<![A-Za-z0-9_#/])#([A-Za-z][A-Za-z0-9_\-]{0,39})(?<![\-])',
  );

  @override
  RegExp get pattern => regex;

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    final String tag = (match[1] ?? '').trim();
    if (tag.isEmpty) return false;
    final md.Element el = md.Element.text('hashtag', '#$tag');
    el.attributes['tag'] = tag;
    parser.addNode(el);
    return true;
  }
}

/// Renders a clickable `#hashtag` token inside [RichMarkdownPreview].
class HashtagElementBuilder extends MarkdownElementBuilder {
  HashtagElementBuilder({this.onHashtagTap});

  final ValueChanged<String>? onHashtagTap;

  @override
  Widget? visitElementAfter(md.Element element, TextStyle? preferredStyle) {
    final String tag =
        (element.attributes['tag'] ?? element.textContent)
            .replaceFirst(RegExp(r'^#+'), '')
            .trim();
    if (tag.isEmpty) return null;

    return Builder(
      builder: (BuildContext context) {
        final colors = context.uiColors;
        final double fontSize =
            preferredStyle?.fontSize ?? context.uiText.body.fontSize ?? 14;
        return MouseRegion(
          cursor: onHashtagTap != null
              ? SystemMouseCursors.click
              : MouseCursor.defer,
          child: GestureDetector(
            onTap: onHashtagTap == null ? null : () => onHashtagTap!('#$tag'),
            child: Text(
              '#$tag',
              style: (preferredStyle ?? context.uiText.body).copyWith(
                fontSize: fontSize,
                fontWeight: FontWeight.w600,
                color: colors.info,
              ),
            ),
          ),
        );
      },
    );
  }
}
