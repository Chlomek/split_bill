import 'package:google_sign_in/google_sign_in.dart';

import '../config/env.dart';
import 'backend_api.dart';

/// The two tokens Supabase needs from a Google sign-in.
class GoogleTokens {
  final String idToken;
  final String accessToken;

  const GoogleTokens({required this.idToken, required this.accessToken});
}

/// Asks the person to pick a Google account.
abstract class GoogleAuth {
  /// Throws [AuthCancelled] when the dialog is closed.
  Future<GoogleTokens> signIn();
}

/// [GoogleAuth] on the `google_sign_in` plugin (Android). Needs
/// `GOOGLE_WEB_CLIENT_ID` in app.env, and an Android OAuth client for the
/// app's signing key in Google Cloud.
class GoogleSignInAuth implements GoogleAuth {
  static const _scopes = ['email', 'profile'];
  static Future<void>? _initialised;

  Future<void> _init() => _initialised ??= GoogleSignIn.instance.initialize(
    serverClientId: Env.googleWebClientId,
  );

  @override
  Future<GoogleTokens> signIn() async {
    await _init();
    try {
      final account = await GoogleSignIn.instance.authenticate();
      final idToken = account.authentication.idToken;
      final authorization =
          await account.authorizationClient.authorizationForScopes(_scopes) ??
          await account.authorizationClient.authorizeScopes(_scopes);
      if (idToken == null) {
        throw BackendRejected('google', 'no id token');
      }
      return GoogleTokens(
        idToken: idToken,
        accessToken: authorization.accessToken,
      );
    } on GoogleSignInException catch (e) {
      if (e.code == GoogleSignInExceptionCode.canceled ||
          e.code == GoogleSignInExceptionCode.interrupted) {
        throw AuthCancelled();
      }
      throw BackendRejected('google', e.description ?? e.code.name);
    }
  }
}
