import 'package:flutter_test/flutter_test.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:curlymax_dashboard/google_auth.dart';

void main() {
  test('Google picker closure explains the Studio Android OAuth checks', () {
    final message = studioGoogleSignInMessage(
      const GoogleSignInException(code: GoogleSignInExceptionCode.canceled),
    );
    expect(message, contains('com.curlymax.studio'));
    expect(message, contains('SHA-1'));
    expect(message, isNot(contains('password')));
  });

  test('Supabase rejection is distinguished from Google picker failure', () {
    final message = studioGoogleSignInMessage(
      const AuthException('Invalid credentials'),
    );
    expect(message, contains('Supabase'));
    expect(message, isNot(contains('Invalid credentials')));
  });
}
