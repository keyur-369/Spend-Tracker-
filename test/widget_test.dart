import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:spend_tracker/main.dart';

void main() {
  testWidgets('Startup shows Retry if Firebase does not respond',
      (tester) async {
    const initializeCore = BasicMessageChannel<Object?>(
      'dev.flutter.pigeon.firebase_core_platform_interface.'
      'FirebaseCoreHostApi.initializeCore',
      StandardMessageCodec(),
    );
    final firstResponse = Completer<Object?>();
    const failure = ['unavailable', 'Firebase unavailable', null];
    var attempts = 0;
    tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler(
      initializeCore,
      (_) async {
        attempts++;
        if (attempts == 1) return await firstResponse.future;
        return failure;
      },
    );

    await tester.pumpWidget(const MyApp());
    expect(find.text('Starting Spend Tracker…'), findsOneWidget);

    await tester.pump(const Duration(seconds: 14));
    expect(find.text('Starting Spend Tracker…'), findsOneWidget);

    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(find.text('Couldn’t start Spend Tracker'), findsOneWidget);
    expect(attempts, 1);

    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(attempts, 2);
    expect(find.text('Retry'), findsOneWidget);

    firstResponse.complete(failure);
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
