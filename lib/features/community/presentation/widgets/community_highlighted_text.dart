import 'package:alphajournal/core/markdown_kit/markdown_preview.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart';

/// Renders post body text with highlighted and interactive `$TICKER` and `#tag` spans.
class CommunityHighlightedText extends StatefulWidget {
  const CommunityHighlightedText({
    super.key,
    required this.text,
    this.style,
    this.onTagTap,
    this.selectable = false,
  });

  final String text;
  final TextStyle? style;
  final ValueChanged<String>? onTagTap;
  final bool selectable;

  static final RegExp _tagRegex = RegExp(
    r'(alphajournal://[^\s\)]+|https?://[^\s\)]+|\$[A-Za-z\^][A-Za-z0-9_\.\-]{0,9}\b|#[A-Za-z0-9_]+|@[A-Za-z0-9_]+)',
  );
  static final RegExp _markdownRegex = RegExp(
    r'(^|\n)\s*(#{1,6} |[-*] |\d+\. |>|```)|\*[^*]+\*|`[^`]+`|\[[^\]]+\]\(',
  );
  static RegExp get tagRegex => _tagRegex;

  @override
  State<CommunityHighlightedText> createState() =>
      _CommunityHighlightedTextState();
}

class _CommunityHighlightedTextState extends State<CommunityHighlightedText> {
  bool _isMarkdown = false;
  List<({String text, bool isTag})> _segments =
      const <({String text, bool isTag})>[];
  final List<TapGestureRecognizer> _recognizers = <TapGestureRecognizer>[];

  @override
  void initState() {
    super.initState();
    _reparse();
  }

  @override
  void didUpdateWidget(covariant CommunityHighlightedText oldWidget) {
    super.didUpdateWidget(oldWidget);
    final bool textChanged = oldWidget.text != widget.text;
    final bool interactivityChanged =
        (oldWidget.onTagTap == null) != (widget.onTagTap == null);
    if (textChanged) {
      _reparse();
    } else if (interactivityChanged && !_isMarkdown) {
      _rebuildRecognizers();
    }
  }

  void _disposeRecognizers() {
    for (final TapGestureRecognizer r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
  }

  void _reparse() {
    _disposeRecognizers();
    _isMarkdown = CommunityHighlightedText._markdownRegex.hasMatch(widget.text);
    if (_isMarkdown) {
      _segments = const <({String text, bool isTag})>[];
      return;
    }

    final List<({String text, bool isTag})> parsed =
        <({String text, bool isTag})>[];
    int lastIndex = 0;
    for (final Match match in CommunityHighlightedText._tagRegex.allMatches(
      widget.text,
    )) {
      if (match.start > lastIndex) {
        parsed.add((
          text: widget.text.substring(lastIndex, match.start),
          isTag: false,
        ));
      }
      parsed.add((text: match.group(0)!, isTag: true));
      lastIndex = match.end;
    }
    if (lastIndex < widget.text.length) {
      parsed.add((text: widget.text.substring(lastIndex), isTag: false));
    }
    _segments = parsed;
    _rebuildRecognizers();
  }

  void _rebuildRecognizers() {
    _disposeRecognizers();
    if (widget.onTagTap == null) return;
    for (final segment in _segments) {
      if (!segment.isTag) continue;
      final String tag = segment.text;
      _recognizers.add(
        TapGestureRecognizer()..onTap = () => widget.onTagTap?.call(tag),
      );
    }
  }

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_isMarkdown) {
      return RichMarkdownPreview(
        data: widget.text,
        selectable: widget.selectable,
        maxCollapsedChars: 600,
        onOpenRef: (ref) => widget.onTagTap?.call(
          ref.kind == AppLinkKind.ticker ? '\$${ref.id}' : ref.id,
        ),
        onTapLink: (label, href, title) {
          if (href != null &&
              (href.startsWith('https://') ||
                  href.startsWith('http://') ||
                  href.startsWith('alphajournal://'))) {
            widget.onTagTap?.call(href);
          }
        },
      );
    }
    final UiTheme theme = context.ui;
    final TextStyle effectiveStyle =
        (widget.style ?? context.uiText.body.copyWith(height: 1.45)).copyWith(
          color: widget.style?.color ?? theme.colors.foreground,
        );
    final TextStyle tagStyle = effectiveStyle.copyWith(
      color: theme.colors.primary,
      fontWeight: FontWeight.w600,
    );

    final List<TextSpan> spans = <TextSpan>[];
    int recognizerIdx = 0;
    for (final segment in _segments) {
      if (segment.isTag) {
        final TapGestureRecognizer? recognizer =
            (widget.onTagTap != null && recognizerIdx < _recognizers.length)
            ? _recognizers[recognizerIdx++]
            : null;
        spans.add(
          TextSpan(text: segment.text, style: tagStyle, recognizer: recognizer),
        );
      } else {
        spans.add(TextSpan(text: segment.text, style: effectiveStyle));
      }
    }

    final TextSpan textSpan = TextSpan(style: effectiveStyle, children: spans);

    if (widget.selectable) {
      return SelectableText.rich(textSpan);
    }
    return Text.rich(textSpan);
  }
}
