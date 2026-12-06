import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum AppPalette {
  classic('Classic', Colors.teal),
  oceanBlue('Ocean Blue', Color(0xFF2563EB)),
  forestGreen('Forest Green', Color(0xFF287044)),
  lavender('Lavender', Color(0xFF7956C9)),
  amber('Amber', Color(0xFFC17B08)),
  rose('Rose', Color(0xFFB94A71));

  const AppPalette(this.label, this.seed);

  final String label;
  final Color seed;

  static final _schemes = <(AppPalette, Brightness), ColorScheme>{};

  ColorScheme scheme(Brightness brightness) => _schemes.putIfAbsent(
        (this, brightness),
        () => ColorScheme.fromSeed(seedColor: seed, brightness: brightness),
      );

  ColorScheme get reportScheme {
    final light = scheme(Brightness.light);
    return this == classic
        ? light.copyWith(
            primary: const Color(0xFF0F766E),
            primaryContainer: const Color(0xFFE6F4F1),
          )
        : light;
  }

  ThemeData theme(Brightness brightness) => ThemeData(
        brightness: brightness,
        colorScheme: scheme(brightness),
        useMaterial3: true,
        fontFamily: 'Inter',
        fontFamilyFallback: const ['sans-serif'],
        extensions: [FinanceColors.forBrightness(brightness)],
      );
}

typedef AppAppearance = ({ThemeMode mode, AppPalette palette});

const defaultAppearance = (mode: ThemeMode.light, palette: AppPalette.classic);

String modeLabel(ThemeMode mode) => switch (mode) {
      ThemeMode.system => 'System',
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
          (mode) => mode.name == prefs.getString(_modeKey),
          orElse: () => defaultAppearance.mode,
        ),
        palette: AppPalette.values.firstWhere(
          (palette) => palette.name == prefs.getString(_paletteKey),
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
    return _save(_paletteKey, palette.name);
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
  });

  final Color income;
  final Color expense;
  final Color warning;
  final Color onWarning;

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
          {Color? income, Color? expense, Color? warning, Color? onWarning}) =>
      FinanceColors(
        income: income ?? this.income,
        expense: expense ?? this.expense,
        warning: warning ?? this.warning,
        onWarning: onWarning ?? this.onWarning,
      );

  @override
  FinanceColors lerp(covariant FinanceColors? other, double t) {
    if (other == null) return this;
    return FinanceColors(
      income: Color.lerp(income, other.income, t)!,
      expense: Color.lerp(expense, other.expense, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      onWarning: Color.lerp(onWarning, other.onWarning, t)!,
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
    final scheme = Theme.of(context).colorScheme;
    final bodyTitle = titleWidget ??
        Row(children: [
          if (!automaticallyImplyLeading && icon != null) ...[
            const SizedBox(width: 12),
            CircleAvatar(
              radius: 16,
              backgroundColor: _controlTint,
              child: Icon(icon, size: 19, color: _foreground),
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
      foregroundColor: _foreground,
      iconTheme: const IconThemeData(color: _foreground),
      actionsIconTheme: const IconThemeData(color: _foreground),
      titleTextStyle: const TextStyle(
        color: _foreground,
        fontSize: 18,
        fontWeight: FontWeight.w700,
      ),
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      shape: const RoundedRectangleBorder(borderRadius: _corners),
      clipBehavior: Clip.antiAlias,
      systemOverlayStyle: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
      ),
      flexibleSpace: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: _corners,
          border: Border.all(color: scheme.primary.withValues(alpha: .55)),
          gradient: LinearGradient(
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
