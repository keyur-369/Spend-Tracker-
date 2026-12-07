import 'package:flutter/material.dart';

/// Source shades ordered darkest to lightest. Material roles may use blended
/// tones of these colors so that interactive text remains readable.
class ThemePalette {
  const ThemePalette(this.shades);

  final List<Color> shades;

  ColorScheme scheme(Brightness brightness) {
    final [deep, strong, mid, accent, highlight, pale] = shades;
    final dark = brightness == Brightness.dark;
    Color blend(Color a, Color b, double t) => Color.lerp(a, b, t)!;
    final surface = dark ? deep : blend(Colors.white, pale, .38);
    final lowest = dark ? blend(deep, Colors.black, .13) : Colors.white;
    final low =
        dark ? blend(deep, strong, .32) : blend(Colors.white, pale, .55);
    final container =
        dark ? blend(deep, strong, .5) : blend(Colors.white, pale, .77);
    final high = dark ? blend(deep, strong, .69) : pale;
    final highest =
        dark ? blend(strong, mid, .08) : blend(pale, highlight, .15);
    final onSurface = dark ? pale : deep;
    final onVariant = ensureContrast(dark ? highlight : strong, high);
    final onControl = dark ? blend(deep, Colors.black, .35) : Colors.white;
    final primary = ensureContrast(
        dark ? highlight : mid, dark ? highest : high,
        endpoint: dark ? Colors.white : Colors.black);
    final secondary = ensureContrast(
        dark ? blend(accent, highlight, .68) : strong, dark ? highest : high,
        endpoint: dark ? Colors.white : Colors.black);
    final tertiary = ensureContrast(
      ensureContrast(accent, onControl),
      dark ? highest : high,
      endpoint: dark ? Colors.white : Colors.black,
    );
    final selection =
        dark ? blend(strong, mid, .26) : blend(pale, highlight, .49);
    final selectionText = ensureContrast(onSurface, selection);
    final subtleSelection = dark ? blend(deep, strong, .74) : pale;
    final alternateSelection =
        dark ? blend(strong, mid, .42) : blend(pale, highlight, .25);
    final base = ColorScheme.fromSeed(seedColor: mid, brightness: brightness);
    return base.copyWith(
      primary: primary,
      onPrimary: onControl,
      primaryContainer: selection,
      onPrimaryContainer: selectionText,
      secondary: secondary,
      onSecondary: onControl,
      secondaryContainer: subtleSelection,
      onSecondaryContainer: ensureContrast(onSurface, subtleSelection),
      tertiary: tertiary,
      onTertiary: onControl,
      tertiaryContainer: alternateSelection,
      onTertiaryContainer: ensureContrast(onSurface, alternateSelection),
      surface: surface,
      onSurface: onSurface,
      onSurfaceVariant: ensureContrast(onVariant, highest),
      surfaceBright: high,
      surfaceDim: dark ? lowest : highest,
      surfaceContainerLowest: lowest,
      surfaceContainerLow: low,
      surfaceContainer: container,
      surfaceContainerHigh: high,
      surfaceContainerHighest: highest,
      inverseSurface: dark ? pale : strong,
      onInverseSurface:
          ensureContrast(dark ? deep : pale, dark ? pale : strong),
      inversePrimary:
          ensureContrast(dark ? mid : highlight, dark ? pale : strong),
      outline: ensureContrast(dark ? accent : mid, highest, minimum: 3),
      outlineVariant: blend(high, dark ? highlight : strong, .22),
      surfaceTint: primary,
    );
  }
}

double colorContrast(Color a, Color b) {
  final first = a.computeLuminance();
  final second = b.computeLuminance();
  return first > second
      ? (first + .05) / (second + .05)
      : (second + .05) / (first + .05);
}

Color ensureContrast(Color color, Color background,
    {double minimum = 4.5, Color? endpoint}) {
  final target = endpoint ??
      (colorContrast(Colors.black, background) >=
              colorContrast(Colors.white, background)
          ? Colors.black
          : Colors.white);
  return Color.lerp(
      color, target, contrastBlendAmount(color, background, target, minimum))!;
}

double contrastBlendAmount(
    Color color, Color background, Color target, double minimum) {
  if (colorContrast(color, background) >= minimum) return 0;
  var low = 0.0;
  var high = 1.0;
  for (var step = 0; step < 14; step++) {
    final amount = (low + high) / 2;
    if (colorContrast(Color.lerp(color, target, amount)!, background) >=
        minimum) {
      high = amount;
    } else {
      low = amount;
    }
  }
  return high;
}
