import 'dart:async';

import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_lock_service.dart';
import 'app_theme.dart';
import 'db.dart';
import 'lock_screen.dart';
import 'splash_screen.dart';
import 'widget_sync.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  FlutterError.onError = (details) {
    debugPrint('DIAG_FLUTTER_ERR: ${details.exceptionAsString()}');
    debugPrint('${details.stack}');
  };
  final appearance = await AppearanceController.restore();
  await CurrencyDisplay.restore();
  final sizes = await AppearanceController.restoreSizes();
  runApp(MyApp(appearance: appearance, sizes: sizes));
}

class MyApp extends StatefulWidget {
  const MyApp(
      {super.key,
      this.appearance = defaultAppearance,
      this.sizes = defaultDisplaySizes});

  final AppAppearance appearance;
  final DisplaySizes sizes;

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  static const _startupStepTimeout = Duration(seconds: 15);
  final _navigatorKey = GlobalKey<NavigatorState>();
  late final _appearance =
      AppearanceController(widget.appearance, widget.sizes);
  late Future<void> _startup;
  AppAppearance? _widgetAppearance;
  Future<void> _widgetThemeUpdate = Future.value();

  @override
  void initState() {
    super.initState();
    _appearance.addListener(_updateWidgetTheme);
    _updateWidgetTheme();
    _startup = _initialize();
  }

  void _updateWidgetTheme() {
    final appearance = _appearance.value;
    if (appearance == _widgetAppearance) return;
    _widgetAppearance = appearance;
    _widgetThemeUpdate =
        _widgetThemeUpdate.then((_) => updateHomeWidgetAppearance(appearance));
    unawaited(_widgetThemeUpdate);
  }

  @override
  void dispose() {
    _appearance.dispose();
    super.dispose();
  }

  Future<void> _initialize() async {
    // Draw a Flutter frame before waiting for native plugin initialization.
    await WidgetsBinding.instance.endOfFrame;
    try {
      await Firebase.initializeApp().timeout(_startupStepTimeout);
      await FirebaseAppCheck.instance
          .activate(
            androidProvider: kDebugMode
                ? AndroidProvider.debug
                : AndroidProvider.playIntegrity,
          )
          .timeout(_startupStepTimeout);
      await AppLockService.init().timeout(_startupStepTimeout);
      // Wait for Firebase to emit the restored session before assigning a
      // legacy SQLite cache that predates account ownership.
      final restoredUser = await FirebaseAuth.instance
          .authStateChanges()
          .first
          .timeout(_startupStepTimeout);
      await DB
          .activateAccount(restoredUser?.uid, restoredSession: true)
          .timeout(_startupStepTimeout);
    } catch (error, stackTrace) {
      debugPrint('Spend Tracker startup failed: $error\n$stackTrace');
      rethrow;
    }
  }

  @override
  Widget build(BuildContext context) {
    return AppearanceScope(
      controller: _appearance,
      child: Builder(builder: _buildApp),
    );
  }

  Widget _buildApp(BuildContext context) {
    final controller = AppearanceScope.maybeOf(context)!;
    final appearance = controller.value;
    final fontFactor = controller.sizes.font.fontFactor;
    return FutureBuilder<void>(
      future: _startup,
      builder: (context, snapshot) {
        final finished = snapshot.connectionState == ConnectionState.done;
        final ready = finished && !snapshot.hasError;
        return MaterialApp(
          navigatorKey: _navigatorKey,
          title: 'Spend Tracker',
          debugShowCheckedModeBanner: false,
          theme: appearance.palette.theme(Brightness.light),
          darkTheme: appearance.palette.theme(Brightness.dark),
          themeMode: appearance.mode,
          builder: (context, child) {
            final media = MediaQuery.of(context);
            final content = child ?? const SizedBox.shrink();
            final scaled = MediaQuery(
              data: media.copyWith(
                  textScaler: AppTextScaler(media.textScaler, fontFactor)),
              child: ready
                  ? _AppLockGate(navigatorKey: _navigatorKey, child: content)
                  : content,
            );
            final design = Theme.of(context).extension<PaletteDesign>();
            return AnnotatedRegion<SystemUiOverlayStyle>(
              value: design?.systemBars ?? const SystemUiOverlayStyle(),
              child: scaled,
            );
          },
          home: ready
              ? const SplashScreen()
              : Scaffold(
                  body: SafeArea(
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (finished) ...[
                            const Text('Couldn’t start Spend Tracker'),
                            const SizedBox(height: 12),
                            FilledButton(
                              onPressed: () {
                                final startup = _initialize();
                                setState(() {
                                  _startup = startup;
                                });
                              },
                              child: const Text('Retry'),
                            ),
                          ] else ...[
                            const CircularProgressIndicator(),
                            const SizedBox(height: 16),
                            const Text('Starting Spend Tracker…'),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
        );
      },
    );
  }
}

class _AppLockGate extends StatefulWidget {
  const _AppLockGate({required this.navigatorKey, required this.child});

  final GlobalKey<NavigatorState> navigatorKey;
  final Widget child;

  @override
  State<_AppLockGate> createState() => _AppLockGateState();
}

class _AppLockGateState extends State<_AppLockGate>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      AppLockService.onAppPaused();
    } else if (state == AppLifecycleState.resumed) {
      if (FirebaseAuth.instance.currentUser != null) {
        AppLockService.onAppResumed();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: AppLockService.locked,
      builder: (context, locked, _) {
        final signedIn = FirebaseAuth.instance.currentUser != null;
        return Stack(
          children: [
            widget.child,
            if (locked && signedIn)
              Positioned.fill(
                // The lock overlay has its own Navigator alongside the app's.
                child: HeroControllerScope.none(
                  child: LockScreen(navigatorKey: widget.navigatorKey),
                ),
              ),
          ],
        );
      },
    );
  }
}
