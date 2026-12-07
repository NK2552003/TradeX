import 'package:flutter/material.dart';
import 'package:alphajournal/core/flutter-ui/components/ui_candle_chart.dart';

/// App sizing presets that keep the device's accessibility preferences active.
enum AppZoom {
  system('System default', 1),
  compact('Compact', 0.92),
  comfortable('Comfortable', 1.08),
  large('Large', 1.16),
  extraLarge('Extra large', 1.25);

  const AppZoom(this.label, this.factor);

  static const preferenceKey = 'ax_theme_zoom';

  final String label;
  final double factor;

  static AppZoom? fromPreference(String? value) =>
      values.where((preset) => preset.name == value).firstOrNull;
}

enum AppTextSize {
  system('System default'),
  small('Small', 0.9),
  standard('Default', 1),
  large('Large', 1.15),
  extraLarge('Extra large', 1.3);

  const AppTextSize(this.label, [this.factor]);

  static const preferenceKey = 'ax_text_size';

  final String label;
  final double? factor;

  static AppTextSize? fromPreference(String? value) =>
      values.where((preset) => preset.name == value).firstOrNull;

  TextScaler resolve(TextScaler system) {
    final preset = factor;
    return preset == null ? system : TextScaler.linear(preset);
  }
}

/// Controller for managing the application theme mode (system, dark, light),
/// layout spacing density, and global financial chart defaults.
class AppThemeController extends ChangeNotifier {
  AppThemeController([
    ThemeMode initialMode = ThemeMode.system,
    String initialDensity = 'Comfortable',
    String initialChartRange = '1D',
    String initialChartStyle = 'Candlestick',
    String initialColorConvention = 'Standard (Green/Red)',
    AppZoom initialZoom = AppZoom.system,
    AppTextSize initialTextSize = AppTextSize.system,
    bool initialReduceMotion = false,
  ]) : _mode = initialMode,
       _density = initialDensity,
       _chartRange = initialChartRange,
       _chartStyle = initialChartStyle,
       _colorConvention = initialColorConvention,
       _zoom = initialZoom,
       _textSize = initialTextSize,
       _reduceMotion = initialReduceMotion;

  static const String reduceMotionPreferenceKey = 'ax_reduce_motion';

  ThemeMode _mode;
  String _density;
  String _chartRange;
  String _chartStyle;
  String _colorConvention;
  AppZoom _zoom;
  AppTextSize _textSize;
  bool _reduceMotion;

  ThemeMode get value => _mode;
  ThemeMode get mode => _mode;
  String get density => _density;
  String get chartRange => _chartRange;
  String get chartStyle => _chartStyle;
  String get colorConvention => _colorConvention;
  AppZoom get zoom => _zoom;
  AppTextSize get textSize => _textSize;
  bool get reduceMotion => _reduceMotion;

  UiPriceChartType get preferredPriceChartType => switch (_chartStyle) {
    'Line' => UiPriceChartType.line,
    'Area' => UiPriceChartType.area,
    'Bars' => UiPriceChartType.hollow,
    _ => UiPriceChartType.candles,
  };

  static AppThemeController? maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<AppThemeScope>()
        ?.controller;
  }

  static AppThemeController of(BuildContext context) {
    final AppThemeController? controller = maybeOf(context);
    if (controller == null) {
      throw FlutterError(
        'AppThemeController.of() called with a context that does not contain an AppThemeScope.',
      );
    }
    return controller;
  }

  void setMode(ThemeMode mode) {
    if (_mode != mode) {
      _mode = mode;
      notifyListeners();
    }
  }

  void setDensity(String density) {
    if (_density != density) {
      _density = density;
      notifyListeners();
    }
  }

  void setZoom(AppZoom zoom) {
    if (_zoom == zoom) return;
    _zoom = zoom;
    notifyListeners();
  }

  void setTextSize(AppTextSize textSize) {
    if (_textSize == textSize) return;
    _textSize = textSize;
    notifyListeners();
  }

  void setReduceMotion(bool reduceMotion) {
    if (_reduceMotion == reduceMotion) return;
    _reduceMotion = reduceMotion;
    notifyListeners();
  }

  void setChartRange(String range) {
    if (_chartRange != range) {
      _chartRange = range;
      notifyListeners();
    }
  }

  void setChartStyle(String style) {
    if (_chartStyle != style) {
      _chartStyle = style;
      notifyListeners();
    }
  }

  void setColorConvention(String convention) {
    if (_colorConvention != convention) {
      _colorConvention = convention;
      notifyListeners();
    }
  }

  bool isDark(BuildContext context) {
    if (_mode == ThemeMode.system) {
      return MediaQuery.platformBrightnessOf(context) == Brightness.dark;
    }
    return _mode == ThemeMode.dark;
  }
}

/// Inherited widget scope that exposes [AppThemeController] down the widget tree.
class AppThemeScope extends InheritedNotifier<AppThemeController> {
  const AppThemeScope({
    super.key,
    required AppThemeController controller,
    required super.child,
  }) : super(notifier: controller);

  AppThemeController get controller => notifier!;
}
