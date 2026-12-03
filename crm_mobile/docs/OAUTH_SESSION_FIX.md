# Mobile OAuth callback and session recovery

## Release 1.3.1+32

The mobile request interceptor used to set `X-Tenant-ID` and then remove
`x-tenant-id`. Dio treats those names as the same header, so this removed the
tenant from authenticated requests. Normalize before setting the header. The
current access token supplies the tenant before cached preferences.

A late 401 for a previous access token now retries with the already renewed
token. It does not rotate the refresh token again. Responses from an older
login cannot clear a newer session. Temporary renewal failures preserve stored
credentials and report a retryable connection error.

Sign-in now opens a system browser tab, falling back to the external browser,
using `/oauth2/authorize`, the dedicated `tickora-crm-mobile` public PKCE client,
and `com.tickora.crm://oauth/callback`. Android and iOS already register this
scheme. The previous HTTPS web callback was not a verified Android App Link.
Returning without a callback restores the sign-in button after a short grace
period; an abandoned attempt also times out. Callback state validation and S256
PKCE remain required. The legacy native WebView path also handles page errors,
renderer failures, page-load timeouts, and activity destruction.

Register the mobile client on QA **before distributing the new app**. From the
updated `tickora-team` checkout on the server:

```sh
cd ~/tickora-team-qa
git pull --ff-only origin main
sudo python3 Tickora-Platform-Architecture/deployment/production/native/register-crm-mobile-oauth.py
sudo python3 Tickora-Platform-Architecture/deployment/production/native/register-crm-mobile-oauth.py --apply
```

The script adds the exact mobile callback with a small registration backup; it
does not restart services. Future authorization-service deployments bootstrap
the same client. Existing browser clients continue to work.

Build `crm_mobile/` from the mobile repository's `working_feature` branch with
the existing release signing configuration (`android/key.properties` and its
keystore). Run `flutter pub get`, `flutter test`, then
`flutter build apk --release`. Install the properly signed update over the
existing app. A debug-signed APK is for engineering verification only.

On affected phones verify browser sign-in, cancel/back then sign-in, background
and resume during sign-in, Calls Report, and a request after access-token renewal.
Do not extend access-token lifetimes to hide refresh failures.

The login callback previously validated stored state before deduplication. A
callback delivered again after successful login encountered cleared state and
emitted `Invalid or expired login session state`, potentially replacing the
successful login result. A mismatched old callback also cleared a newer attempt.

The callback entry point now serializes deliveries from native WebView and app
links, validates the exact configured redirect endpoint and matching saved state,
and deduplicates callbacks before reading consumed state. Stale or foreign
callbacks leave the current transaction intact. Callback fingerprints are bounded
and contain no plaintext authorization codes. Repeated sign-in taps reuse the
existing attempt instead of generating a different verifier.

The native Android dialog completes its pending call once on dismissal, including
programmatic cancellation. Full authorization and callback URLs are no longer
logged by the affected flow. PKCE and state validation remain required.

Refresh-token renewal reserves its shared in-flight operation before reading
storage. Concurrent requests therefore exchange a rotating refresh token once.
Temporary failures preserve the session; known permanent Platform errors require
a fresh sign-in. An old refresh cannot restore a session after logout or after a
new browser login starts.

## Verification

Use a Flutter SDK compatible with the project's Dart constraint, then run:

```sh
flutter pub get
flutter test test/oauth_callback_lifecycle_test.dart test/auth_interceptor_test.dart
dart analyze lib/core/services/oauth_service.dart test/oauth_callback_lifecycle_test.dart
```

Regression coverage includes duplicate/concurrent callback delivery, stale state,
foreign endpoints, five successive logins, repeated taps, concurrent refreshes,
temporary failures and logout during refresh.

Build and distribute a new signed mobile release through the existing release
process. A QA backend deployment cannot update already installed mobile binaries.
Device verification must cover sign-in, cancellation, browser/app backgrounding,
logout, and sign-in again on the affected Android phone.

The seven-day session policy is supplied by the Platform authorization service
(tickora-team commit `9d6ac91`), not by extending mobile access-token validity.
Deploy that backend change and start a fresh login session to receive the new
server-side expiry. Access tokens continue to be renewed automatically.
