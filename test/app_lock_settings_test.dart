import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spend_tracker/app_lock_service.dart';
import 'package:spend_tracker/settings_screen.dart';

void main() {
  testWidgets('turning off App Lock accepts only the existing PIN',
      (tester) async {
    SharedPreferences.setMockInitialValues({'app_lock_enabled': true});
    FlutterSecureStorage.setMockInitialValues({});
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('spend_tracker/security'),
      (_) async => true,
    );
    await tester.runAsync(() async {
      await AppLockService.init();
      await AppLockService.savePin('4182');
    });

    await tester.pumpWidget(MaterialApp(
      home: SettingsScreen(selectedMonth: DateTime(2026, 12)),
    ));

    final appLock = find.widgetWithText(SwitchListTile, 'App lock');
    await tester.tap(appLock);
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), '1234');
    await tester.tap(find.text('Turn off'));
    await tester.pumpAndSettle();
    expect(find.text('Incorrect PIN. Try again.'), findsOneWidget);
    expect(AppLockService.isEnabled, isTrue);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(appLock).value, isTrue);

    await tester.tap(appLock);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '4182');
    await tester.tap(find.text('Turn off'));
    await tester.pumpAndSettle();

    expect(tester.widget<SwitchListTile>(appLock).value, isFalse);
    expect(await AppLockService.verifyPin('4182'), isFalse);
  });
}
