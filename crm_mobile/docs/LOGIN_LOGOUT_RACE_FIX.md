# CRM login and logout lifecycle fix

Based on `working_feature` at `133d286`. Local branch: `fix/login-logout-lifecycle`.

## Cause

The More screen navigated to LoginScreen before starting background logout.
LoginScreen immediately started a new authorization request. The previous
logout subsequently cleared secure tokens, pending PKCE keys, and all shared
preferences, deleting the new verifier and state. The resulting error depended
on which asynchronous operation finished first.

The default OAuth service also selected a browser tab, which displays the
authorization host in its toolbar. LoginScreen opened it without a button tap.
The same failure appeared both inline and in a snackbar.

## Changes

- Finish logout and notification cleanup before presenting the login screen.
- Start login only after the user taps Sign In.
- Prefer the existing native sign-in view on Android. Keep browser fallback for
  native view failures; that fallback still displays the browser toolbar. Other
  platforms retain the browser sign-in flow.
- Coalesce logout requests and wait for pending logout before starting login.
- Separate session-token deletion from pending authorization cleanup.
- Serialize OAuth session writes and cleanup, and reject stale token/profile
  results after logout or cancellation.
- Complete authenticated product logout before revoking the platform session.
- Remove broad preferences clearing and redundant cleanup after platform logout.
- Await cancellation in LoginBloc and suppress cancelled completion events.
- Display sign-in errors once.

## Validation

Use Flutter 3.41.9 / Dart 3.11.5 (the app requires Dart ^3.11.5):

```sh
flutter pub get
flutter test --no-pub test/oauth_pkce_login_test.dart test/oauth_callback_lifecycle_test.dart test/oauth_browser_recovery_test.dart test/auth_interceptor_test.dart test/auth_interceptor_recovery_test.dart test/oauth_logout_race_test.dart test/login_screen_start_test.dart
dart analyze lib/core/services/oauth_service.dart lib/core/services/secure_token_storage.dart lib/blocs/login_bloc.dart lib/repositories/login_repository.dart lib/screens/auth/login_screen.dart lib/screens/more/more_screen.dart test/oauth_logout_race_test.dart test/login_screen_start_test.dart test/oauth_browser_recovery_test.dart
```

Coverage includes repeated logout/login, logout during token exchange or refresh,
duplicate and stale callbacks, browser fallback, cancellation, and the login
screen waiting for a button tap. Tests use mocked platform channels and HTTP;
they do not replace verification on a physical Android device.

On Windows, the SDK path must not contain spaces when running Dart native hooks.
The Windows short path can be used for an existing SDK. Desktop plugin setup may
require Developer Mode for symlinks; it is not enabled by this change.

## Release verification

Build and distribute a new signed mobile release through the existing release
process. Backend or web deployment cannot update installed mobile binaries.
Verify on the affected Android phone: first launch, explicit Sign In, wrong
password and retry, Back/cancel, background/resume, five logout/login cycles,
offline logout, and browser fallback. Confirm the platform session is revoked
when online and the account/tenant changes correctly between logins.

Companion web changes are in the platform workspace's CRM Angular app. They
protect pending PKCE against late unauthorized responses and expired-session
restoration, coalesce login/callback/logout, reject stale identity responses,
use platform logout from the confirmation page, and handle empty privilege
responses without failing an otherwise valid sign-in. Deploy that web build
separately. No server or remote repository has been updated by this local fix.
