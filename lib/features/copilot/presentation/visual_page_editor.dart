import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart' as quill;
import 'package:markdown/markdown.dart' as md;
import 'package:markdown_quill/markdown_quill.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart';
// ignore: unnecessary_import
import 'package:alphajournal/core/flutter-ui/flutter_ui.dart';
import 'package:alphajournal/core/markdown_kit/markdown_preview.dart';

class CopilotVisualPageEditor extends StatefulWidget {
  const CopilotVisualPageEditor({
    super.key,
    required this.source,
    required this.onChanged,
  });
  final TextEditingController source;
  final VoidCallback onChanged;

  @override
  State<CopilotVisualPageEditor> createState() =>
      _CopilotVisualPageEditorState();
}

class _CopilotVisualPageEditorState extends State<CopilotVisualPageEditor> {
  final _fromMarkdown = MarkdownToDelta(
    markdownDocument: md.Document(
      encodeHtml: false,
      extensionSet: md.ExtensionSet.gitHubFlavored,
      blockSyntaxes: const [EmbeddableTableSyntax()],
    ),
    customElementToEmbeddable: {
      EmbeddableTable.tableType: EmbeddableTable.fromMdSyntax,
      'hr': (Map<String, String> _) => quill.BlockEmbed('divider', '---'),
    },
  );
  final _toMarkdown = DeltaToMarkdown(
    customEmbedHandlers: {
      EmbeddableTable.tableType: EmbeddableTable.toMdSyntax,
      'divider': (embed, out) {
        out.write('\n---\n');
      },
    },
  );
  late final _controller = quill.QuillController(
    document: _safeDocument(widget.source.text),
    selection: const TextSelection.collapsed(offset: 0),
  );
  final _focus = FocusNode();
  final _scroll = ScrollController();
  late String _lastDelta;
  bool _syncing = false;
  String? _slash;

  static final _formats = <UiEditorAction, quill.Attribute>{
    UiEditorAction.bold: quill.Attribute.bold,
    UiEditorAction.italic: quill.Attribute.italic,
    UiEditorAction.strikethrough: quill.Attribute.strikeThrough,
    UiEditorAction.quote: quill.Attribute.blockQuote,
    UiEditorAction.bulletList: quill.Attribute.ul,
    UiEditorAction.numberedList: quill.Attribute.ol,
    UiEditorAction.codeBlock: quill.Attribute.codeBlock,
  };

  quill.Document _safeDocument(String raw) {
    final String normalized = raw.replaceAll('\r\n', '\n');
    if (normalized.isEmpty) return quill.Document();
    try {
      final delta = _fromMarkdown.convert(normalized);
      if (delta.isEmpty) return quill.Document();
      return quill.Document.fromDelta(delta);
    } catch (_) {
      return quill.Document()..insert(0, normalized);
    }
  }

  @override
  void initState() {
    super.initState();
    _lastDelta = jsonEncode(_controller.document.toDelta().toJson());
    _controller.addListener(_changed);
    widget.source.addListener(_sourceChanged);
  }

  void _sourceChanged() {
    if (_syncing) return;
    _syncing = true;
    _controller.document = _safeDocument(widget.source.text);
    _lastDelta = jsonEncode(_controller.document.toDelta().toJson());
    _syncing = false;
    if (mounted) setState(() {});
  }

  void _changed() {
    if (_syncing) return;
    final delta = _controller.document.toDelta();
    final serialized = jsonEncode(delta.toJson());
    if (serialized != _lastDelta) {
      _lastDelta = serialized;
      _syncing = true;
      widget.source.text = _toMarkdown.convert(delta).trimRight();
      _syncing = false;
      widget.onChanged();
    }
    final text = _controller.document.toPlainText();
    final offset = _controller.selection.baseOffset.clamp(0, text.length);
    final prefix = text.substring(0, offset).split('\n').last;
    final match = RegExp(r'^/([a-z ]*)$').firstMatch(prefix);
    if (mounted) setState(() => _slash = match?[1]);
  }

  void _toggleAttribute(quill.Attribute attribute) {
    final active =
        _controller.getSelectionStyle().attributes[attribute.key]?.value ==
        attribute.value;
    _controller.formatSelection(
      active ? quill.Attribute.clone(attribute, null) : attribute,
    );
    _focus.requestFocus();
    if (mounted) setState(() {});
  }

  void _insertDivider() {
    final int maxOffset = _controller.document.length > 0
        ? _controller.document.length - 1
        : 0;
    final int pos = _controller.selection.baseOffset.clamp(0, maxOffset);
    _controller.replaceText(
      pos,
      0,
      quill.BlockEmbed('divider', '---'),
      TextSelection.collapsed(offset: pos + 1),
    );
    _controller.replaceText(
      pos + 1,
      0,
      '\n',
      TextSelection.collapsed(offset: pos + 2),
    );
    _focus.requestFocus();
  }

  void _format(UiEditorAction action) {
    if (action == UiEditorAction.undo) {
      _controller.undo();
    } else if (action == UiEditorAction.redo) {
      _controller.redo();
    } else if (action == UiEditorAction.link) {
      _link();
    } else if (action == UiEditorAction.heading) {
      _toggleAttribute(quill.Attribute.h2);
      return;
    } else {
      final attribute = _formats[action];
      if (attribute == null) return;
      _toggleAttribute(attribute);
      return;
    }
    _focus.requestFocus();
    if (mounted) setState(() {});
  }

  Future<void> _link() async {
    var url = '';
    final selection = _controller.selection;
    final result = await UiDialog.show<bool>(
      context,
      child: UiDialog(
        title: 'Insert link',
        content: UiInput(
          label: 'Web address',
          onChanged: (value) => url = value,
        ),
        actions: [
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
    if (result != true || !mounted) return;
    final uri = Uri.tryParse(url);
    if (uri == null ||
        !['http', 'https'].contains(uri.scheme) ||
        uri.host.isEmpty) {
      UiToast.error(context, title: 'Enter an HTTP or HTTPS link');
      return;
    }
    if (selection.isCollapsed) {
      _controller.replaceText(
        selection.baseOffset,
        0,
        url,
        TextSelection(
          baseOffset: selection.baseOffset,
          extentOffset: selection.baseOffset + url.length,
        ),
      );
    } else {
      _controller.updateSelection(selection, quill.ChangeSource.local);
    }
    _controller.formatSelection(quill.LinkAttribute(url));
    _focus.requestFocus();
  }

  @override
  void dispose() {
    widget.source.removeListener(_sourceChanged);
    _controller.removeListener(_changed);
    _controller.dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.ui;
    final colors = theme.colors;
    final TextStyle bodyStyle = context.uiText.body.copyWith(
      color: colors.foreground,
      height: 1.6,
    );

    quill.DefaultTextBlockStyle block(TextStyle style, {double? gap}) =>
        quill.DefaultTextBlockStyle(
          style,
          const quill.HorizontalSpacing(0, 0),
          quill.VerticalSpacing(0, context.sp(gap ?? theme.spacing.sm)),
          const quill.VerticalSpacing(0, 0),
          null,
        );

    final active = _controller.getSelectionStyle().attributes;
    final bool h1Active =
        active[quill.Attribute.h1.key]?.value == quill.Attribute.h1.value;
    final bool h2Active =
        active[quill.Attribute.h2.key]?.value == quill.Attribute.h2.value;
    final bool h3Active =
        active[quill.Attribute.h3.key]?.value == quill.Attribute.h3.value;
    final bool todoActive =
        active[quill.Attribute.unchecked.key]?.value ==
            quill.Attribute.unchecked.value ||
        active[quill.Attribute.checked.key]?.value ==
            quill.Attribute.checked.value;
    final bool inlineCodeActive =
        active[quill.Attribute.inlineCode.key]?.value ==
        quill.Attribute.inlineCode.value;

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

    Widget headingButton(String label, String tooltip, bool isOn, quill.Attribute attr) =>
        UiIconButton(
          tooltip: tooltip,
          size: UiSize.sm,
          variant: isOn ? UiVariant.soft : UiVariant.ghost,
          intent: isOn ? UiIntent.primary : null,
          onPressed: () => _toggleAttribute(attr),
          iconWidget: Text(
            label,
            style: context.uiText.caption.copyWith(
              color: isOn ? colors.primary : colors.foreground,
              fontWeight: FontWeight.w700,
              fontSize: context.fs(12),
              letterSpacing: -0.2,
              height: 1,
            ),
          ),
        );

    return Localizations.override(
      context: context,
      delegates: const [quill.FlutterQuillLocalizations.delegate],
      child: Column(
        children: [
          Expanded(
            child: Theme(
              data: editorTheme,
              child: DefaultTextStyle(
                style: bodyStyle,
                child: quill.QuillEditor(
                  controller: _controller,
                  focusNode: _focus,
                  scrollController: _scroll,
                  config: quill.QuillEditorConfig(
                    expands: true,
                    embedBuilders: const [
                      _PageEmbed('image'),
                      _PageEmbed(EmbeddableTable.tableType),
                      _PageEmbed('divider'),
                    ],
                    unknownEmbedBuilder: const _PageEmbed('unknown'),
                    placeholder:
                        'Make room for an idea. Type / to insert a block.',
                    customStyles: quill.DefaultStyles(
                      paragraph: block(bodyStyle),
                      h1: block(
                        context.uiText.display.copyWith(
                          color: colors.foreground,
                          fontSize: context.fs(26),
                          fontWeight: FontWeight.w700,
                          height: 1.25,
                        ),
                      ),
                      h2: block(
                        context.uiText.heading.copyWith(
                          color: colors.foreground,
                          fontSize: context.fs(21),
                          fontWeight: FontWeight.w700,
                          height: 1.3,
                        ),
                      ),
                      h3: block(
                        context.uiText.title.copyWith(
                          color: colors.foreground,
                          fontSize: context.fs(17),
                          fontWeight: FontWeight.w600,
                          height: 1.35,
                        ),
                      ),
                      h4: block(
                        context.uiText.subheading.copyWith(
                          color: colors.foreground,
                          fontSize: context.fs(15.5),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      h5: block(
                        context.uiText.bodyStrong.copyWith(
                          color: colors.foreground,
                          fontSize: context.fs(14),
                        ),
                      ),
                      h6: block(
                        context.uiText.bodyStrong.copyWith(
                          color: colors.foregroundMuted,
                          fontSize: context.fs(13),
                        ),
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
                      leading: block(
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
                      placeHolder: block(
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
            ),
          ),
          if (_slash != null &&
              const [
                UiEditorAction.heading,
                UiEditorAction.quote,
                UiEditorAction.bulletList,
                UiEditorAction.numberedList,
                UiEditorAction.codeBlock,
              ].any((a) => a.label.toLowerCase().contains(_slash!)))
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: context.sz(200)),
              child: UiCard(
                variant: UiCardVariant.outlined,
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final action in [
                      UiEditorAction.heading,
                      UiEditorAction.quote,
                      UiEditorAction.bulletList,
                      UiEditorAction.numberedList,
                      UiEditorAction.codeBlock,
                    ])
                      if (action.label.toLowerCase().contains(_slash!))
                        UiButton(
                          label: action.label,
                          icon: action.icon,
                          variant: UiVariant.ghost,
                          onPressed: () {
                            final length = _slash!.length + 1;
                            final start =
                                _controller.selection.baseOffset - length;
                            _controller.replaceText(
                              start,
                              length,
                              '',
                              TextSelection.collapsed(offset: start),
                            );
                            _format(action);
                            setState(() => _slash = null);
                          },
                        ),
                  ],
                ),
              ),
            ),
          UiEditorToolbar(
            leading: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                headingButton('H1', 'Heading 1', h1Active, quill.Attribute.h1),
                headingButton('H2', 'Heading 2', h2Active, quill.Attribute.h2),
                headingButton('H3', 'Heading 3', h3Active, quill.Attribute.h3),
              ],
            ),
            actions: [..._formats.keys, UiEditorAction.link],
            activeActions: {
              for (final entry in _formats.entries)
                if (active[entry.value.key]?.value == entry.value.value)
                  entry.key,
            },
            onAction: _format,
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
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
                  onPressed: () => _format(UiEditorAction.undo),
                ),
                UiIconButton(
                  icon: UiEditorAction.redo.icon,
                  tooltip: UiEditorAction.redo.label,
                  size: UiSize.sm,
                  variant: UiVariant.ghost,
                  onPressed: () => _format(UiEditorAction.redo),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PageEmbed extends quill.EmbedBuilder {
  const _PageEmbed(this.key);
  @override
  final String key;

  @override
  Widget build(BuildContext context, quill.EmbedContext embedContext) {
    final type = embedContext.node.value.type;
    final data = embedContext.node.value.data.toString();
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
      final uri = Uri.tryParse(data);
      if (uri != null && ['http', 'https'].contains(uri.scheme)) {
        return ConstrainedBox(
          constraints: BoxConstraints(maxHeight: context.sz(280)),
          child: RichMarkdownPreview(data: '![]($data)'),
        );
      }
    }
    return const UiCallout(
      title: 'Embedded content',
      message: 'Open Markdown mode to edit this block.',
      intent: UiIntent.neutral,
    );
  }
}
