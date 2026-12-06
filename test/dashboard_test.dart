import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spend_tracker/app_theme.dart';
import 'package:spend_tracker/cloud_status.dart';
import 'package:spend_tracker/dashboard_widgets.dart';
import 'package:spend_tracker/db.dart';
import 'package:spend_tracker/home_screen.dart';
import 'package:spend_tracker/future_payments_screen.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<void> _waitFor(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 25 && finder.evaluate().isEmpty; i++) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
    await tester.pump(const Duration(milliseconds: 40));
  }
  expect(finder, findsOneWidget,
      reason: tester
          .widgetList<Text>(find.byType(Text))
          .map((text) => text.data)
          .join(', '));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
        const MethodChannel('home_widget/updates'), (_) async => null);
    messenger.setMockMethodCallHandler(
        const MethodChannel('home_widget'), (_) async => null);
    messenger.setMockMethodCallHandler(
        const MethodChannel('quick_actions_android'), (_) async => null);
    directory =
        await Directory.systemTemp.createTemp('spend-tracker-dashboard-');
    await databaseFactory.setDatabasesPath(directory.path);
    await DB.activateAccount('dashboard-test', restoredSession: true);
    await DB.addManual(20, 'debit', 'Food');
    await DB.addManual(120, 'credit', 'Salary', party: 'online');
  });

  tearDown(() async {
    await (await DB.db).close();
    await directory.delete(recursive: true);
  });

  testWidgets('Pay Later saves a scheduled payment and updates Home',
      (tester) async {
    var savedName = '';
    await tester.pumpWidget(MaterialApp(
      home: FuturePaymentsScreen(
        owner: 'dashboard-test',
        embedded: false,
        onPaymentsChanged: (payments) => savedName = payments.single.name,
      ),
    ));
    await _waitFor(tester, find.text('Add payment'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add payment'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).first, 'Internet bill');
    await tester.enterText(find.byType(TextFormField).at(1), '450');
    await tester.tap(find.text('Save'));
    await _waitFor(tester, find.widgetWithText(ListTile, 'Internet bill'));
    expect(savedName, 'Internet bill');
  });

  testWidgets(
      'Bottom bar plus adds future payments on Pay Later and manual entries on Home',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(392, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(const MaterialApp(
      home: HomeScreen(futurePaymentsOwner: 'dashboard-test'),
    ));
    await _waitFor(tester, find.text('Net this month'));

    // On Home, the center + button floats above the bar and opens manual entry.
    final barPanel = find.descendant(
      of: find.byType(DashboardNavigation),
      matching: find.byType(DashboardPanel),
    );
    final plusButton = find.byTooltip('Add transaction');
    final plusRect = tester.getRect(plusButton);
    final barRect = tester.getRect(barPanel);
    expect(plusRect.top, lessThan(barRect.top - 10));
    expect(plusRect.top, greaterThan(barRect.top - 18));
    await tester.tap(plusButton);
    await tester.pumpAndSettle();
    expect(find.text('Add transaction'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    // On Pay Later, the FAB is hidden and the center + button adds a future payment.
    await tester.tap(find.text('Pay Later'));
    await _waitFor(tester, find.text('Future Payments'));
    await tester.pumpAndSettle();
    expect(find.byType(FloatingActionButton), findsNothing);
    expect(find.text('Add payment'), findsNothing);

    await tester.tap(find.byTooltip('Add future payment'));
    await tester.pumpAndSettle();
    expect(find.text('Add payment'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField).first, 'Internet bill');
    await tester.enterText(find.byType(TextFormField).at(1), '450');
    await tester.tap(find.text('Save'));
    await _waitFor(tester, find.widgetWithText(ListTile, 'Internet bill'));
    await tester.pumpAndSettle();

    // Scheduled payments matches Home Transactions panel controls and filter chips.
    expect(find.text('Scheduled payments'), findsOneWidget);
    expect(find.text('Pending'), findsOneWidget);
    expect(find.text('Paid'), findsOneWidget);
    await tester.tap(find.text('Paid'));
    await tester.pumpAndSettle();
    expect(find.text('No payments match this view'), findsOneWidget);
    await tester.tap(find.text('All').last);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ListTile, 'Internet bill'), findsOneWidget);

    // Still popped up on Pay Later.
    final payLaterBar = tester.getRect(barPanel);
    expect(tester.getRect(find.byTooltip('Add future payment')).top,
        lessThan(payLaterBar.top - 10));

    // Centered inside the locked bar on Reports and Settings with zero vertical jump.
    for (final tab in ['Reports', 'Settings']) {
      await tester.tap(find.text(tab).last);
      await tester.pumpAndSettle();
      final centerPlus = tester.getRect(find.byTooltip('Add transaction'));
      final plusGlyph = tester.getRect(find.descendant(
        of: find.byTooltip('Add transaction'),
        matching: find.byIcon(Icons.add_rounded),
      ));
      final bar = tester.getRect(barPanel);
      expect(bar.top, closeTo(payLaterBar.top, 0.01));
      expect(bar.bottom, closeTo(payLaterBar.bottom, 0.01));
      expect(centerPlus.top, greaterThan(bar.top));
      expect(centerPlus.center.dy, closeTo(bar.center.dy, 0.5));
      expect(centerPlus.center.dx, closeTo(bar.center.dx, 0.5));
      expect(plusGlyph.center.dy, closeTo(centerPlus.center.dy, 0.5));
      expect(plusGlyph.center.dx, closeTo(centerPlus.center.dx, 0.5));
    }

    await tester.tap(find.text('Home').last);
    await tester.pumpAndSettle();
    expect(find.text('₹450'), findsOneWidget);
    expect(tester.getRect(find.byTooltip('Add transaction')).top,
        lessThan(tester.getRect(barPanel).top - 10));
    expect(tester.takeException(), isNull);
  });

  for (final (palette, brightness, size, textScale) in [
    (AppPalette.classic, Brightness.light, const Size(392, 800), 1.0),
    (AppPalette.oceanBlue, Brightness.dark, const Size(320, 640), 1.3),
  ]) {
    testWidgets(
        'Dashboard and tabs fit ${size.width} dp in ${palette.label} ${brightness.name}',
        (tester) async {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(MaterialApp(
        theme: palette.theme(brightness),
        builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              padding: const EdgeInsets.only(top: 24),
              textScaler: TextScaler.linear(textScale),
            ),
            child: child!),
        home: const HomeScreen(),
      ));
      await _waitFor(tester, find.text('Net this month'));
      expect(find.text('₹100'), findsOneWidget);
      final header = find.byType(AppBar);
      final appBar = tester.widget<AppBar>(header);
      final headerBounds = tester.getRect(header);
      expect(headerBounds.width, size.width);
      expect(headerBounds.height, 88);
      expect(tester.getSize(find.byWidget(appBar.flexibleSpace!)),
          headerBounds.size);
      expect(
          appBar.systemOverlayStyle?.statusBarIconBrightness, Brightness.light);
      expect(find.descendant(of: header, matching: find.text('Spend Tracker')),
          findsNothing);
      final decoration =
          (appBar.flexibleSpace as DecoratedBox).decoration as BoxDecoration;
      expect(decoration.borderRadius,
          const BorderRadius.vertical(bottom: Radius.circular(28)));
      final controls = [
        find.byTooltip('Account'),
        find.byTooltip('Previous month'),
        find.byTooltip('Next month'),
        find.byType(CloudStatusButton),
        find.byTooltip('Import and export'),
        find.byTooltip('More options'),
      ].map(tester.getCenter).toList();
      for (var i = 1; i < controls.length; i++) {
        expect(controls[i].dx, greaterThan(controls[i - 1].dx));
        expect(controls[i].dy, closeTo(controls.first.dy, .01));
      }
      expect(tester.getTopLeft(find.text('Net this month')).dy,
          greaterThan(headerBounds.bottom));
      final viewport = tester.getRect(find.byType(CustomScrollView));
      final navigation = tester.getRect(find.byTooltip('Add transaction'));
      expect(viewport.height, greaterThan(size.height / 2));
      expect(viewport.bottom, size.height);
      expect(navigation.top, lessThan(size.height));
      expect(
          tester.widget<Scaffold>(find.byType(Scaffold).first).extendBody,
          isTrue);
      expect(find.text('Upcoming Payments'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byTooltip('Hide summary amounts'));
      await tester.pump();
      expect(find.text('••••'), findsNWidgets(3));
      final dashboardScroll = find.descendant(
        of: find.byType(CustomScrollView),
        matching: find.byType(Scrollable),
      );
      await tester.scrollUntilVisible(find.text('Spending Breakdown'), 120,
          scrollable: dashboardScroll);
      expect(find.text('Spending Breakdown'), findsOneWidget);
      void expectCurvedHeader(String titleText) {
        final barFinder = find.byType(AppBar);
        final barWidget = tester.widget<AppBar>(barFinder);
        final barBounds = tester.getRect(barFinder);
        expect(barBounds.top, 0);
        expect(barBounds.width, size.width);
        expect(barBounds.height, 88);
        expect(
            tester.getSize(find.byWidget(barWidget.flexibleSpace!)),
            barBounds.size);
        expect(barWidget.systemOverlayStyle?.statusBarIconBrightness,
            Brightness.light);
        final barDecoration = (barWidget.flexibleSpace as DecoratedBox)
            .decoration as BoxDecoration;
        expect(barDecoration.borderRadius,
            const BorderRadius.vertical(bottom: Radius.circular(28)));
        expect(
            find.descendant(of: barFinder, matching: find.text(titleText)),
            findsOneWidget);
      }

      await tester.tap(find.text('Pay Later'));
      await _waitFor(tester, find.text('Future Payments'));
      expect(find.text('Accounts'), findsNothing);
      await tester.pumpAndSettle();
      expectCurvedHeader('Future Payments');
      await tester.tap(find.text('Reports').last);
      await _waitFor(tester, find.text('Average daily spending'));
      await tester.pumpAndSettle();
      expectCurvedHeader('Reports');
      await tester.tap(find.text('Settings').last);
      await tester.pumpAndSettle();
      expectCurvedHeader('Settings');
      await tester.tap(find.text('Home').last);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('Net this month'), -120,
          scrollable: dashboardScroll);
      expect(find.text('••••'), findsNWidgets(3));
      expect(tester.takeException(), isNull);
    });
  }

  test('resolveCategoryColors ranks red shades darkest to lightest', () {
    double contrast(Color a, Color b) {
      final la = a.computeLuminance();
      final lb = b.computeLuminance();
      return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
    }

    const categories = [
      'Test',
      'Supabase-auth',
      'Supabase-test',
      'Food',
      'Petrol',
    ];
    for (final palette in AppPalette.values) {
      for (final brightness in Brightness.values) {
        final scheme = palette.scheme(brightness);
        for (var count = 1; count <= categories.length; count++) {
          final slice = categories.take(count).toList();
          final resolved = resolveCategoryColors(scheme, slice);
          expect(resolved.values.toSet(), hasLength(count),
              reason: '${palette.label} ${brightness.name} count=$count');
          for (var i = 1; i < slice.length; i++) {
            expect(
              resolved[slice[i]]!.computeLuminance(),
              greaterThan(resolved[slice[i - 1]]!.computeLuminance()),
              reason: '${palette.label} ${brightness.name} rank $i',
            );
          }
        }
        final shades = categoryPalette(brightness);
        for (var i = 0; i < shades.length - 1; i++) {
          expect(
            contrast(shades[i], scheme.surface),
            greaterThanOrEqualTo(3.0),
            reason: '${palette.label} ${brightness.name} shade $i on surface',
          );
        }
      }
    }
  });

  testWidgets(
      'SpendingBreakdown fits center text inside ring and aligns distinct legend colors',
      (tester) async {
    for (final (width, textScale, totalAmount) in [
      (360.0, 1.0, 52.0),
      (320.0, 1.3, 125400.0),
    ]) {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = Size(width, 720);
      addTearDown(tester.view.reset);

      final breakdown = <CategorySpend>[
        (label: 'Test', categories: {'test'}, amount: totalAmount - 2),
        (label: 'Supabase-auth', categories: {'supabase-auth'}, amount: 1),
        (label: 'Supabase-test', categories: {'supabase-test'}, amount: 1),
      ];

      await tester.pumpWidget(MaterialApp(
        theme: AppPalette.classic.theme(Brightness.light),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(12),
            child: SpendingBreakdown(
              categories: breakdown,
              total: totalAmount,
              onCategory: (_) {},
              onReport: () {},
            ),
          ),
        ),
      ));

      final donut = find
          .ancestor(
            of: find.text('Total spent'),
            matching: find.byType(CustomPaint),
          )
          .first;
      final donutRect = tester.getRect(donut);
      final strokeWidth = (donutRect.width * 0.12).clamp(10.0, 15.0);
      final innerRadius = donutRect.width / 2 - strokeWidth - 1;
      final center = donutRect.center;

      for (final label in ['Total spent', dashboardMoney(totalAmount)]) {
        final rect = tester.getRect(find.text(label));
        for (final corner in [
          rect.topLeft,
          rect.topRight,
          rect.bottomLeft,
          rect.bottomRight,
        ]) {
          expect((corner - center).distance, lessThan(innerRadius),
              reason:
                  '$label corner $corner exceeded innerRadius $innerRadius at width $width');
        }
      }

      // Every legend dot must be a distinct shade from darkest (highest spend) to lightest.
      final dotColors = tester
          .widgetList<Icon>(find.byIcon(Icons.circle))
          .map((icon) => icon.color!)
          .toList();
      expect(dotColors, hasLength(3));
      expect(dotColors.toSet(), hasLength(3));
      expect(dotColors[0].computeLuminance(),
          lessThan(dotColors[1].computeLuminance()));
      expect(dotColors[1].computeLuminance(),
          lessThan(dotColors[2].computeLuminance()));

      // Legend amount aligns flush right inside the card instead of stopping mid-row.
      final panelRect = tester.getRect(find.byType(SpendingBreakdown));
      final firstAmount =
          tester.getRect(find.text(dashboardMoney(totalAmount - 2)).first);
      expect(panelRect.right - firstAmount.right, lessThan(26));
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets(
      'HomeScreen shows top 3 breakdown, full Reports breakdown, and theme tag colors',
      (tester) async {
    await DB.addManual(50, 'debit', 'Test');
    await DB.addManual(1, 'debit', 'Supabase-auth');
    await DB.addManual(1, 'debit', 'Supabase-test');

    await tester.binding.setSurfaceSize(const Size(392, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(MaterialApp(
      theme: AppPalette.classic.theme(Brightness.light),
      home: const HomeScreen(),
    ));
    await _waitFor(tester, find.text('Net this month'));

    final dashboardScroll = find.descendant(
      of: find.byType(CustomScrollView),
      matching: find.byType(Scrollable),
    );
    await tester.scrollUntilVisible(find.text('Spending Breakdown'), 120,
        scrollable: dashboardScroll);
    expect(find.text('Other'), findsOneWidget);

    final legendColors = tester
        .widgetList<Icon>(find.descendant(
          of: find.byType(SpendingBreakdown),
          matching: find.byIcon(Icons.circle),
        ))
        .map((icon) => icon.color!)
        .toList();
    // Home shows at most 3 breakdown items (top 2 + Other).
    expect(legendColors, hasLength(3));
    expect(legendColors.toSet(), hasLength(3));

    await tester.scrollUntilVisible(
        find.text('Supabase-test').last, 120,
        scrollable: dashboardScroll);
    await tester.pumpAndSettle();

    final scheme = AppPalette.classic.scheme(Brightness.light);
    final themeTagColors = {
      scheme.primary,
      scheme.tertiary,
      scheme.secondary,
      Color.lerp(scheme.primary, scheme.tertiary, .55)!,
    };
    for (final label in ['Test', 'Supabase-auth', 'Supabase-test']) {
      final row = find
          .ancestor(of: find.text(label), matching: find.byType(TransactionRow))
          .first;
      final icon = tester.widget<Icon>(
          find.descendant(of: row, matching: find.byIcon(Icons.label_rounded)));
      expect(themeTagColors.contains(icon.color), isTrue,
          reason: '$label tag icon should use the active theme palette');
    }

    final daySpent = tester.getRect(find.text('₹72 spent'));
    final firstRow = tester.getRect(find.byType(TransactionRow).first);
    expect((firstRow.right - daySpent.right).abs(), lessThan(20));

    // Scrolling to the end clears the last transaction above the bottom bar.
    final scrollView = tester.widget<CustomScrollView>(find.byType(CustomScrollView));
    final controller = scrollView.controller!;
    controller.jumpTo(controller.position.maxScrollExtent);
    await tester.pumpAndSettle();
    final lastRow = tester.getRect(find.byType(TransactionRow).last);
    final plusTop = tester.getRect(find.byTooltip('Add transaction')).top;
    expect(lastRow.bottom, lessThan(plusTop));

    // Reports shows every breakdown category (not capped at 3).
    await tester.tap(find.text('Reports').last);
    await _waitFor(tester, find.text('Average daily spending'));
    await tester.pumpAndSettle();
    for (final label in ['Test', 'Food', 'Supabase-auth', 'Supabase-test']) {
      expect(
          find.descendant(
            of: find.byType(SpendingBreakdown),
            matching: find.text(label),
          ),
          findsOneWidget);
    }

    expect(tester.takeException(), isNull);
  });
}
