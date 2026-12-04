import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spend_tracker/home_guide.dart';
import 'package:spend_tracker/settings_screen.dart';

void main() {
  test('completion is remembered separately for each account', () async {
    SharedPreferences.setMockInitialValues({});

    expect(await HomeGuideProgress.hasSeen('first-account'), isFalse);
    await HomeGuideProgress.markSeen('first-account');
    expect(await HomeGuideProgress.hasSeen('first-account'), isTrue);
    expect(await HomeGuideProgress.hasSeen('second-account'), isFalse);
  });

  testWidgets('welcome tour covers dashboard actions and can finish',
      (tester) async {
    HomeGuideOutcome? outcome;
    final pdf = GlobalKey();
    final add = GlobalKey();

    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          appBar: AppBar(
            actions: [
              IconButton(
                key: pdf,
                icon: const Icon(Icons.picture_as_pdf_outlined),
                onPressed: () {},
              ),
            ],
          ),
          floatingActionButton: FloatingActionButton(
            key: add,
            child: const Icon(Icons.add),
            onPressed: () {},
          ),
          body: TextButton(
            onPressed: () async {
              outcome = await showHomeGuide(
                context,
                name: 'Test user',
                anchors: {
                  HomeGuideTarget.statement: pdf,
                  HomeGuideTarget.manual: add,
                },
              );
            },
            child: const Text('Open guide'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('Open guide'));
    await tester.pumpAndSettle();
    expect(find.text('Welcome, Test user'), findsOneWidget);
    await tester.tap(find.text('Start tour'));
    await tester.pumpAndSettle();

    final pdfTitle = find.text('Import a bank statement');
    expect(pdfTitle, findsOneWidget);
    expect(tester.getCenter(pdfTitle).dy,
        greaterThan(tester.getCenter(find.byKey(pdf)).dy));

    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
    expect(find.text('Paste a bank SMS'), findsOneWidget);

    await tester.tap(find.text('Back'));
    await tester.pumpAndSettle();
    expect(pdfTitle, findsOneWidget);

    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();

    final manualTitle = find.text('Add an entry manually');
    expect(manualTitle, findsOneWidget);
    expect(tester.getCenter(manualTitle).dy,
        lessThan(tester.getCenter(find.byKey(add)).dy));

    for (final title in [
      'Review your month',
      'Plan future payments',
      'Manage your account',
    ]) {
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      expect(find.text(title), findsOneWidget);
    }

    await tester.tap(find.text('Open Account'));
    await tester.pumpAndSettle();
    expect(outcome, HomeGuideOutcome.completed);
    expect(find.text('Skip tour'), findsNothing);
  });

  testWidgets('Settings guide highlights each setting and returns when done',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 540));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    HomeGuideOutcome? outcome;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async {
              outcome = await Navigator.of(context).push<HomeGuideOutcome>(
                MaterialPageRoute(
                  builder: (_) => SettingsScreen(
                    selectedMonth: DateTime(2026, 12),
                    guided: true,
                  ),
                ),
              );
            },
            child: const Text('Open guided Settings'),
          ),
        ),
      ),
    ));

    await tester.tap(find.text('Open guided Settings'));
    await tester.pumpAndSettle();
    expect(find.text('1 of 8'), findsOneWidget);
    expect(find.text('Skip tour'), findsOneWidget);
    for (final title in [
      'Auto-lock after',
      'Change PIN',
      'Allow screenshots',
      'Hide amounts on widgets',
      'Cloud sync',
      'Month report',
      'Replay the tour',
    ]) {
      final next = find.text('Next');
      await tester.ensureVisible(next);
      await tester.tap(next);
      await tester.pumpAndSettle();
      expect(find.text(title), findsWidgets);
    }
    expect(find.text('8 of 8'), findsOneWidget);
    await tester.ensureVisible(find.text('Done'));
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(outcome, HomeGuideOutcome.completed);
    expect(find.text('Open guided Settings'), findsOneWidget);
  });

  testWidgets('a new user can skip immediately and can reopen the guide',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 480));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    HomeGuideOutcome? outcome;
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: const TextScaler.linear(1.7)),
        child: child!,
      ),
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async => outcome = await showHomeGuide(context),
            child: const Text('Open guide'),
          ),
        ),
      ),
    ));

    for (var i = 0; i < 2; i++) {
      await tester.tap(find.text('Open guide'));
      await tester.pumpAndSettle();
      expect(find.text('Welcome to Spend Tracker'), findsOneWidget);
      await tester.ensureVisible(find.text('Skip tour'));
      await tester.tap(find.text('Skip tour'));
      await tester.pumpAndSettle();
      expect(outcome, HomeGuideOutcome.skipped);
      expect(find.text('Open guide'), findsOneWidget);
    }
  });
}
