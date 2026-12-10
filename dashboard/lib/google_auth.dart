import 'package:google_sign_in/google_sign_in.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Future<void>? _initialization;

Future<({String idToken, String accessToken})> studioGoogleCredentials() async {
  const webClientId = String.fromEnvironment('GOOGLE_WEB_CLIENT_ID');
  if (!RegExp(
    r'^[0-9]+-[A-Za-z0-9_-]+\.apps\.googleusercontent\.com$',
  ).hasMatch(webClientId)) {
    throw StateError(
      'Native Google sign-in needs GOOGLE_WEB_CLIENT_ID in the public Studio build configuration.',
    );
  }
  final google = GoogleSignIn.instance;
  await (_initialization ??= google.initialize(serverClientId: webClientId));
  final account = await google.authenticate();
  const scopes = ['email', 'profile'];
  final authorization =
      await account.authorizationClient.authorizationForScopes(scopes) ??
      await account.authorizationClient.authorizeScopes(scopes);
  final idToken = account.authentication.idToken;
  if (idToken == null || idToken.isEmpty) {
    throw StateError('Google did not return an identity. Try again.');
  }
  return (idToken: idToken, accessToken: authorization.accessToken);
}

String studioGoogleSignInMessage(Object error) {
  if (error is GoogleSignInException) {
    if (error.code == GoogleSignInExceptionCode.canceled ||
        error.code == GoogleSignInExceptionCode.clientConfigurationError ||
        error.code == GoogleSignInExceptionCode.providerConfigurationError) {
      return 'Google sign-in did not finish. If you selected an account, check that a Google Android OAuth client exists for com.curlymax.studio and this APK signing SHA-1, then try again.';
    }
    return 'Google sign-in failed. Check your connection and try again.';
  }
  if (error is AuthException) {
    return 'Google sign-in reached Supabase but was rejected. Check the Google provider Web client configuration in Supabase.';
  }
  if (error is StateError) return error.message.toString();
  return 'Google sign-in failed. Please try again.';
}
