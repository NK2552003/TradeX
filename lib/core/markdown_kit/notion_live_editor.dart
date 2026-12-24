import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart' as quill;
import 'package:markdown/markdown.dart' as md;
import 'package:markdown_quill/markdown_quill.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart';
// ignore: unnecessary_import
import 'package:alphajournal/core/flutter-ui/flutter_ui.dart';
import 'package:alphajournal/core/markdown_kit/markdown_preview.dart';

/// Block command offered inside the Notion-like `/` slash palette.
class _NotionSlashBlock {
  const _NotionSlashBlock({
    required this.id,
    required this.label,
    required this.description,
    required this.keywords,
    required this.icon,
  });

  final String id;
  final String label;
  final String description;
  final String keywords;
  final IconData icon;

  bool matches(String query) {
    final String q = query.trim().toLowerCase();
    if (q.isEmpty) return true;
    return label.toLowerCase().contains(q) ||
        description.toLowerCase().contains(q) ||
        keywords.toLowerCase().contains(q);
  }
}

/// Notion-like live WYSIWYG rich-text editor backed by canonical Markdown.
///
/// Designed for writers who do not know Markdown syntax:
/// - Renders headings, bold, italic, strikethrough, inline code, checklists,
///   bullet/numbered lists, quotes, code blocks, links, and dividers live as
///   formatted visual blocks while keeping [controller] synchronized as clean
///   portable Markdown.
/// - Supports typing `/` at the start of any line to open a live block palette
///   (headings, checklist, quote, code, divider, trade thesis, setup levels).
/// - Automatically converts familiar shortcuts (`# `, `## `, `### `, `- `,
///   `1. `, `> `, `[] `) into visual blocks in real time.
/// - Strictly enforces owner/author edit policy via [canEdit]: when `false`,
///   no editable surface or toolbar is mounted and the document renders as a
///   read-only preview with an ownership notice.
class NotionLiveEditor extends StatefulWidget {
  const NotionLiveEditor({
    super.key,
    required this.controller,
    this.canEdit = true,
    this.readOnlyNotice,
    this.placeholder = 'Start writing, or type / for blocks…',
    this.onChanged,
    this.expands = true,
    this.compact = false,
    this.minHeight = 160,
    this.maxHeight,
    this.focusNode,
    this.scrollController,
    this.padding,
    this.showToolbar = true,
  });

  /// Canonical Markdown [TextEditingController]. External updates (templates,
  /// AI refactor, ticker chips, attachment links) sync into the live canvas.
  final TextEditingController controller;

  /// Strict owner/author authorization flag. When `false`, the editor locks to
  /// read-only preview mode and blocks all formatting or text mutations.
  final bool canEdit;

  /// Optional banner copy displayed when [canEdit] is `false`.
  final String? readOnlyNotice;

  /// Placeholder text displayed when the live canvas is empty.
  final String placeholder;

  /// Fired whenever visual edits update the canonical Markdown controller.
  final VoidCallback? onChanged;

  /// When `true` (Writing Desk full/split panes), the editor fills available
  /// vertical height. When `false` (Community post composer), sizes between
  /// [minHeight] and [maxHeight].
  final bool expands;

  /// Compact toolbar density for inline composers such as Community posts.
  final bool compact;

  final double minHeight;
  final double? maxHeight;
  final FocusNode? focusNode;
  final ScrollController? scrollController;
  final EdgeInsetsGeometry? padding;
  final bool showToolbar;

  @override
  State<NotionLiveEditor> createState() => NotionLiveEditorState();
}

class NotionLiveEditorState extends State<NotionLiveEditor> {
  static const List<_NotionSlashBlock> _slashBlocks = <_NotionSlashBlock>[
    _NotionSlashBlock(
      id: 'h1',
      label: 'Heading 1',
      description: 'Large section title',
      keywords: 'title h1 big header',
      icon: Icons.looks_one_outlined,
    ),
    _NotionSlashBlock(
      id: 'h2',
      label: 'Heading 2',
      description: 'Medium subsection heading',
      keywords: 'subtitle h2 header',
      icon: Icons.looks_two_outlined,
    ),
    _NotionSlashBlock(
      id: 'h3',
      label: 'Heading 3',
      description: 'Compact block heading',
      keywords: 'h3 small header',
      icon: Icons.looks_3_outlined,
    ),
    _NotionSlashBlock(
      id: 'bullet',
      label: 'Bulleted list',
      description: 'Simple bullet points',
      keywords: 'list ul bullets',
      icon: Icons.format_list_bulleted_rounded,
    ),
    _NotionSlashBlock(
      id: 'numbered',
      label: 'Numbered list',
      description: 'Ordered step-by-step list',
      keywords: 'list ol ordered steps',
      icon: Icons.format_list_numbered_rounded,
    ),
    _NotionSlashBlock(
      id: 'todo',
      label: 'To-do checklist',
      description: 'Interactive checkable task items',
      keywords: 'checklist task checkbox todo',
      icon: Icons.check_box_outlined,
    ),
    _NotionSlashBlock(
      id: 'quote',
      label: 'Quote / Callout',
      description: 'Highlight key thesis or conviction',
      keywords: 'blockquote callout thesis note',
      icon: Icons.format_quote_rounded,
    ),
    _NotionSlashBlock(
      id: 'code',
      label: 'Code / Formula block',
      description: 'Monospace rules, scripts, or levels',
      keywords: 'code snippet pine script formula',
      icon: Icons.code_rounded,
    ),
    _NotionSlashBlock(
      id: 'divider',
      label: 'Divider',
      description: 'Visual horizontal separator',
      keywords: 'hr rule line separator',
      icon: Icons.horizontal_rule_rounded,
    ),
    _NotionSlashBlock(
      id: 'setup',
      label: 'Trade Setup Plan',
      description: 'Entry, Stop Loss, Target & Risk block',
      keywords: 'trade entry stop target risk plan',
      icon: Icons.candlestick_chart_outlined,
    ),
    _NotionSlashBlock(
      id: 'thesis',
      label: 'Thesis Callout',
      description: 'Structured conviction & invalidation note',
      keywords: 'thesis invalidation catalyst bias',
      icon: Icons.lightbulb_outline_rounded,
    ),
  ];

  static final Map<UiEditorAction, quill.Attribute> _toolbarFormats =
      <UiEditorAction, quill.Attribute>{
        UiEditorAction.bold: quill.Attribute.bold,
        UiEditorAction.italic: quill.Attribute.italic,
        UiEditorAction.strikethrough: quill.Attribute.strikeThrough,
        UiEditorAction.quote: quill.Attribute.blockQuote,
        UiEditorAction.bulletList: quill.Attribute.ul,
        UiEditorAction.numberedList: quill.Attribute.ol,
        UiEditorAction.codeBlock: quill.Attribute.codeBlock,
      };

  late final MarkdownToDelta _fromMarkdown = MarkdownToDelta(
    markdownDocument: md.Document(
      encodeHtml: false,
      extensionSet: md.ExtensionSet.gitHubFlavored,
      blockSyntaxes: const <md.BlockSyntax>[EmbeddableTableSyntax()],
    ),
    customElementToEmbeddable: {
      EmbeddableTable.tableType: EmbeddableTable.fromMdSyntax,
      'hr': (Map<String, String> _) => quill.BlockEmbed('divider', '---'),
    },
  );

  late final DeltaToMarkdown _toMarkdown = DeltaToMarkdown(
    customEmbedHandlers: {
      EmbeddableTable.tableType: EmbeddableTable.toMdSyntax,
      'divider': (embed, out) {
        out.write('\n---\n');
      },
    },
  );

  late final quill.QuillController _quill;
  FocusNode? _ownedFocus;
  ScrollController? _ownedScroll;

  FocusNode get _focus => widget.focusNode ?? (_ownedFocus ??= FocusNode());
  ScrollController get _scroll =>
      widget.scrollController ?? (_ownedScroll ??= ScrollController());

  String _lastDeltaJson = '';
  bool _syncing = false;
  String? _slashQuery;

  @override
  void initState() {
    super.initState();
    _quill = quill.QuillController(
      document: _safeDocumentFromMarkdown(widget.controller.text),
      selection: const TextSelection.collapsed(offset: 0),
      readOnly: !widget.canEdit,
    );
    _lastDeltaJson = jsonEncode(_quill.document.toDelta().toJson());
    _quill.addListener(_onQuillChanged);
    widget.controller.addListener(_onExternalSourceChanged);
  }

  @override
  void didUpdateWidget(covariant NotionLiveEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onExternalSourceChanged);
      widget.controller.addListener(_onExternalSourceChanged);
      _onExternalSourceChanged();
    }
    if (oldWidget.canEdit != widget.canEdit) {
      _quill.readOnly = !widget.canEdit;
      if (!widget.canEdit && _slashQuery != null) {
        _slashQuery = null;
      }
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onExternalSourceChanged);
    _quill.removeListener(_onQuillChanged);
    _quill.dispose();
    _ownedFocus?.dispose();
    _ownedScroll?.dispose();
    super.dispose();
  }

  quill.Document _safeDocumentFromMarkdown(String raw) {
    final String normalized = raw.replaceAll('\r\n', '\n');
    if (normalized.isEmpty) {
      return quill.Document();
    }
    try {
      final delta = _fromMarkdown.convert(normalized);
      if (delta.isEmpty) return quill.Document();
      return quill.Document.fromDelta(delta);
    } catch (_) {
      return quill.Document()..insert(0, normalized);
    }
  }

  String _safeMarkdownFromDocument() {
    try {
      final String converted = _toMarkdown.convert(_quill.document.toDelta());
      return converted.trimRight();
    } catch (_) {
      return _quill.document.toPlainText().trimRight();
    }
  }

  void _onExternalSourceChanged() {
    if (_syncing) return;
    final String currentMd = _safeMarkdownFromDocument();
    final String incoming = widget.controller.text.replaceAll('\r\n', '\n');
    if (currentMd.trimRight() == incoming.trimRight()) return;

    _syncing = true;
    try {
      _quill.document = _safeDocumentFromMarkdown(incoming);
      _lastDeltaJson = jsonEncode(_quill.document.toDelta().toJson());
      _slashQuery = null;
    } finally {
      _syncing = false;
    }
    if (mounted) setState(() {});
  }

  void _onQuillChanged() {
    if (_syncing || !widget.canEdit) return;

    // Live Notion-style typing shortcuts (e.g. `# `, `## `, `- `, `1. `, `> `, `[] `).
    if (_tryApplyLiveShortcut()) {
      return;
    }

    final delta = _quill.document.toDelta();
    final String serialized = jsonEncode(delta.toJson());
    if (serialized != _lastDeltaJson) {
      _lastDeltaJson = serialized;
      _syncing = true;
      try {
        final String mdText = _safeMarkdownFromDocument();
        widget.controller.value = TextEditingValue(
          text: mdText,
          selection: TextSelection.collapsed(offset: mdText.length),
        );
      } finally {
        _syncing = false;
      }
      widget.onChanged?.call();
    }

    final String plain = _quill.document.toPlainText();
    final int offset = _quill.selection.baseOffset.clamp(0, plain.length);
    final String linePrefix = plain.substring(0, offset).split('\n').last;
    final RegExpMatch? match = RegExp(
      r'^/([a-zA-Z0-9 ]*)$',
    ).firstMatch(linePrefix);
    final String? nextSlash = match?.group(1);
    if (mounted && nextSlash != _slashQuery) {
      setState(() => _slashQuery = nextSlash);
    } else if (mounted) {
      // Refresh active toolbar button highlights on selection changes.
      setState(() {});
    }
  }

  /// Detects Notion-style markdown prefix shortcuts typed at the start of a
  /// line (`# `, `## `, `### `, `- `, `* `, `1. `, `> `, `[] `) and converts
  /// them live into visual Quill blocks.
  bool _tryApplyLiveShortcut() {
    final TextSelection sel = _quill.selection;
    if (!sel.isCollapsed || sel.baseOffset <= 0) return false;
    final String plain = _quill.document.toPlainText();
    final int offset = sel.baseOffset.clamp(0, plain.length);
    final int lineStart = plain.lastIndexOf('\n', offset - 1) + 1;
    final String prefix = plain.substring(lineStart, offset);

    if (prefix == '--- ') {
      _syncing = true;
      try {
        _quill.replaceText(
          lineStart,
          prefix.length,
          quill.BlockEmbed('divider', '---'),
          TextSelection.collapsed(offset: lineStart + 1),
        );
        _quill.replaceText(
          lineStart + 1,
          0,
          '\n',
          TextSelection.collapsed(offset: lineStart + 2),
        );
        _lastDeltaJson = jsonEncode(_quill.document.toDelta().toJson());
        final String mdText = _safeMarkdownFromDocument();
        widget.controller.value = TextEditingValue(
          text: mdText,
          selection: TextSelection.collapsed(offset: mdText.length),
        );
      } finally {
        _syncing = false;
      }
      widget.onChanged?.call();
      if (mounted) setState(() => _slashQuery = null);
      return true;
    }

    quill.Attribute? targetAttr;
    switch (prefix) {
      case '# ':
        targetAttr = quill.Attribute.h1;
      case '## ':
        targetAttr = quill.Attribute.h2;
      case '### ':
        targetAttr = quill.Attribute.h3;
      case '- ':
      case '* ':
        targetAttr = quill.Attribute.ul;
      case '1. ':
        targetAttr = quill.Attribute.ol;
      case '> ':
        targetAttr = quill.Attribute.blockQuote;
      case '[] ':
      case '[ ] ':
        targetAttr = quill.Attribute.unchecked;
      case '[x] ':
      case '[X] ':
        targetAttr = quill.Attribute.checked;
      case '``` ':
        targetAttr = quill.Attribute.codeBlock;
      default:
        return false;
    }

    _syncing = true;
    try {
      _quill.replaceText(
        lineStart,
        prefix.length,
        '',
        TextSelection.collapsed(offset: lineStart),
      );
      _quill.formatText(lineStart, 0, targetAttr);
      _lastDeltaJson = jsonEncode(_quill.document.toDelta().toJson());
      final String mdText = _safeMarkdownFromDocument();
      widget.controller.value = TextEditingValue(
        text: mdText,
        selection: TextSelection.collapsed(offset: mdText.length),
      );
    } finally {
      _syncing = false;
    }
    widget.onChanged?.call();
    if (mounted) setState(() => _slashQuery = null);
    return true;
  }

  void _toggleAttribute(quill.Attribute attribute) {
    if (!widget.canEdit) return;
    final Map<String, quill.Attribute> current =
        _quill.getSelectionStyle().attributes;
    final bool isActive = current[attribute.key]?.value == attribute.value;
    _quill.formatSelection(
      isActive ? quill.Attribute.clone(attribute, null) : attribute,
    );
    _focus.requestFocus();
    if (mounted) setState(() {});
  }

  void _handleToolbarAction(UiEditorAction action) {
    if (!widget.canEdit) return;
    if (action == UiEditorAction.undo) {
      _quill.undo();
      _focus.requestFocus();
      if (mounted) setState(() {});
      return;
    }
    if (action == UiEditorAction.redo) {
      _quill.redo();
      _focus.requestFocus();
      if (mounted) setState(() {});
      return;
    }
    if (action == UiEditorAction.link) {
      _openLinkDialog();
      return;
    }
    final quill.Attribute? attr = _toolbarFormats[action];
    if (attr != null) {
      _toggleAttribute(attr);
    }
  }

  int get _maxInsertOffset {
    final int len = _quill.document.length;
    return len > 0 ? len - 1 : 0;
  }

  void _insertDivider() {
    if (!widget.canEdit) return;
    final int pos = _quill.selection.baseOffset.clamp(0, _maxInsertOffset);
    _quill.replaceText(
      pos,
      0,
      quill.BlockEmbed('divider', '---'),
      TextSelection.collapsed(offset: pos + 1),
    );
    _quill.replaceText(
      pos + 1,
      0,
      '\n',
      TextSelection.collapsed(offset: pos + 2),
    );
    _focus.requestFocus();
  }

  void _insertStructuredTemplate(String markdownSnippet) {
    if (!widget.canEdit) return;
    final int pos = _quill.selection.baseOffset.clamp(0, _maxInsertOffset);
    _quill.replaceText(
      pos,
      0,
      markdownSnippet,
      TextSelection.collapsed(offset: pos + markdownSnippet.length),
    );
    _focus.requestFocus();
  }

  void _applySlashBlock(_NotionSlashBlock block) {
    if (!widget.canEdit) return;
    final int queryLen = (_slashQuery?.length ?? 0) + 1;
    final int end = _quill.selection.baseOffset.clamp(0, _maxInsertOffset);
    final int start = (end - queryLen).clamp(0, end);
    _quill.replaceText(
      start,
      end - start,
      '',
      TextSelection.collapsed(offset: start),
    );

    switch (block.id) {
      case 'h1':
        _toggleAttribute(quill.Attribute.h1);
      case 'h2':
        _toggleAttribute(quill.Attribute.h2);
      case 'h3':
        _toggleAttribute(quill.Attribute.h3);
      case 'bullet':
        _toggleAttribute(quill.Attribute.ul);
      case 'numbered':
        _toggleAttribute(quill.Attribute.ol);
      case 'todo':
        _toggleAttribute(quill.Attribute.unchecked);
      case 'quote':
        _toggleAttribute(quill.Attribute.blockQuote);
      case 'code':
        _toggleAttribute(quill.Attribute.codeBlock);
      case 'divider':
        _insertDivider();
      case 'setup':
        _insertStructuredTemplate(
          'Setup: \nEntry: \nStop Loss: \nTarget: \nRisk (R): \n',
        );
      case 'thesis':
        _toggleAttribute(quill.Attribute.blockQuote);
        _insertStructuredTemplate('Thesis:  | Invalidation: ');
    }
    setState(() => _slashQuery = null);
  }

  Future<void> _openLinkDialog() async {
    if (!widget.canEdit) return;
    String rawUrl = '';
    final TextSelection selection = _quill.selection;
    final bool? confirmed = await UiDialog.show<bool>(
      context,
      child: UiDialog(
        title: 'Insert link',
        content: UiInput(
          label: 'Web address (https://)',
          hintText: 'https://alphajournal.in',
          keyboardType: TextInputType.url,
          onChanged: (String value) => rawUrl = value,
        ),
        actions: <Widget>[
          UiButton(
            label: 'Cancel',
            variant: UiVariant.ghost,
            onPressed: () => Navigator.pop(context, false),
          ),
          UiButton(
            label: 'Insert',
            onPressed: () => Navigator.pop(context, true),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    final Uri? uri = Uri.tryParse(rawUrl.trim());
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      UiToast.error(
        context,
        title: 'Invalid link',
        message: 'Enter a valid http:// or https:// web address.',
      );
      return;
    }
    final String safeUrl = uri.toString();
    if (selection.isCollapsed) {
      final int pos = selection.baseOffset.clamp(0, _quill.document.length - 1);
      _quill.replaceText(
        pos,
        0,
        safeUrl,
        TextSelection(baseOffset: pos, extentOffset: pos + safeUrl.length),
      );
    } else {
      _quill.updateSelection(selection, quill.ChangeSource.local);
    }
    _quill.formatSelection(quill.LinkAttribute(safeUrl));
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.ui;
    final colors = theme.colors;

    // Strict owner/author read-only boundary: never mount an editable Quill
    // surface or formatting bar when the viewer is not the owner/author.
    if (!widget.canEdit) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: widget.expands ? MainAxisSize.max : MainAxisSize.min,
        children: <Widget>[
          Padding(
            padding: EdgeInsets.only(bottom: context.sp(theme.spacing.sm)),
            child: UiCallout(
              title: 'Read-only · Owner only',
              message:
                  widget.readOnlyNotice ??
                  'Only the owner or original author can edit this document.',
              intent: UiIntent.info,
              icon: Icons.lock_outline_rounded,
            ),
          ),
          if (widget.expands)
            Expanded(
              child: SingleChildScrollView(
                padding:
                    widget.padding ??
                    EdgeInsets.all(context.sp(theme.spacing.md)),
                child: RichMarkdownPreview(data: widget.controller.text),
              ),
            )
          else
            Padding(
              padding:
                  widget.padding ??
                  EdgeInsets.all(context.sp(theme.spacing.sm)),
              child: RichMarkdownPreview(data: widget.controller.text),
            ),
        ],
      );
    }

    quill.DefaultTextBlockStyle blockStyle(TextStyle style, {double gap = 8}) =>
        quill.DefaultTextBlockStyle(
          style,
          const quill.HorizontalSpacing(0, 0),
          quill.VerticalSpacing(0, context.sp(gap)),
          const quill.VerticalSpacing(0, 0),
          null,
        );

    final Map<String, quill.Attribute> activeAttrs =
        _quill.getSelectionStyle().attributes;
    final Set<UiEditorAction> activeActions = <UiEditorAction>{
      for (final MapEntry<UiEditorAction, quill.Attribute> entry
          in _toolbarFormats.entries)
        if (activeAttrs[entry.value.key]?.value == entry.value.value) entry.key,
    };

    final List<_NotionSlashBlock> matchingSlash = _slashQuery == null
        ? const <_NotionSlashBlock>[]
        : _slashBlocks
              .where((_NotionSlashBlock b) => b.matches(_slashQuery!))
              .toList(growable: false);

    final TextStyle bodyStyle = context.uiText.body.copyWith(
      color: colors.foreground,
      height: 1.6,
    );

    final ThemeData baseMaterialTheme = Theme.of(context);
    final ThemeData editorTheme = baseMaterialTheme.copyWith(
      brightness: theme.brightness,
      colorScheme: baseMaterialTheme.colorScheme.copyWith(
        brightness: theme.brightness,
        primary: colors.primary,
        onPrimary: colors.onPrimary,
        surface: colors.surface,
        onSurface: colors.foreground,
      ),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: colors.primary,
        selectionColor: colors.primary.withValues(alpha: 0.24),
        selectionHandleColor: colors.primary,
      ),
      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith<Color?>(
          (Set<WidgetState> states) => states.contains(WidgetState.selected)
              ? colors.primary
              : Colors.transparent,
        ),
        checkColor: WidgetStatePropertyAll<Color>(colors.onPrimary),
        side: BorderSide(color: colors.borderStrong, width: 1.5),
      ),
    );

    final Widget editorCanvas = Theme(
      data: editorTheme,
      child: DefaultTextStyle(
        style: bodyStyle,
        child: quill.QuillEditor(
          controller: _quill,
          focusNode: _focus,
          scrollController: _scroll,
          config: quill.QuillEditorConfig(
            expands: widget.expands,
            padding:
                widget.padding ??
                EdgeInsets.symmetric(
                  horizontal: context.sp(
                    widget.compact ? theme.spacing.sm : theme.spacing.md,
                  ),
                  vertical: context.sp(
                    widget.compact ? theme.spacing.sm : theme.spacing.md,
                  ),
                ),
            placeholder: widget.placeholder,
            embedBuilders: const <quill.EmbedBuilder>[
              _NotionEmbedBuilder('image'),
              _NotionEmbedBuilder(EmbeddableTable.tableType),
              _NotionEmbedBuilder('divider'),
            ],
            unknownEmbedBuilder: const _NotionEmbedBuilder('unknown'),
            customStyles: quill.DefaultStyles(
              paragraph: blockStyle(bodyStyle, gap: theme.spacing.sm),
              h1: blockStyle(
                context.uiText.display.copyWith(
                  color: colors.foreground,
                  fontSize: widget.compact ? 22 : 26,
                  fontWeight: FontWeight.w700,
                  height: 1.25,
                  letterSpacing: -0.4,
                ),
                gap: theme.spacing.sm,
              ),
              h2: blockStyle(
                context.uiText.heading.copyWith(
                  color: colors.foreground,
                  fontSize: widget.compact ? 18 : 21,
                  fontWeight: FontWeight.w700,
                  height: 1.3,
                  letterSpacing: -0.2,
                ),
                gap: theme.spacing.xs,
              ),
              h3: blockStyle(
                context.uiText.title.copyWith(
                  color: colors.foreground,
                  fontSize: widget.compact ? 15.5 : 17,
                  fontWeight: FontWeight.w600,
                  height: 1.35,
                ),
                gap: theme.spacing.xs,
              ),
              h4: blockStyle(
                context.uiText.subheading.copyWith(
                  color: colors.foreground,
                  fontSize: widget.compact ? 14.5 : 15.5,
                  fontWeight: FontWeight.w600,
                  height: 1.4,
                ),
                gap: theme.spacing.xs,
              ),
              h5: blockStyle(
                context.uiText.bodyStrong.copyWith(
                  color: colors.foreground,
                  fontSize: context.fs(14),
                  fontWeight: FontWeight.w600,
                  height: 1.45,
                ),
                gap: theme.spacing.xxs,
              ),
              h6: blockStyle(
                context.uiText.bodyStrong.copyWith(
                  color: colors.foregroundMuted,
                  fontSize: context.fs(13),
                  fontWeight: FontWeight.w600,
                  height: 1.45,
                ),
                gap: theme.spacing.xxs,
              ),
              lists: quill.DefaultListBlockStyle(
                bodyStyle,
                const quill.HorizontalSpacing(0, 0),
                quill.VerticalSpacing(
                  context.sp(theme.spacing.xxs),
                  context.sp(theme.spacing.xs),
                ),
                const quill.VerticalSpacing(0, 0),
                null,
                null,
              ),
              leading: blockStyle(
                context.uiText.body.copyWith(
                  color: colors.foregroundMuted,
                  height: 1.6,
                ),
                gap: 0,
              ),
              bold: const TextStyle(fontWeight: FontWeight.w700),
              italic: const TextStyle(fontStyle: FontStyle.italic),
              strikeThrough: TextStyle(
                decoration: TextDecoration.lineThrough,
                decorationColor: colors.foregroundMuted,
              ),
              underline: TextStyle(
                decoration: TextDecoration.underline,
                decorationColor: colors.foreground,
              ),
              quote: quill.DefaultTextBlockStyle(
                context.uiText.body.copyWith(
                  color: colors.foregroundMuted,
                  fontStyle: FontStyle.italic,
                  height: 1.55,
                ),
                const quill.HorizontalSpacing(14, 10),
                quill.VerticalSpacing(
                  context.sp(theme.spacing.xs),
                  context.sp(theme.spacing.xs),
                ),
                const quill.VerticalSpacing(0, 0),
                BoxDecoration(
                  color: colors.surfaceMuted.withValues(alpha: 0.45),
                  border: Border(
                    left: BorderSide(color: colors.primary, width: 3),
                  ),
                ),
              ),
              code: quill.DefaultTextBlockStyle(
                context.uiText.mono.copyWith(
                  fontSize: context.fs(13),
                  color: colors.foreground,
                  height: 1.5,
                ),
                const quill.HorizontalSpacing(12, 12),
                quill.VerticalSpacing(
                  context.sp(theme.spacing.xs),
                  context.sp(theme.spacing.xs),
                ),
                const quill.VerticalSpacing(0, 0),
                BoxDecoration(
                  color: colors.surfaceMuted,
                  borderRadius: context.radius(theme.radii.sm),
                  border: Border.all(
                    color: colors.border,
                    width: theme.borders.hairline,
                  ),
                ),
              ),
              inlineCode: quill.InlineCodeStyle(
                style: context.uiText.mono.copyWith(
                  fontSize: context.fs(12.5),
                  color: colors.primary,
                  backgroundColor: colors.surfaceMuted,
                ),
              ),
              placeHolder: blockStyle(
                context.uiText.body.copyWith(
                  color: colors.foregroundSubtle,
                  height: 1.6,
                ),
              ),
              link: context.uiText.body.copyWith(
                color: colors.primary,
                decoration: TextDecoration.underline,
                decorationColor: colors.primary,
              ),
            ),
          ),
        ),
      ),
    );

    final Widget slashPalette = matchingSlash.isEmpty
        ? const SizedBox.shrink()
        : Padding(
            padding: EdgeInsets.only(
              top: context.sp(theme.spacing.xs),
              bottom: context.sp(theme.spacing.xs),
            ),
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: context.sz(220)),
              child: UiCard(
                variant: UiCardVariant.outlined,
                padding: EdgeInsets.all(context.sp(theme.spacing.xs)),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: context.sp(theme.spacing.xs),
                        vertical: context.sp(theme.spacing.xxs),
                      ),
                      child: Row(
                        children: <Widget>[
                          Icon(
                            Icons.auto_awesome_mosaic_outlined,
                            size: context.sz(14),
                            color: colors.primary,
                          ),
                          SizedBox(width: context.sp(theme.spacing.xs)),
                          Text(
                            'Insert block',
                            style: context.uiText.caption.copyWith(
                              color: colors.foregroundMuted,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const Spacer(),
                          Text(
                            'No Markdown needed',
                            style: context.uiText.caption.copyWith(
                              color: colors.foregroundSubtle,
                              fontSize: context.fs(11),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Flexible(
                      child: ListView.builder(
                        shrinkWrap: true,
                        itemCount: matchingSlash.length,
                        itemBuilder: (BuildContext context, int index) {
                          final _NotionSlashBlock item = matchingSlash[index];
                          return InkWell(
                            borderRadius: context.radius(theme.radii.sm),
                            onTap: () => _applySlashBlock(item),
                            child: Padding(
                              padding: EdgeInsets.symmetric(
                                horizontal: context.sp(theme.spacing.sm),
                                vertical: context.sp(theme.spacing.xs),
                              ),
                              child: Row(
                                children: <Widget>[
                                  Icon(
                                    item.icon,
                                    size: context.sz(18),
                                    color: colors.primary,
                                  ),
                                  SizedBox(width: context.sp(theme.spacing.sm)),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      children: <Widget>[
                                        Text(
                                          item.label,
                                          style: context.uiText.bodyStrong
                                              .copyWith(fontSize: context.fs(13)),
                                        ),
                                        Text(
                                          item.description,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: context.uiText.caption
                                              .copyWith(
                                                color: colors.foregroundMuted,
                                                fontSize: context.fs(11.5),
                                              ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );

    final bool h1Active =
        activeAttrs[quill.Attribute.h1.key]?.value == quill.Attribute.h1.value;
    final bool h2Active =
        activeAttrs[quill.Attribute.h2.key]?.value == quill.Attribute.h2.value;
    final bool h3Active =
        activeAttrs[quill.Attribute.h3.key]?.value == quill.Attribute.h3.value;
    final bool todoActive =
        activeAttrs[quill.Attribute.unchecked.key]?.value ==
            quill.Attribute.unchecked.value ||
        activeAttrs[quill.Attribute.checked.key]?.value ==
            quill.Attribute.checked.value;
    final bool inlineCodeActive =
        activeAttrs[quill.Attribute.inlineCode.key]?.value ==
        quill.Attribute.inlineCode.value;

    final Widget toolbar = !widget.showToolbar
        ? const SizedBox.shrink()
        : UiEditorToolbar(
            leading: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                _HeadingToggleButton(
                  label: 'H1',
                  tooltip: 'Heading 1',
                  active: h1Active,
                  onPressed: () => _toggleAttribute(quill.Attribute.h1),
                ),
                _HeadingToggleButton(
                  label: 'H2',
                  tooltip: 'Heading 2',
                  active: h2Active,
                  onPressed: () => _toggleAttribute(quill.Attribute.h2),
                ),
                _HeadingToggleButton(
                  label: 'H3',
                  tooltip: 'Heading 3',
                  active: h3Active,
                  onPressed: () => _toggleAttribute(quill.Attribute.h3),
                ),
              ],
            ),
            actions: <UiEditorAction>[
              ..._toolbarFormats.keys,
              UiEditorAction.link,
            ],
            activeActions: activeActions,
            onAction: _handleToolbarAction,
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                UiIconButton(
                  icon: Icons.check_box_outlined,
                  tooltip: 'To-do checklist',
                  size: UiSize.sm,
                  variant: todoActive ? UiVariant.soft : UiVariant.ghost,
                  intent: todoActive ? UiIntent.primary : null,
                  onPressed: () => _toggleAttribute(quill.Attribute.unchecked),
                ),
                UiIconButton(
                  icon: Icons.data_object_rounded,
                  tooltip: 'Inline code',
                  size: UiSize.sm,
                  variant: inlineCodeActive ? UiVariant.soft : UiVariant.ghost,
                  intent: inlineCodeActive ? UiIntent.primary : null,
                  onPressed: () => _toggleAttribute(quill.Attribute.inlineCode),
                ),
                UiIconButton(
                  icon: Icons.horizontal_rule_rounded,
                  tooltip: 'Insert divider',
                  size: UiSize.sm,
                  variant: UiVariant.ghost,
                  onPressed: _insertDivider,
                ),
                const UiDivider(vertical: true, spacing: 4),
                UiIconButton(
                  icon: UiEditorAction.undo.icon,
                  tooltip: UiEditorAction.undo.label,
                  size: UiSize.sm,
                  variant: UiVariant.ghost,
                  onPressed: () => _handleToolbarAction(UiEditorAction.undo),
                ),
                UiIconButton(
                  icon: UiEditorAction.redo.icon,
                  tooltip: UiEditorAction.redo.label,
                  size: UiSize.sm,
                  variant: UiVariant.ghost,
                  onPressed: () => _handleToolbarAction(UiEditorAction.redo),
                ),
              ],
            ),
          );

    return Localizations.override(
      context: context,
      delegates: const <LocalizationsDelegate<dynamic>>[
        quill.FlutterQuillLocalizations.delegate,
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: widget.expands ? MainAxisSize.max : MainAxisSize.min,
        children: <Widget>[
          if (widget.showToolbar) ...<Widget>[
            toolbar,
            SizedBox(height: context.sp(theme.spacing.xs)),
          ],
          if (widget.expands)
            Expanded(child: editorCanvas)
          else
            ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: widget.minHeight,
                maxHeight: widget.maxHeight ?? context.sz(360),
              ),
              child: editorCanvas,
            ),
          slashPalette,
        ],
      ),
    );
  }
}

class _HeadingToggleButton extends StatelessWidget {
  const _HeadingToggleButton({
    required this.label,
    required this.tooltip,
    required this.active,
    required this.onPressed,
  });

  final String label;
  final String tooltip;
  final bool active;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = context.ui.colors;
    return UiIconButton(
      tooltip: tooltip,
      size: UiSize.sm,
      variant: active ? UiVariant.soft : UiVariant.ghost,
      intent: active ? UiIntent.primary : null,
      onPressed: onPressed,
      iconWidget: Text(
        label,
        style: context.uiText.caption.copyWith(
          color: active ? colors.primary : colors.foreground,
          fontWeight: FontWeight.w700,
          fontSize: context.fs(12),
          letterSpacing: -0.2,
          height: 1,
        ),
      ),
    );
  }
}

class _NotionEmbedBuilder extends quill.EmbedBuilder {
  const _NotionEmbedBuilder(this.key);

  @override
  final String key;

  @override
  Widget build(BuildContext context, quill.EmbedContext embedContext) {
    final String type = embedContext.node.value.type;
    final String data = embedContext.node.value.data.toString();
    if (type == 'divider') {
      return Padding(
        padding: EdgeInsets.symmetric(
          vertical: context.sp(context.ui.spacing.sm),
        ),
        child: const UiDivider(),
      );
    }
    if (type == EmbeddableTable.tableType) {
      return RichMarkdownPreview(data: data);
    }
    if (type == 'image') {
      final Uri? uri = Uri.tryParse(data);
      if (uri != null &&
          (uri.scheme == 'http' || uri.scheme == 'https') &&
          uri.host.isNotEmpty) {
        return ConstrainedBox(
          constraints: BoxConstraints(maxHeight: context.sz(280)),
          child: RichMarkdownPreview(data: '![]($data)'),
        );
      }
    }
    return const UiCallout(
      title: 'Embedded block',
      message: 'Switch to Markdown mode to edit this custom block.',
      intent: UiIntent.neutral,
    );
  }
}
