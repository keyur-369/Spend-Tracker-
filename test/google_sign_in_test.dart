import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_sign_in_platform_interface/google_sign_in_platform_interface.dart';
import 'package:spend_tracker/firebase_session.dart';

class _GooglePicker extends GoogleSignInPlatform {
  GoogleSignInExceptionCode? failure;
  int initializeCount = 0;

  @override
  Future<void> init(InitParameters params) async {
    initializeCount++;
  }

  @override
  Stream<AuthenticationEvent>? get authenticationEvents => null;

  @override
  bool supportsAuthenticate() => true;

  @override
  Future<AuthenticationResults> authenticate(
      AuthenticateParameters params) async {
    final code = failure;
    if (code != null) throw GoogleSignInException(code: code);
    return const AuthenticationResults(
      user:
          GoogleSignInUserData(email: 'test@example.com', id: 'test-google-id'),
      authenticationTokens: AuthenticationTokenData(idToken: null),
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  final picker = _GooglePicker();
  setUpAll(() => GoogleSignInPlatform.instance = picker);

  Future<User?> signIn() => FirebaseSession.signInWithGoogle(
        confirmPassword: (_) async =>
            fail('The password prompt should not open.'),
      );

  test('Google sign-in cancellation allows retry without reinitializing',
      () async {
    picker.failure = GoogleSignInExceptionCode.canceled;
    expect(await signIn(), isNull);
    expect(await signIn(), isNull);
    expect(picker.initializeCount, 1);
  });

  test('an interrupted picker and an OAuth setup error remain distinct',
      () async {
    for (final entry in {
      GoogleSignInExceptionCode.interrupted: 'google-sign-in-interrupted',
      GoogleSignInExceptionCode.clientConfigurationError:
          'google-app-configuration',
    }.entries) {
      picker.failure = entry.key;
      await expectLater(
        signIn(),
        throwsA(isA<FirebaseAuthException>()
            .having((error) => error.code, 'code', entry.value)),
      );
    }
  });

  test('missing Google ID token fails before attempting Firebase sign-in',
      () async {
    picker.failure = null;
    await expectLater(
      signIn(),
      throwsA(isA<FirebaseAuthException>().having(
        (error) => error.code,
        'code',
        'google-invalid-credential',
      )),
    );
  });
}
