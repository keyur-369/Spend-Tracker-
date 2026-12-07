import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'theme_palette.dart';

enum AppPalette {
  classic('classic', 'Classic', Colors.teal),
  oceanBlue('oceanBlue', 'Ocean Blue', Color(0xFF2563EB)),
  forestGreen('forestGreen', 'Forest Green', Color(0xFF287044)),
  lavender('lavender', 'Lavender', Color(0xFF7956C9)),
  amber('amber', 'Amber', Color(0xFFC17B08)),
  rose('rose', 'Rose', Color(0xFFB94A71)),
  midnightEmerald.custom(
      'midnightEmerald',
      'Midnight Emerald',
      ThemePalette([
        Color(0xFF071D16),
        Color(0xFF0E3B2E),
        Color(0xFF174D38),
        Color(0xFF2E7D5B),
        Color(0xFF5EBE97),
        Color(0xFFD6F7E8),
      ])),
  sunsetCoral.custom(
      'sunsetCoral',
      'Sunset Coral',
      ThemePalette([
        Color(0xFF351016),
        Color(0xFFA52E36),
        Color(0xFFE25454),
        Color(0xFFFF806A),
        Color(0xFFFFB29D),
        Color(0xFFFFE5DE),
      ])),
  glacierBlue.custom(
      'glacierBlue',
      'Glacier Blue',
      ThemePalette([
        Color(0xFF0B2A3D),
        Color(0xFF104E6F),
        Color(0xFF1E7EA0),
        Color(0xFF4DB6D6),
        Color(0xFFA9E4F7),
        Color(0xFFE6F8FF),
      ])),
  royalBlue.custom(
      'royalBlue',
      'Royal Blue',
      ThemePalette([
        Color(0xFF091747),
        Color(0xFF0D2C8E),
        Color(0xFF1746A2),
        Color(0xFF3B82F6),
        Color(0xFF7DB2FF),
        Color(0xFFE6F0FF),
      ])),
  antiqueGold.custom(
      'antiqueGold',
      'Antique Gold',
      ThemePalette([
        Color(0xFF2E1A05),
        Color(0xFF5C3311),
        Color(0xFFA66B2E),
        Color(0xFFD1A450),
        Color(0xFFF2D7A4),
        Color(0xFFFFF5E1),
      ])),
  dustyRose.custom(
      'dustyRose',
      'Dusty Rose',
      ThemePalette([
        Color(0xFF381A27),
        Color(0xFF6E2D40),
        Color(0xFF98546D),
        Color(0xFFC27C92),
        Color(0xFFE7A9BA),
        Color(0xFFF7E4E9),
      ])),
  cyberLime.custom(
      'cyberLime',
      'Cyber Lime',
      ThemePalette([
        Color(0xFF0B1405),
        Color(0xFF1F3D0D),
        Color(0xFF4A7C0E),
        Color(0xFF8FD728),
        Color(0xFFC7F45B),
        Color(0xFFEAFED6),
      ])),
  lagoonTeal.custom(
      'lagoonTeal',
      'Lagoon Teal',
      ThemePalette([
        Color(0xFF062C30),
        Color(0xFF0B6B6E),
        Color(0xFF0FA3A8),
        Color(0xFF2ED4C7),
        Color(0xFF82ECE4),
        Color(0xFFD9FAF6),
      ])),
  amethyst.custom(
      'amethyst',
      'Amethyst',
      ThemePalette([
        Color(0xFF24103D),
        Color(0xFF4B1E7A),
        Color(0xFF7038A5),
        Color(0xFFA56DE2),
        Color(0xFFD6B6F5),
        Color(0xFFF3E8FF),
      ])),
  burntCopper.custom(
      'burntCopper',
      'Burnt Copper',
      ThemePalette([
        Color(0xFF3B1F0E),
        Color(0xFF6A2E14),
        Color(0xFFA14E22),
        Color(0xFFD2693C),
        Color(0xFFE8A067),
        Color(0xFFFCE9D8),
      ]));

  const AppPalette(this.id, this.label, this.seed) : source = null;
  const AppPalette.custom(this.id, this.label, ThemePalette palette)
      : source = palette,
        seed = null;

  final String id;
  final String label;
  final Color? seed;
  final ThemePalette? source;

  static final _schemes = <(AppPalette, Brightness), ColorScheme>{};
  static final _themes = <(AppPalette, Brightness), ThemeData>{};

  ColorScheme scheme(Brightness brightness) => _schemes.putIfAbsent(
        (this, brightness),
        () =>
            source?.scheme(brightness) ??
            ColorScheme.fromSeed(seedColor: seed!, brightness: brightness),
      );

  List<Color> previewSwatches(Brightness brightness) {
    final colors = scheme(brightness);
    return source?.shades ??
        [
          colors.onSurface,
          colors.primary,
          colors.secondary,
          colors.tertiary,
          colors.primaryContainer,
          colors.surface,
        ];
  }

  ColorScheme get reportScheme {
    final light = scheme(Brightness.light);
    return this == classic
        ? light.copyWith(
            primary: const Color(0xFF0F766E),
            primaryContainer: const Color(0xFFE6F4F1),
          )
        : light;
  }

  ThemeData theme(Brightness brightness) =>
      _themes.putIfAbsent((this, brightness), () => _buildTheme(brightness));

  ThemeData _buildTheme(Brightness brightness) {
    final colors = scheme(brightness);
    final finance = FinanceColors.forBrightness(brightness);
    final tokens = source == null ? null : PaletteDesign.fromScheme(colors);
    return ThemeData(
      brightness: brightness,
      colorScheme: colors,
      useMaterial3: true,
      fontFamily: 'Inter',
      fontFamilyFallback: const ['sans-serif'],
      inputDecorationTheme: tokens != null
          ? InputDecorationThemeData(
              filled: true,
              fillColor: colors.surfaceContainerLowest,
              border:
                  OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
            )
          : null,
      appBarTheme: tokens != null
          ? AppBarThemeData(
              backgroundColor: colors.surface,
              foregroundColor: colors.onSurface,
              systemOverlayStyle: tokens.systemBars,
            )
          : null,
      extensions: [
        if (tokens != null) finance.onSurfaces(colors) else finance,
        if (tokens != null) tokens,
      ],
    );
  }
}

typedef AppAppearance = ({ThemeMode mode, AppPalette palette});

const defaultAppearance = (mode: ThemeMode.light, palette: AppPalette.classic);

String modeLabel(ThemeMode mode) => switch (mode) {
      ThemeMode.system => 'System Default',
      ThemeMode.light => 'Light',
      ThemeMode.dark => 'Dark',
    };

enum DisplaySize {
  small('Small', .88, .83),
  medium('Medium', .96, 1),
  large('Large', 1.12, 1.2);

  const DisplaySize(this.label, this.fontFactor, this.cardFactor);

  final String label;
  final double fontFactor;
  final double cardFactor;
}

typedef DisplaySizes = ({DisplaySize font, DisplaySize card});

const defaultDisplaySizes =
    (font: DisplaySize.medium, card: DisplaySize.medium);

/// Combine the in-app setting with Android's text scaling.
class AppTextScaler extends TextScaler {
  const AppTextScaler(this.systemScaler, this.factor);

  final TextScaler systemScaler;
  final double factor;

  @override
  double scale(double fontSize) => systemScaler.scale(fontSize * factor);

  @override
  double get textScaleFactor => scale(14) / 14;

  @override
  bool operator ==(Object other) =>
      other is AppTextScaler &&
      other.systemScaler == systemScaler &&
      other.factor == factor;

  @override
  int get hashCode => Object.hash(systemScaler, factor);
}

double cardDimension(BuildContext context, double medium) {
  final size =
      AppearanceScope.maybeOf(context)?.sizes.card ?? DisplaySize.medium;
  final width = MediaQuery.sizeOf(context).width;
  final phoneFactor = (.9 + (width - 320) / 800).clamp(.9, 1.05);
  return medium * size.cardFactor * phoneFactor;
}

class AppearanceController extends ValueNotifier<AppAppearance> {
  AppearanceController([
    super.value = defaultAppearance,
    this._sizes = defaultDisplaySizes,
  ]);

  DisplaySizes _sizes;
  DisplaySizes get sizes => _sizes;

  static const _fontSizeKey = 'appearance_font_size';
  static const _cardSizeKey = 'appearance_card_size';

  static Future<DisplaySizes> restoreSizes() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      DisplaySize read(String key) => DisplaySize.values.firstWhere(
            (size) => size.name == prefs.getString(key),
            orElse: () => DisplaySize.medium,
          );
      return (font: read(_fontSizeKey), card: read(_cardSizeKey));
    } on Exception catch (error) {
      debugPrint('Could not restore display sizes: $error');
      return defaultDisplaySizes;
    }
  }

  Future<void> setFontSize(DisplaySize size) {
    if (size == sizes.font) return Future.value();
    _sizes = (font: size, card: sizes.card);
    notifyListeners();
    return _save(_fontSizeKey, size.name);
  }

  Future<void> setCardSize(DisplaySize size) {
    if (size == sizes.card) return Future.value();
    _sizes = (font: sizes.font, card: size);
    notifyListeners();
    return _save(_cardSizeKey, size.name);
  }

  static const _modeKey = 'appearance_mode';
  static const _paletteKey = 'appearance_palette';
  Future<void> _pendingSave = Future<void>.value();

  static Future<AppAppearance> restore() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return (
        mode: ThemeMode.values.firstWhere(
          (mode) => mode.name == prefs.get(_modeKey),
          orElse: () => defaultAppearance.mode,
        ),
        palette: AppPalette.values.firstWhere(
          (palette) => palette.id == prefs.get(_paletteKey),
          orElse: () => defaultAppearance.palette,
        ),
      );
    } on Exception catch (error) {
      debugPrint('Could not restore appearance: $error');
      return defaultAppearance;
    }
  }

  Future<void> setMode(ThemeMode mode) {
    value = (mode: mode, palette: value.palette);
    return _save(_modeKey, mode.name);
  }

  Future<void> setPalette(AppPalette palette) {
    value = (mode: value.mode, palette: palette);
    return _save(_paletteKey, palette.id);
  }

  Future<void> _save(String key, String selection) {
    final save = _pendingSave.then((_) async {
      final prefs = await SharedPreferences.getInstance();
      if (!await prefs.setString(key, selection)) {
        throw StateError('Could not save appearance');
      }
    });
    // A failed write must not block subsequent changes.
    _pendingSave = save.catchError((Object _) {});
    return save;
  }
}

class AppearanceScope extends InheritedNotifier<AppearanceController> {
  const AppearanceScope({
    super.key,
    required AppearanceController controller,
    required super.child,
  }) : super(notifier: controller);

  static AppearanceController? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppearanceScope>()?.notifier;
}

class FinanceColors extends ThemeExtension<FinanceColors> {
  const FinanceColors({
    required this.income,
    required this.expense,
    required this.warning,
    required this.onWarning,
    this.transfer,
  });

  final Color income;
  final Color expense;
  final Color warning;
  final Color onWarning;
  final Color? transfer;
  Color get success => income;
  Color get error => expense;

  FinanceColors onSurfaces(ColorScheme scheme) {
    final darkestTextSurface = scheme.brightness == Brightness.dark
        ? scheme.surfaceContainerHighest
        : scheme.surfaceContainerHigh;
    final readableWarning = ensureContrast(warning, darkestTextSurface);
    return FinanceColors(
      income: ensureContrast(income, darkestTextSurface),
      expense: ensureContrast(expense, darkestTextSurface),
      warning: readableWarning,
      onWarning: ensureContrast(onWarning, readableWarning),
      transfer: ensureContrast(
        scheme.brightness == Brightness.dark
            ? const Color(0xFFD2D9E4)
            : const Color(0xFF475569),
        darkestTextSurface,
      ),
    );
  }

  static FinanceColors forBrightness(Brightness brightness) =>
      brightness == Brightness.dark
          ? const FinanceColors(
              income: Color(0xFF91DBA1),
              expense: Color(0xFFFFB4AB),
              warning: Color(0xFFFFBA74),
              onWarning: Color(0xFF3F2301),
            )
          : const FinanceColors(
              income: Color(0xFF226B36),
              expense: Color(0xFFB3261E),
              warning: Color(0xFF884A06),
              onWarning: Colors.white,
            );

  static FinanceColors of(BuildContext context) {
    final theme = Theme.of(context);
    return theme.extension<FinanceColors>() ?? forBrightness(theme.brightness);
  }

  @override
  FinanceColors copyWith(
          {Color? income,
          Color? expense,
          Color? warning,
          Color? onWarning,
          Color? transfer}) =>
      FinanceColors(
        income: income ?? this.income,
        expense: expense ?? this.expense,
        warning: warning ?? this.warning,
        onWarning: onWarning ?? this.onWarning,
        transfer: transfer ?? this.transfer,
      );

  @override
  FinanceColors lerp(covariant FinanceColors? other, double t) {
    if (other == null) return this;
    return FinanceColors(
      income: Color.lerp(income, other.income, t)!,
      expense: Color.lerp(expense, other.expense, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      onWarning: Color.lerp(onWarning, other.onWarning, t)!,
      transfer: Color.lerp(transfer, other.transfer, t),
    );
  }
}

class PaletteDesign extends ThemeExtension<PaletteDesign> {
  const PaletteDesign({
    required this.header,
    required this.onHeader,
    required this.chartAccent,
    required this.systemBars,
  });

  factory PaletteDesign.fromScheme(ColorScheme scheme) {
    final dark = scheme.brightness == Brightness.dark;
    final foreground = dark ? scheme.onSurface : Colors.white;
    return PaletteDesign(
      header: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          dark
              ? scheme.surfaceContainerLow
              : ensureContrast(scheme.primary, foreground, minimum: 5.7),
          dark
              ? scheme.surfaceContainerHigh
              : ensureContrast(scheme.tertiary, foreground, minimum: 5.7),
        ],
      ),
      onHeader: foreground,
      chartAccent: ensureContrast(
        scheme.tertiary,
        scheme.surfaceContainerLow,
        minimum: 3,
      ),
      systemBars: SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: dark ? Brightness.light : Brightness.dark,
        statusBarBrightness: scheme.brightness,
        systemNavigationBarColor: scheme.surface,
        systemNavigationBarDividerColor: Colors.transparent,
        systemNavigationBarIconBrightness:
            dark ? Brightness.light : Brightness.dark,
      ),
    );
  }

  final LinearGradient header;
  final Color onHeader;
  final Color chartAccent;
  final SystemUiOverlayStyle systemBars;

  @override
  PaletteDesign copyWith({
    LinearGradient? header,
    Color? onHeader,
    Color? chartAccent,
    SystemUiOverlayStyle? systemBars,
  }) =>
      PaletteDesign(
        header: header ?? this.header,
        onHeader: onHeader ?? this.onHeader,
        chartAccent: chartAccent ?? this.chartAccent,
        systemBars: systemBars ?? this.systemBars,
      );

  @override
  PaletteDesign lerp(covariant PaletteDesign? other, double t) {
    if (other == null) return this;
    return PaletteDesign(
      header: LinearGradient.lerp(header, other.header, t)!,
      onHeader: Color.lerp(onHeader, other.onHeader, t)!,
      chartAccent: Color.lerp(chartAccent, other.chartAccent, t)!,
      systemBars: t < .5 ? systemBars : other.systemBars,
    );
  }
}

enum CurrencyDisplay {
  symbol('₹'),
  code('INR ');

  const CurrencyDisplay(this.prefix);
  final String prefix;

  static const _key = 'currency_display';
  static CurrencyDisplay current = symbol;
  static final _formats = <(CurrencyDisplay, int), NumberFormat>{};

  static Future<void> restore() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      current = prefs.getString(_key) == code.name ? code : symbol;
    } on Exception catch (error) {
      debugPrint('Could not restore currency display: $error');
    }
  }

  Future<void> save() async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setString(_key, name)) {
      throw StateError('Could not save currency display');
    }
    current = this;
  }

  static String format(num amount, {int? decimals}) {
    final digits = decimals ?? (amount % 1 == 0 ? 0 : 2);
    return _formats.putIfAbsent(
        (current, digits),
        () => NumberFormat.currency(
              locale: 'en_IN',
              symbol: current.prefix,
              decimalDigits: digits,
            )).format(amount);
  }
}

/// Shared curved gradient AppBar matching the Home dashboard header.
class CurvedGradientAppBar extends StatelessWidget
    implements PreferredSizeWidget {
  const CurvedGradientAppBar({
    super.key,
    this.title,
    this.titleWidget,
    this.icon,
    this.actions,
    this.automaticallyImplyLeading = false,
    this.titleSpacing,
  }) : assert(title != null || titleWidget != null);

  final String? title;
  final Widget? titleWidget;
  final IconData? icon;
  final List<Widget>? actions;
  final bool automaticallyImplyLeading;
  final double? titleSpacing;

  static const toolbarHeight = 64.0;
  static const contentTopSpacing = 10.0;
  static const _corners = BorderRadius.vertical(bottom: Radius.circular(28));
  static const _foreground = Colors.white;
  static const _controlTint = Color(0x1FFFFFFF);

  @override
  Size get preferredSize => const Size.fromHeight(toolbarHeight);

  // Darken only as needed for white text/icons to reach 4.5:1 contrast
  // against translucent header controls.
  static Color readableStop(Color color) {
    final hsv = HSVColor.fromColor(color);
    var stop =
        hsv.withSaturation((hsv.saturation + .19).clamp(0.0, 1.0)).toColor();
    while (Color.alphaBlend(_controlTint, stop).computeLuminance() > .183) {
      stop = Color.alphaBlend(Colors.black.withValues(alpha: .05), stop);
    }
    return stop;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final design = theme.extension<PaletteDesign>();
    final foreground = design?.onHeader ?? _foreground;
    final bodyTitle = titleWidget ??
        Row(children: [
          if (!automaticallyImplyLeading && icon != null) ...[
            const SizedBox(width: 12),
            CircleAvatar(
              radius: 16,
              backgroundColor: _controlTint,
              child: Icon(icon, size: 19, color: foreground),
            ),
            const SizedBox(width: 10),
          ],
          Expanded(
            child: Text(
              title!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ]);

    return AppBar(
      automaticallyImplyLeading: automaticallyImplyLeading,
      toolbarHeight: toolbarHeight,
      titleSpacing: titleSpacing ?? (automaticallyImplyLeading ? 4 : 0),
      centerTitle: false,
      backgroundColor: Colors.transparent,
      foregroundColor: foreground,
      iconTheme: IconThemeData(color: foreground),
      actionsIconTheme: IconThemeData(color: foreground),
      titleTextStyle: TextStyle(
        color: foreground,
        fontSize: 18,
        fontWeight: FontWeight.w700,
      ),
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      shape: const RoundedRectangleBorder(borderRadius: _corners),
      clipBehavior: Clip.antiAlias,
      systemOverlayStyle: design?.systemBars.copyWith(
            statusBarIconBrightness: Brightness.light,
            statusBarBrightness: Brightness.dark,
          ) ??
          const SystemUiOverlayStyle(
            statusBarColor: Colors.transparent,
            statusBarIconBrightness: Brightness.light,
            statusBarBrightness: Brightness.dark,
          ),
      flexibleSpace: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: _corners,
          border: Border.all(
              color: design == null
                  ? scheme.primary.withValues(alpha: .55)
                  : scheme.outlineVariant),
          gradient: design?.header ??
              LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  readableStop(scheme.primary),
                  readableStop(Color.alphaBlend(
                    scheme.tertiary.withValues(alpha: .55),
                    scheme.primary,
                  )),
                ],
              ),
        ),
        child: const SizedBox.expand(),
      ),
      title: bodyTitle,
      actions: actions == null ? null : [...actions!, const SizedBox(width: 4)],
    );
  }
}
