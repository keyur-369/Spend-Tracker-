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

  test('Stored theme IDs survive upgrades and invalid palettes use Classic',
      () async {
    for (final palette in AppPalette.values) {
      SharedPreferences.setMockInitialValues({
        'appearance_mode': 'dark',
        'appearance_palette': palette.id,
      });
      expect(await AppearanceController.restore(),
          (mode: ThemeMode.dark, palette: palette));
    }
    for (final oldValue in ['missingTheme', 40]) {
      SharedPreferences.setMockInitialValues({
        'appearance_mode': 'system',
        'appearance_palette': oldValue,
      });
      expect(await AppearanceController.restore(),
          (mode: ThemeMode.system, palette: AppPalette.classic));
    }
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

  test('All ten source palettes produce accessible custom roles in both modes',
      () {
    final custom = AppPalette.values.where((palette) => palette.source != null);
    expect(custom, hasLength(10));
    expect(
        AppPalette.values.map((palette) => palette.id).toSet(), hasLength(16));
    for (final palette in custom) {
      final shades = palette.source!.shades;
      expect(shades, hasLength(6));
      final luminances =
          shades.map((shade) => shade.computeLuminance()).toList();
      expect(luminances, [...luminances]..sort());
      for (final brightness in Brightness.values) {
        final theme = palette.theme(brightness);
        final scheme = theme.colorScheme;
        final design = theme.extension<PaletteDesign>()!;
        final finance = theme.extension<FinanceColors>()!;
        expect(palette.previewSwatches(brightness), shades);
        expect(scheme.surface, isNot(scheme.surfaceContainer));
        expect(theme.inputDecorationTheme.fillColor,
            scheme.surfaceContainerLowest);
        for (final (foreground, background) in [
          (scheme.onSurface, scheme.surfaceContainerHighest),
          (scheme.onSurfaceVariant, scheme.surfaceContainerHighest),
          (scheme.onSecondary, scheme.secondary),
          (scheme.onTertiary, scheme.tertiary),
          (scheme.onTertiaryContainer, scheme.tertiaryContainer),
          (scheme.onInverseSurface, scheme.inverseSurface),
          (finance.transfer!, scheme.surfaceContainerHighest),
          for (final color in design.header.colors) (design.onHeader, color),
        ]) {
          expect(_contrast(foreground, background), greaterThanOrEqualTo(4.5),
              reason:
                  '${palette.label} ${brightness.name}: $foreground on $background');
        }
        expect(_contrast(design.chartAccent, scheme.surfaceContainerLow),
            greaterThanOrEqualTo(3));
        expect(finance.income.g, greaterThan(finance.income.r));
        expect(finance.expense.r, greaterThan(finance.expense.g));
      }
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

    await tester.tap(find.text('System Default'));
    await tester.pumpAndSettle();
    expect(activeTheme().brightness, Brightness.dark);
    tester.binding.platformDispatcher.platformBrightnessTestValue =
        Brightness.light;
    await tester.pumpAndSettle();
    expect(activeTheme().colorScheme,
        AppPalette.oceanBlue.scheme(Brightness.light));
    expect(await AppearanceController.restore(),
        (mode: ThemeMode.system, palette: AppPalette.oceanBlue));
    await tester.ensureVisible(find.text('Midnight Emerald'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Midnight Emerald'));
    await tester.pumpAndSettle();
    expect(activeTheme().colorScheme,
        AppPalette.midnightEmerald.scheme(Brightness.light));
    tester.binding.platformDispatcher.platformBrightnessTestValue =
        Brightness.dark;
    await tester.pumpAndSettle();
    expect(activeTheme().colorScheme,
        AppPalette.midnightEmerald.scheme(Brightness.dark));
    expect(
        tester.state<NavigatorState>(find.byType(Navigator)), same(navigator));

    await (await SharedPreferences.getInstance()).reload();
    final restored = await AppearanceController.restore();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(MyApp(appearance: restored));
    // The first frame already uses the restored theme, while startup is pending.
    expect(Theme.of(tester.element(find.byType(Scaffold))).colorScheme,
        AppPalette.midnightEmerald.scheme(Brightness.dark));
    await tester.pumpAndSettle();
    tester.state<NavigatorState>(find.byType(Navigator)).push<void>(
        MaterialPageRoute(builder: (_) => const AppearanceScreen()));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Reset to Classic'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reset to Classic'));
    await tester.pumpAndSettle();
    expect(
        activeTheme().colorScheme, AppPalette.classic.scheme(Brightness.dark));
    expect(await AppearanceController.restore(),
        (mode: ThemeMode.system, palette: AppPalette.classic));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Theme gallery and Material controls fit compact phone widths',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final controller = AppearanceController();
    addTearDown(controller.dispose);
    SharedPreferences.setMockInitialValues({});

    for (final (width, scale) in [(320.0, 1.0), (392.0, 1.3), (460.0, 1.9)]) {
      tester.view.physicalSize = Size(width, 720);
      for (final brightness in Brightness.values) {
        await tester.pumpWidget(AppearanceScope(
          controller: controller,
          child: MaterialApp(
            theme: AppPalette.sunsetCoral.theme(brightness),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            home: const AppearanceScreen(),
          ),
        ));
        await tester.pumpAndSettle();
        final modeSelector = find.byType(SegmentedButton<ThemeMode>);
        final sizeSelectors = find.byType(SegmentedButton<DisplaySize>);
        final direction = scale > 1.5 ? Axis.vertical : Axis.horizontal;
        expect(
            tester.widget<SegmentedButton<ThemeMode>>(modeSelector).direction,
            direction);
        expect(sizeSelectors, findsNWidgets(2));
        expect(
            tester
                .widgetList<SegmentedButton<DisplaySize>>(sizeSelectors)
                .map((selector) => selector.direction),
            everyElement(direction));
        if (width == 320 && brightness == Brightness.light) {
          await tester.ensureVisible(modeSelector);
          await tester.pumpAndSettle();
          await tester.tap(find.text('System Default'));
          await tester.tap(find.descendant(
              of: sizeSelectors.first, matching: find.text('Small')));
          await tester.tap(find.descendant(
              of: sizeSelectors.last, matching: find.text('Large')));
          await tester.pumpAndSettle();
          expect((await AppearanceController.restore()).mode, ThemeMode.system);
          expect(await AppearanceController.restoreSizes(),
              (font: DisplaySize.small, card: DisplaySize.large));
        }
        await tester.ensureVisible(find.text('Burnt Copper'));
        await tester.pumpAndSettle();
        showDialog<void>(
          context: tester.element(find.byType(AppearanceScreen)),
          builder: (_) => const AlertDialog(
            title: Text('Add transaction'),
            content:
                TextField(decoration: InputDecoration(labelText: 'Amount')),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(TextField), findsOneWidget);
        expect(tester.takeException(), isNull);
        tester.state<NavigatorState>(find.byType(Navigator)).pop();
        await tester.pumpAndSettle();
      }
    }
  });
}
