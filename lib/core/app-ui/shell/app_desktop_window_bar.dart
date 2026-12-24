import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/gestures.dart' show kPrimaryButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../flutter-ui/flutter_ui.dart';
import '../brand/app_logo.dart';

/// Live desktop window chrome state reported by the native macOS / Linux host.
@immutable
class AppDesktopWindowState {
  const AppDesktopWindowState({
    this.isMaximized = false,
    this.isFullScreen = false,
    this.isFocused = true,
  });

  final bool isMaximized;
  final bool isFullScreen;
  final bool isFocused;

  factory AppDesktopWindowState.fromMap(Map<Object?, Object?>? raw) {
    if (raw == null) return const AppDesktopWindowState();
    return AppDesktopWindowState(
      isMaximized: raw['isMaximized'] == true,
      isFullScreen: raw['isFullScreen'] == true,
      isFocused: raw['isFocused'] != false,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is AppDesktopWindowState &&
      other.isMaximized == isMaximized &&
      other.isFullScreen == isFullScreen &&
      other.isFocused == isFocused;

  @override
  int get hashCode => Object.hash(isMaximized, isFullScreen, isFocused);
}

/// Resize edges supported for frameless Linux GTK3 windows.
enum AppWindowResizeEdge {
  north('north', SystemMouseCursors.resizeUpDown),
  south('south', SystemMouseCursors.resizeUpDown),
  east('east', SystemMouseCursors.resizeLeftRight),
  west('west', SystemMouseCursors.resizeLeftRight),
  northWest('northWest', SystemMouseCursors.resizeUpLeftDownRight),
  northEast('northEast', SystemMouseCursors.resizeUpRightDownLeft),
  southWest('southWest', SystemMouseCursors.resizeUpRightDownLeft),
  southEast('southEast', SystemMouseCursors.resizeUpLeftDownRight);

  const AppWindowResizeEdge(this.wireName, this.cursor);
  final String wireName;
  final MouseCursor cursor;
}

/// Lightweight zero-dependency bridge to the native desktop window chrome on
/// macOS (`MainFlutterWindow.swift`) and Linux (`my_application.cc`).
///
/// Every invocation catches [MissingPluginException] / [PlatformException] so
/// widget tests and unsupported platforms degrade cleanly without throwing.
class AppDesktopWindowChrome {
  AppDesktopWindowChrome._();

  static const String channelName = 'com.nk2552003.alphajournal/window_chrome';

  static const MethodChannel _channel = MethodChannel(channelName);

  static final ValueNotifier<AppDesktopWindowState> state =
      ValueNotifier<AppDesktopWindowState>(const AppDesktopWindowState());

  static bool _handlerRegistered = false;

  /// Returns true when the current runtime uses the custom Flutter window bar.
  static bool isSupportedPlatform({TargetPlatform? platformOverride}) {
    if (kIsWeb) return false;
    final TargetPlatform platform = platformOverride ?? defaultTargetPlatform;
    return platform == TargetPlatform.macOS || platform == TargetPlatform.linux;
  }

  static void ensureListening() {
    if (_handlerRegistered) return;
    _handlerRegistered = true;
    _channel.setMethodCallHandler((MethodCall call) async {
      if (call.method == 'stateChanged' && call.arguments is Map) {
        state.value = AppDesktopWindowState.fromMap(
          call.arguments as Map<Object?, Object?>,
        );
      }
    });
  }

  static Future<void> _invoke(String method, [Object? arguments]) async {
    try {
      await _channel.invokeMethod<void>(method, arguments);
    } on MissingPluginException {
      // Safe no-op in widget tests or platforms without custom window chrome.
    } on PlatformException {
      // Ignore transient window manager rejection.
    }
  }

  static Future<void> refreshState() async {
    ensureListening();
    try {
      final Map<Object?, Object?>? raw = await _channel
          .invokeMapMethod<Object?, Object?>('getState');
      if (raw != null) {
        state.value = AppDesktopWindowState.fromMap(raw);
      }
    } on MissingPluginException {
      // Safe no-op in widget tests.
    } on PlatformException {
      // Safe no-op.
    }
  }

  static Future<void> close() => _invoke('close');
  static Future<void> minimize() => _invoke('minimize');
  static Future<void> toggleMaximize() => _invoke('toggleMaximize');
  static Future<void> toggleFullScreen() => _invoke('toggleFullScreen');
  static Future<void> startDrag() => _invoke('startDrag');
  static Future<void> startResize(AppWindowResizeEdge edge) =>
      _invoke('startResize', <String, Object>{'edge': edge.wireName});

  static Future<void> syncTheme({
    required bool isDark,
    required Color backgroundColor,
  }) => _invoke('syncTheme', <String, Object>{
    'isDark': isDark,
    'argb': backgroundColor.toARGB32(),
  });
}

/// Wraps the root application with a seamless, theme-matched custom window
/// titlebar on native macOS and Linux (replacing the default OS header and
/// window control buttons).
///
/// On Web, iOS, Android, and Windows this renders [child] directly with zero
/// overhead. On Linux, it also overlays slim invisible edge/corner handles so
/// the frameless GTK3 window remains smoothly resizable from every border.
class AppDesktopWindowFrame extends StatefulWidget {
  const AppDesktopWindowFrame({
    super.key,
    required this.child,
    this.title = 'AlphaJournal',
    this.enabledOverride,
    this.platformOverride,
  });

  final Widget child;
  final String title;

  /// Optional test override forcing the custom window bar on or off.
  final bool? enabledOverride;

  /// Optional test override selecting `macOS` or `linux` button layout.
  final TargetPlatform? platformOverride;

  @override
  State<AppDesktopWindowFrame> createState() => _AppDesktopWindowFrameState();
}

class _AppDesktopWindowFrameState extends State<AppDesktopWindowFrame> {
  bool? _lastSyncedDark;
  int? _lastSyncedArgb;

  TargetPlatform get _platform =>
      widget.platformOverride ?? defaultTargetPlatform;

  bool get _enabled =>
      widget.enabledOverride ??
      AppDesktopWindowChrome.isSupportedPlatform(platformOverride: _platform);

  @override
  void initState() {
    super.initState();
    if (_enabled) {
      unawaited(AppDesktopWindowChrome.refreshState());
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_enabled) {
      _syncNativeTheme();
    }
  }

  void _syncNativeTheme() {
    final UiTheme ui = context.ui;
    final bool isDark = ui.brightness == Brightness.dark;
    final Color bg = ui.colors.background;
    final int argb = bg.toARGB32();
    if (_lastSyncedDark == isDark && _lastSyncedArgb == argb) return;
    _lastSyncedDark = isDark;
    _lastSyncedArgb = argb;
    unawaited(
      AppDesktopWindowChrome.syncTheme(isDark: isDark, backgroundColor: bg),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_enabled) return widget.child;

    final bool isLinux = _platform == TargetPlatform.linux;
    return ValueListenableBuilder<AppDesktopWindowState>(
      valueListenable: AppDesktopWindowChrome.state,
      builder: (BuildContext ctx, AppDesktopWindowState winState, Widget? _) {
        final bool isDark = ctx.ui.brightness == Brightness.dark;
        final Color bg = ctx.ui.colors.background;
        if (_lastSyncedDark != isDark || _lastSyncedArgb != bg.toARGB32()) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _syncNativeTheme();
          });
        }

        final Widget framed = ColoredBox(
          color: bg,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              AppDesktopWindowBar(
                title: widget.title,
                platform: _platform,
                windowState: winState,
              ),
              Expanded(child: widget.child),
            ],
          ),
        );

        // Provide slim edge & corner resize handles for undecorated Linux GTK3
        // windows whenever the window is neither maximized nor fullscreen.
        if (!isLinux || winState.isMaximized || winState.isFullScreen) {
          return framed;
        }
        return _LinuxResizeFrameOverlay(child: framed);
      },
    );
  }
}

/// Custom theme-matched desktop window titlebar rendered at the very top of
/// native macOS and Linux windows.
class AppDesktopWindowBar extends StatelessWidget {
  const AppDesktopWindowBar({
    super.key,
    required this.title,
    required this.platform,
    required this.windowState,
  });

  static const double barHeight = 36.0;

  final String title;
  final TargetPlatform platform;
  final AppDesktopWindowState windowState;

  bool get _isMac => platform == TargetPlatform.macOS;

  @override
  Widget build(BuildContext context) {
    final UiTheme theme = context.ui;
    final UiColors colors = theme.colors;
    final bool isDark = theme.brightness == Brightness.dark;
    final bool focused = windowState.isFocused;

    final Widget brandLabel = IgnorePointer(
      child: Opacity(
        opacity: focused ? 0.86 : 0.48,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const AppLogoMark(size: 13, rounded: false),
            const SizedBox(width: 7),
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.uiText.caption.copyWith(
                inherit: false,
                fontSize: context.fs(12.0),
                fontWeight: FontWeight.w600,
                letterSpacing: -0.1,
                color: colors.foregroundMuted,
                decoration: TextDecoration.none,
              ),
            ),
          ],
        ),
      ),
    );

    final Widget dragSurface = GestureDetector(
      key: const ValueKey<String>('desktop-window-drag-region'),
      behavior: HitTestBehavior.translucent,
      onDoubleTap: () => unawaited(AppDesktopWindowChrome.toggleMaximize()),
      onPanStart: (_) => unawaited(AppDesktopWindowChrome.startDrag()),
      child: const SizedBox.expand(),
    );

    return RepaintBoundary(
      child: Container(
        key: const ValueKey<String>('desktop-window-bar'),
        height: barHeight,
        decoration: BoxDecoration(
          color: colors.background,
          border: Border(
            bottom: BorderSide(
              color: colors.border.withValues(alpha: isDark ? 0.55 : 0.68),
              width: theme.borders.hairline,
            ),
          ),
        ),
        child: Stack(
          alignment: Alignment.center,
          children: <Widget>[
            Positioned.fill(child: dragSurface),
            if (_isMac) ...<Widget>[
              Center(child: brandLabel),
              Positioned(
                left: 12,
                top: 0,
                bottom: 0,
                child: _MacWindowControls(
                  windowState: windowState,
                  isDark: isDark,
                ),
              ),
            ] else ...<Widget>[
              Positioned(
                left: 14,
                top: 0,
                bottom: 0,
                child: Center(child: brandLabel),
              ),
              Positioned(
                right: 8,
                top: 0,
                bottom: 0,
                child: _LinuxWindowControls(
                  windowState: windowState,
                  isDark: isDark,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Custom macOS three-button cluster styled in AlphaJournal's sleek minimal
/// palette: refined tonal dots matching the app surface at rest, illuminating
/// smoothly on hover with crisp micro-glyphs (`×`, `−`, `⤢`).
class _MacWindowControls extends StatefulWidget {
  const _MacWindowControls({required this.windowState, required this.isDark});

  final AppDesktopWindowState windowState;
  final bool isDark;

  @override
  State<_MacWindowControls> createState() => _MacWindowControlsState();
}

class _MacWindowControlsState extends State<_MacWindowControls> {
  bool _groupHovered = false;

  @override
  Widget build(BuildContext context) {
    final UiColors colors = context.ui.colors;
    final bool focused = widget.windowState.isFocused;
    final bool isFullScreen = widget.windowState.isFullScreen;
    final bool reduceMotion = MediaQuery.disableAnimationsOf(context);

    final Color idleFill = widget.isDark
        ? colors.foreground.withValues(alpha: focused ? 0.22 : 0.11)
        : colors.foreground.withValues(alpha: focused ? 0.18 : 0.09);
    final Color idleBorder = colors.borderStrong.withValues(
      alpha: focused ? (widget.isDark ? 0.55 : 0.50) : 0.28,
    );

    Color contrastGlyphFor(Color bg) =>
        ThemeData.estimateBrightnessForColor(bg) == Brightness.dark
        ? colors.onDestructive
        : (widget.isDark ? colors.background : colors.foreground);

    return MouseRegion(
      key: const ValueKey<String>('mac-window-controls'),
      onEnter: (_) => setState(() => _groupHovered = true),
      onExit: (_) => setState(() => _groupHovered = false),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          _MacControlDot(
            key: const ValueKey<String>('window-btn-close'),
            label: 'Close window',
            tooltip: 'Close',
            icon: Icons.close_rounded,
            activeColor: colors.destructive,
            glyphColor: contrastGlyphFor(colors.destructive),
            idleFill: idleFill,
            idleBorder: idleBorder,
            showActive: _groupHovered,
            reduceMotion: reduceMotion,
            onTap: () => unawaited(AppDesktopWindowChrome.close()),
          ),
          _MacControlDot(
            key: const ValueKey<String>('window-btn-minimize'),
            label: 'Minimize window',
            tooltip: 'Minimize',
            icon: Icons.remove_rounded,
            activeColor: colors.warning,
            glyphColor: contrastGlyphFor(colors.warning),
            idleFill: idleFill,
            idleBorder: idleBorder,
            showActive: _groupHovered,
            reduceMotion: reduceMotion,
            onTap: () => unawaited(AppDesktopWindowChrome.minimize()),
          ),
          _MacControlDot(
            key: const ValueKey<String>('window-btn-maximize'),
            label: isFullScreen ? 'Exit full screen' : 'Enter full screen',
            tooltip: isFullScreen ? 'Exit Full Screen' : 'Full Screen',
            icon: isFullScreen
                ? Icons.close_fullscreen_rounded
                : Icons.open_in_full_rounded,
            activeColor: colors.success,
            glyphColor: contrastGlyphFor(colors.success),
            idleFill: idleFill,
            idleBorder: idleBorder,
            showActive: _groupHovered,
            reduceMotion: reduceMotion,
            onTap: () => unawaited(AppDesktopWindowChrome.toggleFullScreen()),
          ),
        ],
      ),
    );
  }
}

class _MacControlDot extends StatefulWidget {
  const _MacControlDot({
    super.key,
    required this.label,
    required this.tooltip,
    required this.icon,
    required this.activeColor,
    required this.glyphColor,
    required this.idleFill,
    required this.idleBorder,
    required this.showActive,
    required this.reduceMotion,
    required this.onTap,
  });

  final String label;
  final String tooltip;
  final IconData icon;
  final Color activeColor;
  final Color glyphColor;
  final Color idleFill;
  final Color idleBorder;
  final bool showActive;
  final bool reduceMotion;
  final VoidCallback onTap;

  @override
  State<_MacControlDot> createState() => _MacControlDotState();
}

class _MacControlDotState extends State<_MacControlDot> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final Duration duration = widget.reduceMotion
        ? Duration.zero
        : const Duration(milliseconds: 140);
    final Color fill = widget.showActive
        ? (_pressed
              ? widget.activeColor.withValues(alpha: 0.78)
              : widget.activeColor)
        : widget.idleFill;
    final Color border = widget.showActive
        ? widget.activeColor.withValues(alpha: 0.9)
        : widget.idleBorder;

    return Tooltip(
      message: widget.tooltip,
      waitDuration: const Duration(milliseconds: 500),
      child: Semantics(
        button: true,
        label: widget.label,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (_) => setState(() => _pressed = true),
          onTapCancel: () => setState(() => _pressed = false),
          onTapUp: (_) => setState(() => _pressed = false),
          onTap: widget.onTap,
          child: SizedBox(
            width: 22,
            height: 28,
            child: Center(
              child: AnimatedContainer(
                duration: duration,
                curve: Curves.easeOutCubic,
                width: 13,
                height: 13,
                decoration: BoxDecoration(
                  color: fill,
                  shape: BoxShape.circle,
                  border: Border.all(color: border, width: 0.75),
                ),
                alignment: Alignment.center,
                child: AnimatedOpacity(
                  duration: duration,
                  opacity: widget.showActive ? 1.0 : 0.0,
                  child: Icon(
                    widget.icon,
                    size: 8.5,
                    color: widget.glyphColor.withValues(alpha: 0.92),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Custom Linux three-button window controls matching AlphaJournal's exact
/// monochrome header button design (rounded hover pills on the right edge).
class _LinuxWindowControls extends StatelessWidget {
  const _LinuxWindowControls({required this.windowState, required this.isDark});

  final AppDesktopWindowState windowState;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    final UiColors colors = context.ui.colors;
    final bool expanded = windowState.isMaximized || windowState.isFullScreen;
    final bool focused = windowState.isFocused;

    return Row(
      key: const ValueKey<String>('linux-window-controls'),
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        _LinuxControlButton(
          key: const ValueKey<String>('window-btn-minimize'),
          label: 'Minimize window',
          tooltip: 'Minimize',
          icon: Icons.remove_rounded,
          iconSize: 15,
          focused: focused,
          hoverFill: colors.surfaceHover,
          hoverForeground: colors.foreground,
          onTap: () => unawaited(AppDesktopWindowChrome.minimize()),
        ),
        const SizedBox(width: 2),
        _LinuxControlButton(
          key: const ValueKey<String>('window-btn-maximize'),
          label: expanded ? 'Restore window' : 'Maximize window',
          tooltip: expanded ? 'Restore' : 'Maximize',
          icon: expanded
              ? Icons.filter_none_rounded
              : Icons.crop_square_rounded,
          iconSize: expanded ? 12.5 : 14,
          focused: focused,
          hoverFill: colors.surfaceHover,
          hoverForeground: colors.foreground,
          onTap: () => unawaited(AppDesktopWindowChrome.toggleMaximize()),
        ),
        const SizedBox(width: 2),
        _LinuxControlButton(
          key: const ValueKey<String>('window-btn-close'),
          label: 'Close window',
          tooltip: 'Close',
          icon: Icons.close_rounded,
          iconSize: 15,
          focused: focused,
          hoverFill: colors.destructive,
          hoverForeground: colors.onDestructive,
          onTap: () => unawaited(AppDesktopWindowChrome.close()),
        ),
      ],
    );
  }
}

class _LinuxControlButton extends StatefulWidget {
  const _LinuxControlButton({
    super.key,
    required this.label,
    required this.tooltip,
    required this.icon,
    required this.iconSize,
    required this.focused,
    required this.hoverFill,
    required this.hoverForeground,
    required this.onTap,
  });

  final String label;
  final String tooltip;
  final IconData icon;
  final double iconSize;
  final bool focused;
  final Color hoverFill;
  final Color hoverForeground;
  final VoidCallback onTap;

  @override
  State<_LinuxControlButton> createState() => _LinuxControlButtonState();
}

class _LinuxControlButtonState extends State<_LinuxControlButton> {
  bool _hovered = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final UiColors colors = context.ui.colors;
    final bool reduceMotion = MediaQuery.disableAnimationsOf(context);
    final Color bg = _hovered
        ? (_pressed
              ? widget.hoverFill.withValues(alpha: 0.82)
              : widget.hoverFill)
        : Colors.transparent;
    final Color fg = _hovered
        ? widget.hoverForeground
        : colors.foregroundMuted.withValues(alpha: widget.focused ? 0.9 : 0.48);

    return Tooltip(
      message: widget.tooltip,
      waitDuration: const Duration(milliseconds: 500),
      child: Semantics(
        button: true,
        label: widget.label,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() {
            _hovered = false;
            _pressed = false;
          }),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (_) => setState(() => _pressed = true),
            onTapCancel: () => setState(() => _pressed = false),
            onTapUp: (_) => setState(() => _pressed = false),
            onTap: widget.onTap,
            child: AnimatedContainer(
              duration: reduceMotion
                  ? Duration.zero
                  : const Duration(milliseconds: 120),
              width: 30,
              height: 26,
              decoration: BoxDecoration(
                color: bg,
                borderRadius: BorderRadius.circular(7),
              ),
              alignment: Alignment.center,
              child: Icon(widget.icon, size: widget.iconSize, color: fg),
            ),
          ),
        ),
      ),
    );
  }
}

/// Thin translucent edge & corner resize targets for undecorated Linux GTK3
/// windows so users keep full desktop edge-resizing without a native header.
class _LinuxResizeFrameOverlay extends StatelessWidget {
  const _LinuxResizeFrameOverlay({required this.child});

  static const double _edge = 4.0;
  static const double _corner = 9.0;

  final Widget child;

  Widget _handle(AppWindowResizeEdge edge) => MouseRegion(
    cursor: edge.cursor,
    opaque: false,
    child: Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (PointerDownEvent event) {
        if (event.buttons == kPrimaryButton) {
          unawaited(AppDesktopWindowChrome.startResize(edge));
        }
      },
      child: const SizedBox.expand(),
    ),
  );

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: <Widget>[
        Positioned.fill(child: child),
        Positioned(
          top: 0,
          left: _corner,
          right: _corner,
          height: _edge,
          child: _handle(AppWindowResizeEdge.north),
        ),
        Positioned(
          bottom: 0,
          left: _corner,
          right: _corner,
          height: _edge,
          child: _handle(AppWindowResizeEdge.south),
        ),
        Positioned(
          left: 0,
          top: _corner,
          bottom: _corner,
          width: _edge,
          child: _handle(AppWindowResizeEdge.west),
        ),
        Positioned(
          right: 0,
          top: _corner,
          bottom: _corner,
          width: _edge,
          child: _handle(AppWindowResizeEdge.east),
        ),
        Positioned(
          top: 0,
          left: 0,
          width: _corner,
          height: _corner,
          child: _handle(AppWindowResizeEdge.northWest),
        ),
        Positioned(
          top: 0,
          right: 0,
          width: _corner,
          height: _corner,
          child: _handle(AppWindowResizeEdge.northEast),
        ),
        Positioned(
          bottom: 0,
          left: 0,
          width: _corner,
          height: _corner,
          child: _handle(AppWindowResizeEdge.southWest),
        ),
        Positioned(
          bottom: 0,
          right: 0,
          width: _corner,
          height: _corner,
          child: _handle(AppWindowResizeEdge.southEast),
        ),
      ],
    );
  }
}
