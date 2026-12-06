import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spend_tracker/app_theme.dart';
import 'package:spend_tracker/appearance_screen.dart';
import 'package:spend_tracker/main.dart';
import 'package:spend_tracker/settings_screen.dart';

double _contrast(Color first, Color second) {
  final a = first.computeLuminance();
  final b = second.computeLuminance();
  return (max(a, b) + 0.05) / (min(a, b) + 0.05);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Classic Light matches the previous Material theme', () async {
    SharedPreferences.setMockInitialValues({});
    expect(await AppearanceController.restore(), defaultAppearance);
    final previous = ThemeData(
      colorSchemeSeed: Colors.teal,
      useMaterial3: true,
      fontFamily: 'Inter',
      fontFamilyFallback: const ['sans-serif'],
    );
    final classic = AppPalette.classic.theme(Brightness.light);
    expect(classic.colorScheme, previous.colorScheme);
    expect(classic.textTheme, previous.textTheme);
    expect(classic.scaffoldBackgroundColor, previous.scaffoldBackgroundColor);
  });

  test('Mode and palette persist independently across restoration', () async {
    SharedPreferences.setMockInitialValues({});
    final controller = AppearanceController();
    addTearDown(controller.dispose);

    final writes = [
      controller.setPalette(AppPalette.rose),
      controller.setMode(ThemeMode.dark),
      controller.setPalette(AppPalette.oceanBlue),
      controller.setMode(ThemeMode.system),
    ];
    expect(controller.value,
        (mode: ThemeMode.system, palette: AppPalette.oceanBlue));
    await Future.wait(writes);
    await (await SharedPreferences.getInstance()).reload();
    expect(await AppearanceController.restore(), controller.value);

    SharedPreferences.setMockInitialValues({
      'appearance_mode': 'unavailable',
      'appearance_palette': 'lavender',
    });
    expect(await AppearanceController.restore(),
        (mode: ThemeMode.light, palette: AppPalette.lavender));
  });

  test('Font and card sizes default to Medium and restore independently',
      () async {
    SharedPreferences.setMockInitialValues({});
    expect(await AppearanceController.restoreSizes(), defaultDisplaySizes);
    final controller = AppearanceController();
    addTearDown(controller.dispose);
    await Future.wait([
      controller.setFontSize(DisplaySize.large),
      controller.setCardSize(DisplaySize.small),
    ]);
    expect(await AppearanceController.restoreSizes(),
        (font: DisplaySize.large, card: DisplaySize.small));
    const scaler = AppTextScaler(TextScaler.linear(1.25), 1.12);
    expect(scaler.scale(20), closeTo(28, .001));
  });

  testWidgets('Card dimensions adapt to the phone and selected card size',
      (tester) async {
    final controller = AppearanceController();
    addTearDown(controller.dispose);
    SharedPreferences.setMockInitialValues({});
    var dimension = 0.0;
    Future<void> measure(double width) async {
      await tester.pumpWidget(AppearanceScope(
        controller: controller,
        child: MediaQuery(
          data: MediaQueryData(size: Size(width, 640)),
          child: Builder(builder: (context) {
            dimension = cardDimension(context, 100);
            return const SizedBox.shrink();
          }),
        ),
      ));
    }

    await measure(320);
    final narrow = dimension;
    await measure(400);
    expect(dimension, greaterThan(narrow));
    final medium = dimension;
    await controller.setCardSize(DisplaySize.small);
    await tester.pump();
    expect(dimension, lessThan(medium));
    await controller.setCardSize(DisplaySize.large);
    await tester.pump();
    expect(dimension, greaterThan(medium));
  });

  test('All palettes have readable text, financial colors, and charts', () {
    for (final palette in AppPalette.values) {
      for (final brightness in Brightness.values) {
        final theme = palette.theme(brightness);
        final scheme = theme.colorScheme;
        final finance = theme.extension<FinanceColors>()!;
        for (final (foreground, background) in [
          (scheme.onSurface, scheme.surface),
          (scheme.onSurfaceVariant, scheme.surfaceContainerLowest),
          (scheme.onSecondaryContainer, scheme.secondaryContainer),
          (scheme.onPrimaryContainer, scheme.primaryContainer),
          (scheme.onPrimary, scheme.primary),
          (scheme.onPrimary, scheme.tertiary),
          (scheme.onError, scheme.error),
          (finance.income, scheme.surfaceContainerLow),
          (finance.expense, scheme.surfaceContainerLow),
          (finance.warning, scheme.surfaceContainerHighest),
          (finance.onWarning, finance.warning),
        ]) {
          expect(_contrast(foreground, background), greaterThanOrEqualTo(4.5),
              reason:
                  '${palette.label} ${brightness.name}: $foreground on $background');
        }
      }
      final paper = palette.reportScheme;
      expect(_contrast(Colors.white, paper.primary), greaterThanOrEqualTo(4.5));
      expect(_contrast(paper.primary, const Color(0xFFF8FAFC)),
          greaterThanOrEqualTo(3));
    }
  });

  testWidgets('Appearance changes the existing app and System tracks the phone',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    const channel = BasicMessageChannel<Object?>(
      'dev.flutter.pigeon.firebase_core_platform_interface.FirebaseCoreHostApi.initializeCore',
      StandardMessageCodec(),
    );
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockDecodedMessageHandler(
        channel, (_) async => ['unavailable', 'Firebase unavailable', null]);
    addTearDown(() => messenger.setMockDecodedMessageHandler(channel, null));
    addTearDown(
        tester.binding.platformDispatcher.clearPlatformBrightnessTestValue);

    tester.binding.platformDispatcher.platformBrightnessTestValue =
        Brightness.dark;
    await tester.pumpWidget(const MyApp());
    await tester.pumpAndSettle();
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    navigator.push<void>(MaterialPageRoute(
      builder: (_) => SettingsScreen(selectedMonth: DateTime(2026, 12)),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Appearance'));
    await tester.pumpAndSettle();

    ThemeData activeTheme() =>
        Theme.of(tester.element(find.byType(AppearanceScreen)));
    expect(activeTheme().brightness, Brightness.light);
    expect(
        activeTheme().colorScheme, AppPalette.classic.scheme(Brightness.light));

    await tester.ensureVisible(find.text('Ocean Blue'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ocean Blue'));
    await tester.pumpAndSettle();
    expect(activeTheme().colorScheme,
        AppPalette.oceanBlue.scheme(Brightness.light));

    await tester.ensureVisible(find.text('Dark'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dark'));
    await tester.pumpAndSettle();
    expect(activeTheme().colorScheme,
        AppPalette.oceanBlue.scheme(Brightness.dark));

    await tester.tap(find.text('System'));
    await tester.pumpAndSettle();
    expect(activeTheme().brightness, Brightness.dark);
    tester.binding.platformDispatcher.platformBrightnessTestValue =
        Brightness.light;
    await tester.pumpAndSettle();
    expect(activeTheme().colorScheme,
        AppPalette.oceanBlue.scheme(Brightness.light));
    expect(await AppearanceController.restore(),
        (mode: ThemeMode.system, palette: AppPalette.oceanBlue));
    expect(
        tester.state<NavigatorState>(find.byType(Navigator)), same(navigator));
    expect(tester.takeException(), isNull);
  });
}
