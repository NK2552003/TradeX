import 'package:alphajournal/core/markdown_kit/markdown_preview.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart';

enum _CommunityTokenKind { plain, mention, hashtag, ticker, link }

/// Renders post and comment body text with interactive `@mentions`,
/// `$TICKER` cashtags, `#hashtags`, `alphajournal://` deep links, external
/// URLs, and full GitHub-Flavored Markdown (including mentions & hashtags
/// inside Markdown blocks).
class CommunityHighlightedText extends StatefulWidget {
  const CommunityHighlightedText({
    super.key,
    required this.text,
    this.style,
    this.onTagTap,
    this.onOpenRef,
    this.selectable = false,
    this.maxCollapsedChars = 600,
    this.maxLines,
    this.overflow,
  });

  final String text;
  final TextStyle? style;
  final ValueChanged<String>? onTagTap;
  final ValueChanged<AppLinkRef>? onOpenRef;
  final bool selectable;

  /// Character limit for Markdown "Show more" collapse. Pass `null` on detail
  /// views so full threads are never truncated.
  final int? maxCollapsedChars;
  final int? maxLines;
  final TextOverflow? overflow;

  /// Matches interactive tokens while:
  /// - supporting `.` and `-` inside `@handles` (matching backend `emit_mentions`)
  /// - rejecting email addresses (`user@gmail.com`) via negative lookbehind
  /// - supporting NSE `&` and exchange suffixes in `$TICKER` (`$M&M`, `$BAJFINANCE.NS`)
  /// - supporting hyphens in `#hashtags` (`#Swing-Trade`) without swallowing URL fragments
  /// - trimming trailing sentence punctuation from URLs
  static final RegExp _tagRegex = RegExp(
    r'(alphajournal://[^\s\)]+|https?://[^\s\)]+|(?<![\$\w])\$[A-Za-z\^][A-Za-z0-9&\.\-\_\^\=]{0,15}(?<![\.\-])(?!\$)|(?<![A-Za-z0-9_#/])#[A-Za-z][A-Za-z0-9_\-]{0,39}(?<![\-])|(?<![A-Za-z0-9_.\-])@[A-Za-z0-9_][A-Za-z0-9_.\-]{0,31}(?<![.\-]))',
  );

  static final RegExp _markdownRegex = RegExp(
    r'(^|\n)\s*(#{1,6} |[-*] |\d+\. |>|```|---+\s*$|\|[^\n]+\|\n\s*\|?[\s:-]+\|)|\*[^*\n]+\*|(?:^|[\s(])_{1,2}[^_\n]+_{1,2}(?=$|[\s).,!?;:])|`[^`\n]+`|~~[^~\n]+~~|==[^=\n]+==|\$\$[\s\S]+?\$\$|\[[^\]]+\]\(',
  );

  static final RegExp _trailingUrlPunct = RegExp(r'''[.,!?;:\])"'»”’]+$''');

  static RegExp get tagRegex => _tagRegex;

  @override
  State<CommunityHighlightedText> createState() =>
      _CommunityHighlightedTextState();
}

class _CommunityHighlightedTextState extends State<CommunityHighlightedText> {
  bool _isMarkdown = false;
  List<({String text, _CommunityTokenKind kind})> _segments =
      const <({String text, _CommunityTokenKind kind})>[];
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

  static _CommunityTokenKind _classify(String token) {
    if (token.startsWith('@')) return _CommunityTokenKind.mention;
    if (token.startsWith('#')) return _CommunityTokenKind.hashtag;
    if (token.startsWith(r'$')) return _CommunityTokenKind.ticker;
    return _CommunityTokenKind.link;
  }

  void _reparse() {
    _disposeRecognizers();
    _isMarkdown =
        widget.maxLines == null &&
        CommunityHighlightedText._markdownRegex.hasMatch(widget.text);
    if (_isMarkdown) {
      _segments = const <({String text, _CommunityTokenKind kind})>[];
      return;
    }

    final List<({String text, _CommunityTokenKind kind})> parsed =
        <({String text, _CommunityTokenKind kind})>[];
    int lastIndex = 0;
    for (final Match match in CommunityHighlightedText._tagRegex.allMatches(
      widget.text,
    )) {
      if (match.start > lastIndex) {
        parsed.add((
          text: widget.text.substring(lastIndex, match.start),
          kind: _CommunityTokenKind.plain,
        ));
      }
      String raw = match.group(0)!;
      String trailing = '';
      if (raw.startsWith('http://') ||
          raw.startsWith('https://') ||
          raw.startsWith('alphajournal://')) {
        final RegExpMatch? punct = CommunityHighlightedText._trailingUrlPunct
            .firstMatch(raw);
        if (punct != null && punct.start > 0) {
          trailing = raw.substring(punct.start);
          raw = raw.substring(0, punct.start);
        }
      }
      parsed.add((text: raw, kind: _classify(raw)));
      if (trailing.isNotEmpty) {
        parsed.add((text: trailing, kind: _CommunityTokenKind.plain));
      }
      lastIndex = match.end;
    }
    if (lastIndex < widget.text.length) {
      parsed.add((
        text: widget.text.substring(lastIndex),
        kind: _CommunityTokenKind.plain,
      ));
    }
    _segments = parsed;
    _rebuildRecognizers();
  }

  void _rebuildRecognizers() {
    _disposeRecognizers();
    if (widget.onTagTap == null) return;
    for (final segment in _segments) {
      if (segment.kind == _CommunityTokenKind.plain) continue;
      final String token = segment.text;
      _recognizers.add(
        TapGestureRecognizer()..onTap = () => widget.onTagTap?.call(token),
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
    final UiTheme theme = context.ui;
    final TextStyle effectiveStyle =
        (widget.style ?? context.uiText.body.copyWith(height: 1.45)).copyWith(
          color: widget.style?.color ?? theme.colors.foreground,
        );

    if (_isMarkdown) {
      return RichMarkdownPreview(
        data: widget.text,
        selectable: widget.selectable,
        maxCollapsedChars: widget.maxCollapsedChars,
        enableSocialTokens: true,
        baseTextStyle: effectiveStyle,
        onMentionTap: widget.onTagTap,
        onHashtagTap: widget.onTagTap,
        onOpenRef: (AppLinkRef ref) {
          if (ref.kind == AppLinkKind.ticker) {
            widget.onTagTap?.call('\$${ref.id}');
            return;
          }
          if (widget.onOpenRef != null) {
            widget.onOpenRef!(ref);
            return;
          }
          widget.onTagTap?.call(ref.id);
        },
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

    final TextStyle tickerStyle = effectiveStyle.copyWith(
      color: theme.colors.primary,
      fontWeight: FontWeight.w700,
    );
    final TextStyle mentionStyle = effectiveStyle.copyWith(
      color: theme.colors.primary,
      fontWeight: FontWeight.w600,
    );
    final TextStyle hashtagStyle = effectiveStyle.copyWith(
      color: theme.colors.info,
      fontWeight: FontWeight.w600,
    );
    final TextStyle linkStyle = effectiveStyle.copyWith(
      color: theme.colors.primary,
      decoration: TextDecoration.underline,
      decorationColor: theme.colors.primary.withValues(alpha: 0.65),
    );

    final List<TextSpan> spans = <TextSpan>[];
    int recognizerIdx = 0;
    for (final segment in _segments) {
      if (segment.kind != _CommunityTokenKind.plain) {
        final TapGestureRecognizer? recognizer =
            (widget.onTagTap != null && recognizerIdx < _recognizers.length)
            ? _recognizers[recognizerIdx++]
            : null;
        final TextStyle spanStyle = switch (segment.kind) {
          _CommunityTokenKind.ticker => tickerStyle,
          _CommunityTokenKind.mention => mentionStyle,
          _CommunityTokenKind.hashtag => hashtagStyle,
          _CommunityTokenKind.link => linkStyle,
          _CommunityTokenKind.plain => effectiveStyle,
        };
        spans.add(
          TextSpan(
            text: segment.text,
            style: spanStyle,
            recognizer: recognizer,
          ),
        );
      } else {
        spans.add(TextSpan(text: segment.text, style: effectiveStyle));
      }
    }

    final TextSpan textSpan = TextSpan(style: effectiveStyle, children: spans);

    if (widget.selectable) {
      return SelectableText.rich(textSpan, maxLines: widget.maxLines);
    }
    return Text.rich(
      textSpan,
      maxLines: widget.maxLines,
      overflow: widget.overflow ??
          (widget.maxLines != null ? TextOverflow.ellipsis : TextOverflow.clip),
    );
  }
}
