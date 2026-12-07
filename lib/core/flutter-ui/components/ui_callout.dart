import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../theme/ui_theme.dart';
import 'ui_button.dart';
import 'ui_common.dart';

/// Responsive inline alert / notice banner used across AlphaJournal (sync
/// notices, risk warnings, entitlement notices, push opt-in prompts, and
/// moderator announcements).
///
/// Layout adapts automatically to available width without relying on
/// `LayoutBuilder`, so [UiCallout] is safe inside [IntrinsicHeight] and
/// [IntrinsicWidth] containers (such as card grids and split auth panels):
/// - **Desktop & tablet (`>= 460 dp` and not mobile)**: sleek single-row layout
///   with a semantic start accent stripe, tinted squircle icon badge, title +
///   message, right-aligned vertically centered action button(s), and optional
///   dismiss button.
/// - **Mobile & compact panels (`< 460 dp` or mobile)**: clean stacked header
///   row with full-width, touch-friendly (`>= 44 dp` on phones) centered action
///   button(s) spanning the bottom of the alert card.
class UiCallout extends StatelessWidget {
  const UiCallout({
    super.key,
    this.title,
    this.message,
    this.description,
    this.content,
    this.child,
    this.intent = UiIntent.info,
    this.icon,
    this.onClose,
    this.action,
  });

  final String? title;
  final String? message;
  final String? description;
  final Widget? content;
  final Widget? child;
  final UiIntent intent;
  final IconData? icon;
  final VoidCallback? onClose;
  final Widget? action;

  IconData get _defaultIcon => intent.icon;

  Widget _buildIconBadge(BuildContext context, Color base, bool isMobile) {
    final theme = context.ui;
    final bool isDark = theme.brightness == Brightness.dark;
    final double boxSize = context.sz(isMobile ? 32 : 34);
    final double iconSize = context.sz(isMobile ? 16 : 18);
    return Container(
      width: boxSize,
      height: boxSize,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: base.withValues(alpha: isDark ? 0.16 : 0.12),
        borderRadius: context.radius(theme.radii.md),
        border: Border.all(
          color: base.withValues(alpha: isDark ? 0.28 : 0.22),
          width: theme.borders.hairline,
        ),
      ),
      child: Icon(icon ?? _defaultIcon, color: base, size: iconSize),
    );
  }

  Widget _buildCloseButton(BuildContext context, Color base, bool isMobile) {
    final theme = context.ui;
    final double visualDim = context.sz(30);
    final double tapDim = isMobile ? theme.sizes.minTapTarget : visualDim;
    return UiInteractive(
      onTap: onClose,
      semanticLabel: 'Dismiss notice',
      builder: (BuildContext ctx, UiInteractiveState s) => SizedBox(
        width: tapDim,
        height: tapDim,
        child: Center(
          child: Container(
            width: visualDim,
            height: visualDim,
            decoration: BoxDecoration(
              color: s.hovered
                  ? base.withValues(alpha: 0.14)
                  : Colors.transparent,
              borderRadius: ctx.radius(theme.radii.pill),
            ),
            alignment: Alignment.center,
            child: Icon(
              Icons.close_rounded,
              size: ctx.sz(theme.sizes.iconSm),
              color: s.hovered ? base : theme.colors.foregroundSubtle,
            ),
          ),
        ),
      ),
    );
  }

  UiButton _normalizeButton(
    BuildContext context,
    UiButton raw, {
    required bool isMobile,
  }) {
    final theme = context.ui;
    if (raw.iconOnly) return raw;
    if (isMobile) {
      return UiButton(
        key: raw.key,
        label: raw.label,
        onPressed: raw.onPressed,
        onLongPress: raw.onLongPress,
        variant: raw.variant,
        size: UiSize.md,
        intent: raw.intent,
        density: UiDensity.comfortable,
        leadingIcon: raw.leadingIcon,
        trailingIcon: raw.trailingIcon,
        leading: raw.leading,
        trailing: raw.trailing,
        loading: raw.loading,
        loadingLabel: raw.loadingLabel,
        expand: true,
        expandOnMobile: true,
        tooltip: raw.tooltip,
        badgeCount: raw.badgeCount,
        selected: raw.selected,
        rounded: true,
        elevate: raw.elevate,
        style:
            raw.style ??
            UiButtonStyle(height: theme.sizes.minTapTarget),
        semanticLabel: raw.semanticLabel,
        autofocus: raw.autofocus,
        focusNode: raw.focusNode,
        splitAction: raw.splitAction,
        splitIcon: raw.splitIcon,
        hideLabelOnMobile: false,
        disabled: raw.disabled,
        enabled: raw.enabled,
        alignment: Alignment.center,
      );
    }

    // Desktop / tablet: leave `alignment` null (unless explicitly provided) so
    // UiButton's Center(widthFactor: 1.0) shrinks cleanly to a tight pill in
    // wide loose layout AND stretches full-width centered inside narrow (<460)
    // stacked panels such as the Notification Center overlay drawer.
    return UiButton(
      key: raw.key,
      label: raw.label,
      onPressed: raw.onPressed,
      onLongPress: raw.onLongPress,
      variant: raw.variant,
      size: raw.size == UiSize.xs ? UiSize.sm : raw.size,
      intent: raw.intent,
      density: raw.density,
      leadingIcon: raw.leadingIcon,
      trailingIcon: raw.trailingIcon,
      leading: raw.leading,
      trailing: raw.trailing,
      loading: raw.loading,
      loadingLabel: raw.loadingLabel,
      expand: false,
      expandOnMobile: false,
      tooltip: raw.tooltip,
      badgeCount: raw.badgeCount,
      selected: raw.selected,
      rounded: true,
      elevate: raw.elevate,
      style: raw.style,
      semanticLabel: raw.semanticLabel,
      autofocus: raw.autofocus,
      focusNode: raw.focusNode,
      splitAction: raw.splitAction,
      splitIcon: raw.splitIcon,
      hideLabelOnMobile: false,
      disabled: raw.disabled,
      enabled: raw.enabled,
      alignment: raw.alignment,
    );
  }

  Widget _buildAction(BuildContext context, Widget raw, bool isMobile) {
    final theme = context.ui;
    if (raw is UiButton) {
      return _normalizeButton(context, raw, isMobile: isMobile);
    }
    if (raw is Wrap && isMobile) {
      final List<Widget> normalized = <Widget>[
        for (int i = 0; i < raw.children.length; i++) ...<Widget>[
          if (i > 0) SizedBox(height: context.sp(theme.spacing.xs)),
          if (raw.children[i] is UiButton)
            _normalizeButton(
              context,
              raw.children[i] as UiButton,
              isMobile: true,
            )
          else
            SizedBox(width: double.infinity, child: raw.children[i]),
        ],
      ];
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: normalized,
      );
    }
    if (isMobile) {
      return SizedBox(width: double.infinity, child: raw);
    }
    return raw;
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.ui;
    final colors = theme.colors;
    final bool isMobile = context.uiRes.isMobile;
    final bool isDark = theme.brightness == Brightness.dark;
    final Color base = intent.color(context);
    final String? bodyText = message ?? description;
    final Widget? bodyContent = content ?? child;
    final BorderRadius radius = context.radius(theme.radii.lg);

    final Widget textColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        if (title != null && title!.isNotEmpty)
          Text(
            title!,
            style: context.uiText.bodyStrong.copyWith(
              color: colors.foreground,
              fontSize: context.fs(14.0),
              fontWeight: FontWeight.w700,
              height: 1.3,
            ),
          ),
        if (bodyText != null && bodyText.isNotEmpty) ...<Widget>[
          if (title != null && title!.isNotEmpty)
            SizedBox(height: context.sp(theme.spacing.xxs) + 1),
          Text(
            bodyText,
            style: context.uiText.body.copyWith(
              color: colors.foregroundMuted,
              fontSize: context.fs(13.0),
              height: 1.42,
            ),
          ),
        ],
        if (bodyContent != null) ...<Widget>[
          if (title != null || bodyText != null)
            SizedBox(height: context.sp(theme.spacing.xs)),
          bodyContent,
        ],
      ],
    );

    final Widget header = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        _buildIconBadge(context, base, isMobile),
        SizedBox(width: context.sp(theme.spacing.sm) + (isMobile ? 0 : 2)),
        Expanded(child: textColumn),
      ],
    );

    final double verticalPadding = isMobile
        ? context.sp(theme.spacing.md)
        : context.sp(theme.spacing.sm) + 4;

    return Semantics(
      container: true,
      liveRegion:
          intent == UiIntent.danger ||
          intent == UiIntent.bearish ||
          intent == UiIntent.warning,
      child: ClipRRect(
        borderRadius: radius,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: base.withValues(alpha: isDark ? 0.09 : 0.06),
            borderRadius: radius,
            border: Border.all(
              color: base.withValues(alpha: isDark ? 0.28 : 0.24),
              width: theme.borders.hairline,
            ),
          ),
          child: Stack(
            children: <Widget>[
              Positioned.directional(
                textDirection: Directionality.of(context),
                start: 0,
                top: 0,
                bottom: 0,
                width: 3.5,
                child: ColoredBox(color: base),
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(
                  context.sp(theme.spacing.md) + 4,
                  verticalPadding,
                  context.sp(theme.spacing.md),
                  verticalPadding,
                ),
                child: _CalloutResponsiveBody(
                  forceStack: isMobile,
                  stackBreakpoint: 460.0,
                  horizontalGap: context.sp(theme.spacing.md),
                  closeGap: context.sp(theme.spacing.xs),
                  verticalGap: context.sp(theme.spacing.sm) + 2,
                  alignActionToTop: bodyContent != null,
                  textDirection: Directionality.of(context),
                  header: header,
                  action: action == null
                      ? null
                      : _buildAction(context, action!, isMobile),
                  close: onClose == null
                      ? null
                      : _buildCloseButton(context, base, isMobile),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

enum _CalloutSlot { header, action, close }

class _CalloutResponsiveBody
    extends SlottedMultiChildRenderObjectWidget<_CalloutSlot, RenderBox> {
  const _CalloutResponsiveBody({
    required this.forceStack,
    required this.stackBreakpoint,
    required this.horizontalGap,
    required this.closeGap,
    required this.verticalGap,
    required this.alignActionToTop,
    required this.textDirection,
    required this.header,
    this.action,
    this.close,
  });

  final bool forceStack;
  final double stackBreakpoint;
  final double horizontalGap;
  final double closeGap;
  final double verticalGap;
  final bool alignActionToTop;
  final TextDirection textDirection;
  final Widget header;
  final Widget? action;
  final Widget? close;

  @override
  Iterable<_CalloutSlot> get slots => _CalloutSlot.values;

  @override
  Widget? childForSlot(_CalloutSlot slot) {
    switch (slot) {
      case _CalloutSlot.header:
        return header;
      case _CalloutSlot.action:
        return action;
      case _CalloutSlot.close:
        return close;
    }
  }

  @override
  _RenderCalloutResponsiveBody createRenderObject(BuildContext context) {
    return _RenderCalloutResponsiveBody(
      forceStack,
      stackBreakpoint,
      horizontalGap,
      closeGap,
      verticalGap,
      alignActionToTop,
      textDirection,
    );
  }

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderCalloutResponsiveBody renderObject,
  ) {
    renderObject
      ..forceStack = forceStack
      ..stackBreakpoint = stackBreakpoint
      ..horizontalGap = horizontalGap
      ..closeGap = closeGap
      ..verticalGap = verticalGap
      ..alignActionToTop = alignActionToTop
      ..textDirection = textDirection;
  }
}

class _RenderCalloutResponsiveBody extends RenderBox
    with SlottedContainerRenderObjectMixin<_CalloutSlot, RenderBox> {
  _RenderCalloutResponsiveBody(
    this._forceStack,
    this._stackBreakpoint,
    this._horizontalGap,
    this._closeGap,
    this._verticalGap,
    this._alignActionToTop,
    this._textDirection,
  );

  bool _forceStack;
  set forceStack(bool value) {
    if (_forceStack == value) return;
    _forceStack = value;
    markNeedsLayout();
  }

  double _stackBreakpoint;
  set stackBreakpoint(double value) {
    if (_stackBreakpoint == value) return;
    _stackBreakpoint = value;
    markNeedsLayout();
  }

  double _horizontalGap;
  set horizontalGap(double value) {
    if (_horizontalGap == value) return;
    _horizontalGap = value;
    markNeedsLayout();
  }

  double _closeGap;
  set closeGap(double value) {
    if (_closeGap == value) return;
    _closeGap = value;
    markNeedsLayout();
  }

  double _verticalGap;
  set verticalGap(double value) {
    if (_verticalGap == value) return;
    _verticalGap = value;
    markNeedsLayout();
  }

  bool _alignActionToTop;
  set alignActionToTop(bool value) {
    if (_alignActionToTop == value) return;
    _alignActionToTop = value;
    markNeedsLayout();
  }

  TextDirection _textDirection;
  set textDirection(TextDirection value) {
    if (_textDirection == value) return;
    _textDirection = value;
    markNeedsLayout();
  }

  RenderBox? get _header => childForSlot(_CalloutSlot.header);
  RenderBox? get _action => childForSlot(_CalloutSlot.action);
  RenderBox? get _close => childForSlot(_CalloutSlot.close);

  @override
  Iterable<RenderBox> get children => <RenderBox>[
    ?_header,
    ?_action,
    ?_close,
  ];

  void _setOffset(RenderBox child, Offset offset) {
    (child.parentData! as BoxParentData).offset = offset;
  }

  double _intrinsicWidth(double height, {required bool max}) {
    double wOf(RenderBox box) =>
        max ? box.getMaxIntrinsicWidth(height) : box.getMinIntrinsicWidth(height);
    double w = _header == null ? 0.0 : wOf(_header!);
    if (_close != null) {
      w += _closeGap + wOf(_close!);
    }
    if (_action != null && !_forceStack) {
      w += _horizontalGap + wOf(_action!);
    } else if (_action != null) {
      w = math.max(w, wOf(_action!));
    }
    return w;
  }

  double _intrinsicHeight(double width, {required bool max}) {
    double hOf(RenderBox box, double w) =>
        max ? box.getMaxIntrinsicHeight(w) : box.getMinIntrinsicHeight(w);
    double maxWOf(RenderBox box) => box.getMaxIntrinsicWidth(double.infinity);

    final double safeW = width.isFinite ? width : 520.0;
    final double closeW = _close == null ? 0.0 : maxWOf(_close!);
    final double closeReserve = _close == null ? 0.0 : closeW + _closeGap;
    final double closeH = _close == null ? 0.0 : hOf(_close!, closeW);

    if (_action == null) {
      final double headerW = math.max(0.0, safeW - closeReserve);
      final double headerH = _header == null ? 0.0 : hOf(_header!, headerW);
      return math.max(headerH, closeH);
    }

    final bool stacked = _forceStack || safeW < _stackBreakpoint;
    if (stacked) {
      final double headerW = math.max(0.0, safeW - closeReserve);
      final double headerH = _header == null ? 0.0 : hOf(_header!, headerW);
      final double actionH = hOf(_action!, safeW);
      return math.max(headerH, closeH) + _verticalGap + actionH;
    }

    final double actionMaxW = math.max(120.0, (safeW - closeReserve) * 0.44);
    final double actionW = math.min(maxWOf(_action!), actionMaxW);
    final double headerW = math.max(
      0.0,
      safeW - closeReserve - actionW - _horizontalGap,
    );
    final double headerH = _header == null ? 0.0 : hOf(_header!, headerW);
    final double actionH = hOf(_action!, actionW);
    return math.max(headerH, math.max(actionH, closeH));
  }

  @override
  double computeMinIntrinsicWidth(double height) =>
      _intrinsicWidth(height, max: false);

  @override
  double computeMaxIntrinsicWidth(double height) =>
      _intrinsicWidth(height, max: true);

  @override
  double computeMinIntrinsicHeight(double width) =>
      _intrinsicHeight(width, max: false);

  @override
  double computeMaxIntrinsicHeight(double width) =>
      _intrinsicHeight(width, max: true);

  @override
  void performLayout() {
    final RenderBox? header = _header;
    final RenderBox? action = _action;
    final RenderBox? close = _close;

    final double totalWidth = constraints.hasBoundedWidth
        ? constraints.maxWidth
        : 520.0;
    final bool isRtl = _textDirection == TextDirection.rtl;

    Size closeSize = Size.zero;
    if (close != null) {
      close.layout(
        BoxConstraints(maxWidth: totalWidth),
        parentUsesSize: true,
      );
      closeSize = close.size;
    }
    final double closeReserve = close == null ? 0.0 : closeSize.width + _closeGap;

    if (action == null) {
      final double headerWidth = math.max(0.0, totalWidth - closeReserve);
      Size headerSize = Size.zero;
      if (header != null) {
        header.layout(
          BoxConstraints(minWidth: headerWidth, maxWidth: headerWidth),
          parentUsesSize: true,
        );
        headerSize = header.size;
      }
      final double height = math.max(headerSize.height, closeSize.height);
      if (header != null) {
        final double dx = isRtl ? closeReserve : 0.0;
        _setOffset(header, Offset(dx, 0.0));
      }
      if (close != null) {
        final double dx = isRtl ? 0.0 : totalWidth - closeSize.width;
        _setOffset(close, Offset(dx, 0.0));
      }
      size = constraints.constrain(Size(totalWidth, height));
      return;
    }

    final bool stacked = _forceStack || totalWidth < _stackBreakpoint;

    if (stacked) {
      final double headerWidth = math.max(0.0, totalWidth - closeReserve);
      Size headerSize = Size.zero;
      if (header != null) {
        header.layout(
          BoxConstraints(minWidth: headerWidth, maxWidth: headerWidth),
          parentUsesSize: true,
        );
        headerSize = header.size;
      }
      final double headerRowHeight = math.max(
        headerSize.height,
        closeSize.height,
      );

      action.layout(
        BoxConstraints(minWidth: totalWidth, maxWidth: totalWidth),
        parentUsesSize: true,
      );
      final Size actionSize = action.size;

      if (header != null) {
        final double dx = isRtl ? closeReserve : 0.0;
        _setOffset(header, Offset(dx, 0.0));
      }
      if (close != null) {
        final double dx = isRtl ? 0.0 : totalWidth - closeSize.width;
        _setOffset(close, Offset(dx, 0.0));
      }
      _setOffset(action, Offset(0.0, headerRowHeight + _verticalGap));

      size = constraints.constrain(
        Size(totalWidth, headerRowHeight + _verticalGap + actionSize.height),
      );
      return;
    }

    // Wide desktop / tablet single-row layout: action anchored cleanly on end.
    final double actionMaxWidth = math.max(
      120.0,
      (totalWidth - closeReserve) * 0.44,
    );
    action.layout(
      BoxConstraints(maxWidth: actionMaxWidth),
      parentUsesSize: true,
    );
    final Size actionSize = action.size;
    final double actionReserve = actionSize.width + _horizontalGap;

    final double headerWidth = math.max(
      0.0,
      totalWidth - closeReserve - actionReserve,
    );
    Size headerSize = Size.zero;
    if (header != null) {
      header.layout(
        BoxConstraints(minWidth: headerWidth, maxWidth: headerWidth),
        parentUsesSize: true,
      );
      headerSize = header.size;
    }

    final double rowHeight = math.max(
      headerSize.height,
      math.max(actionSize.height, closeSize.height),
    );
    double dyFor(double h) => _alignActionToTop ? 0.0 : (rowHeight - h) / 2.0;

    if (header != null) {
      final double dx = isRtl ? closeReserve + actionReserve : 0.0;
      _setOffset(header, Offset(dx, dyFor(headerSize.height)));
    }
    final double actionDx = isRtl
        ? closeReserve
        : totalWidth - closeReserve - actionSize.width;
    _setOffset(action, Offset(actionDx, dyFor(actionSize.height)));
    if (close != null) {
      final double closeDx = isRtl ? 0.0 : totalWidth - closeSize.width;
      _setOffset(close, Offset(closeDx, dyFor(closeSize.height)));
    }

    size = constraints.constrain(Size(totalWidth, rowHeight));
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    for (final RenderBox child in children) {
      final BoxParentData pd = child.parentData! as BoxParentData;
      context.paintChild(child, offset + pd.offset);
    }
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    for (final RenderBox child in children.toList().reversed) {
      final BoxParentData pd = child.parentData! as BoxParentData;
      final bool isHit = result.addWithPaintOffset(
        offset: pd.offset,
        position: position,
        hitTest: (BoxHitTestResult res, Offset transformed) {
          return child.hitTest(res, position: transformed);
        },
      );
      if (isHit) return true;
    }
    return false;
  }
}
