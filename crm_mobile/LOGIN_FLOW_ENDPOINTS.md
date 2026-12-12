# Tickora CRM Mobile — Complete Login & Session Flow Endpoints

This document lists every endpoint, parameter, header, and WebView / browser step used by the Flutter mobile app across login, token refresh, privilege initialization, and logout.

---

## 1. Environment & OAuth Configuration

Defined in [`.env`](file:///d:/New%20CRM/tickora-crm-mobile-app/crm_mobile/.env) and [`api_constants.dart`](file:///d:/New%20CRM/tickora-crm-mobile-app/crm_mobile/lib/core/network/api_constants.dart):

| Key / Getter | Current Value |
| :--- | :--- |
| `BASE_URL` / `serverOrigin` | `https://qa.69-46-84-35.sslip.io` |
| `identityService` | `https://qa.69-46-84-35.sslip.io/api/crm/identity-service` |
| `notificationService` | `https://qa.69-46-84-35.sslip.io/api/crm/notification-service` |
| `leadService` | `https://qa.69-46-84-35.sslip.io/api/crm/lead-service` |
| `oauthClientId` (`OAUTH_CLIENT_ID`) | `tickora-crm-mobile` |
| `mobileRedirectUri` (`OAUTH_REDIRECT_URI`) | `com.tickora.crm://oauth/callback` |

Registered Android deep-link callbacks in [`AndroidManifest.xml`](file:///d:/New%20CRM/tickora-crm-mobile-app/crm_mobile/android/app/src/main/AndroidManifest.xml#L55-L72):
- `com.tickora.crm://oauth/callback` (active redirect URI)
- `com.tickora.app://oauth/callback`
- `https://qa.69-46-84-35.sslip.io/callback`

---

## 2. Primary Web Login Flow (OAuth 2.0 + PKCE)

Triggered when the user taps **"Sign In with Tickora"** on [`LoginScreen`](file:///d:/New%20CRM/tickora-crm-mobile-app/crm_mobile/lib/screens/auth/login_screen.dart#L232-L259) (`LoginOAuthInitiated` in [`LoginBloc`](file:///d:/New%20CRM/tickora-crm-mobile-app/crm_mobile/lib/blocs/login_bloc.dart#L49-L74) -> [`OAuthService.startAuthorizationFlow`](file:///d:/New%20CRM/tickora-crm-mobile-app/crm_mobile/lib/core/services/oauth_service.dart#L645-L761)).

```mermaid
sequenceDiagram
    participant App as Flutter App
    participant Web as In-App WebView / Browser
    participant Auth as Platform OAuth Server
    participant CRM as CRM Identity & Notification APIs

    App->>App: Generate PKCE code_verifier, code_challenge (S256), state
    App->>Web: Open /oauth2/authorize (in-app WebView on Android, browser fallback)
    Web->>Auth: User signs in on hosted web login page
    Auth-->>Web: 302 Redirect -> com.tickora.crm://oauth/callback?code=...&state=...
    Web-->>App: Intercept redirect URL (or AppLinks deep link)
    App->>App: Verify state & PKCE verifier
    App->>Auth: POST /oauth2/token (authorization_code + code_verifier)
    Auth-->>App: access_token, refresh_token, expires_in
    par Platform Validation
        App->>Auth: GET /api/v1/platform/me
        App->>Auth: GET /api/v1/platform/products/access
    end
    App->>CRM: GET /api/crm/identity-service/platform/session
    par Post-Login Init
        App->>CRM: GET /api/crm/identity-service/auth/privileges
        App->>CRM: POST /api/crm/notification-service/fcm/register
    end
    App->>App: Request runtime permissions & open HomeScreen
```

### Step-by-Step Endpoints & Details

#### Step 1 — PKCE Generation (Client-Side)
- Generates a 64-character `code_verifier`, computes SHA-256 `code_challenge` (`S256`), and generates a random `state`.
- Saves pending `codeVerifier` and `state` into `SecureTokenStorage` (`OAuthService._startAuthorizationFlow`).

#### Step 2 — Open Web Authorization Page
- **Method & URL:** `GET https://qa.69-46-84-35.sslip.io/oauth2/authorize`
- **Query Parameters** (`OAuthService.buildAuthorizationUrl`):
  - `client_id`: `tickora-crm-mobile`
  - `redirect_uri`: `com.tickora.crm://oauth/callback`
  - `response_type`: `code`
  - `code_challenge`: `<Base64URL(SHA256(code_verifier))>`
  - `code_challenge_method`: `S256`
  - `state`: `<random_state>`
  - `login_hint`: `<email>` *(optional, included only if provided)*
- **How the Web Page Opens:**
  - **Android (Primary):** Invokes MethodChannel `com.example.crm_mobile/call_recording` -> `openOAuthWebView` handled by [`OAuthWebViewManager.kt`](file:///d:/New%20CRM/tickora-crm-mobile-app/crm_mobile/android/app/src/main/kotlin/com/example/crm_mobile/OAuthWebViewManager.kt#L88-L368), rendering a fullscreen native `WebView` dialog inside the app.
  - **Fallback / Non-Android:** Uses `url_launcher` (`LaunchMode.inAppBrowserView`, falling back to `LaunchMode.externalApplication`) via [`OAuthService._launchSystemBrowser`](file:///d:/New%20CRM/tickora-crm-mobile-app/crm_mobile/lib/core/services/oauth_service.dart#L763-L801).

#### Step 3 — Web Callback Interception
- After web sign-in completes, the server redirects to:
  `com.tickora.crm://oauth/callback?code=<AUTHORIZATION_CODE>&state=<STATE>` *(or `?error=...`)*.
- Captured either by `OAuthWebViewManager`'s `WebViewClient` (`shouldOverrideUrlLoading` / `onPageStarted`) or by `AppLinks` (`uriLinkStream` / `getInitialLink`).
- [`OAuthService._processAuthorizationCallback`](file:///d:/New%20CRM/tickora-crm-mobile-app/crm_mobile/lib/core/services/oauth_service.dart#L859-L923) closes the WebView, deduplicates callbacks, and verifies that the returned `state` matches `savedState` before exchanging the code.

#### Step 4 — Authorization Code Token Exchange
- **Method & URL:** `POST https://qa.69-46-84-35.sslip.io/oauth2/token`
- **Headers:**
  - `Content-Type: application/x-www-form-urlencoded`
  - `Accept: application/json`
- **Form Body:**
  - `grant_type`: `authorization_code`
  - `client_id`: `tickora-crm-mobile`
  - `code`: `<AUTHORIZATION_CODE>`
  - `redirect_uri`: `com.tickora.crm://oauth/callback`
  - `code_verifier`: `<code_verifier>`
- **Action:** Persists `accessToken`, `refreshToken`, `expiresIn`, and `tokenType` in `SecureTokenStorage`.

#### Step 5 — Platform User Profile & Product Access (Parallel)

1. **Fetch Platform User** (`OAuthService.fetchCurrentUser`, 8s receive timeout):
   - **Method & URL:** `GET https://qa.69-46-84-35.sslip.io/api/v1/platform/me`
   - **Headers:** `Authorization: Bearer <accessToken>`, `Accept: application/json`
   - **Purpose:** Reads user ID, name, email, phone, roles, organization ID, and JWT/profile claims into `SharedPreferences` and `PrivilegeService`.

2. **Check CRM Product Access** (`OAuthService.verifyCrmProductAccess`, 8s receive timeout):
   - **Method & URL:** `GET https://qa.69-46-84-35.sslip.io/api/v1/platform/products/access`
   - **Headers:** `Authorization: Bearer <accessToken>`, `Accept: application/json`
   - **Purpose:** Verifies whether the `CRM` product is assigned/active/launchable for the signed-in user.

#### Step 6 — Initialize CRM Identity Session
- **Method & URL:** `GET https://qa.69-46-84-35.sslip.io/api/crm/identity-service/platform/session`
- **Headers:** `Authorization: Bearer <accessToken>`, `Accept: application/json`
- **Purpose:** Syncs CRM `userId`, `userName`, `userEmail`, `userRole`, `userPhone`, `organizationId`, and CRM permissions into `SharedPreferences` and `PrivilegeService`.

#### Step 7 — Post-Login CRM Privileges & FCM Registration (Parallel, 5s Timeout Each)

Triggered in [`LoginBloc._onLoginOAuthCallbackReceived`](file:///d:/New%20CRM/tickora-crm-mobile-app/crm_mobile/lib/blocs/login_bloc.dart#L88-L131) after clearing cached leads/dropdown metadata:

1. **Fetch Role Privileges** ([`PrivilegeService._fetchPrivilegesInternal`](file:///d:/New%20CRM/tickora-crm-mobile-app/crm_mobile/lib/core/services/privilege_service.dart#L311-L356)):
   - **Primary:** `GET https://qa.69-46-84-35.sslip.io/api/crm/identity-service/auth/privileges`
   - **Fallback 1:** `GET https://qa.69-46-84-35.sslip.io/api/crm/identity-service/auth/permissions`
   - **Fallback 2:** `GET https://qa.69-46-84-35.sslip.io/api/crm/identity-service/auth/profile`
   - **Headers (added by [`AuthInterceptor`](file:///d:/New%20CRM/tickora-crm-mobile-app/crm_mobile/lib/core/network/interceptors/auth_interceptor.dart#L202-L227)):** `Authorization: Bearer <accessToken>`, `X-Tenant-ID: <organizationId>`

2. **Register FCM Device Token** ([`FcmService._performTokenSend`](file:///d:/New%20CRM/tickora-crm-mobile-app/crm_mobile/lib/core/services/fcm_service.dart#L194-L265), stops at the first candidate returning `200`, `201`, or `success: true`):
   - `POST https://qa.69-46-84-35.sslip.io/api/crm/notification-service/fcm/register`
   - Sequential fallbacks if non-200:
     - `POST .../api/crm/notification-service/fcm/token`
     - `POST .../api/crm/notification-service/fcm/device-token`
     - `POST .../api/crm/notification-service/device-token`
     - `POST .../api/crm/notification-service/register`
     - `POST .../api/crm/identity-service/users/device-token`
     - `POST .../api/crm/identity-service/users/fcm-token`
     - `POST .../api/crm/identity-service/auth/device-token`
     - `POST .../api/crm/lead-service/device-token`
   - **Headers:** `Authorization: Bearer <accessToken>`, `Content-Type: application/json`
   - **JSON Body:** `{ "token": "<fcm>", "fcmToken": "<fcm>", "deviceToken": "<fcm>", "deviceType": "android", "platform": "ANDROID" }`

#### Step 8 — Permissions Prompt & Home Navigation
- [`LoginScreen`](file:///d:/New%20CRM/tickora-crm-mobile-app/crm_mobile/lib/screens/auth/login_screen.dart#L59-L79) resets `overlay_permission_prompted`, runs `CallRecordingService().requestPermissionsSequentially()`, and pushes `HomeScreen(isFromLogin: true)`.

---

## 3. Startup Session Check & Token Refresh

### App Startup ([`SplashScreen`](file:///d:/New%20CRM/tickora-crm-mobile-app/crm_mobile/lib/screens/splash_screen.dart#L101-L145))
- Reads `accessToken` and `refreshToken` from `SecureTokenStorage`.
- If the access token is valid, navigates directly to `HomeScreen`.
- If expired (with a 30s buffer when a refresh token exists), calls `OAuthService.refreshSessionOnStartup()` (6s timeout).
- Offline/transient refresh failures preserve existing credentials; permanent token rejection clears tokens and opens `LoginScreen(sessionExpired: true)`.

### Refresh Token Endpoint (`OAuthService._refreshToken`)
- **Method & URL:** `POST https://qa.69-46-84-35.sslip.io/oauth2/token`
- **Headers:**
  - `Content-Type: application/x-www-form-urlencoded`
  - `Accept: application/json`
- **Form Body:**
  - `grant_type`: `refresh_token`
  - `client_id`: `tickora-crm-mobile`
  - `refresh_token`: `<stored_refresh_token>`
- Automatically triggered by [`AuthInterceptor`](file:///d:/New%20CRM/tickora-crm-mobile-app/crm_mobile/lib/core/network/interceptors/auth_interceptor.dart#L153-L336) proactively before expired requests, on `401 Unauthorized` API retries, and on app resume / session expiry timers (`OAuthService.checkAndRefreshOrLogoutIfExpired`).

---

## 4. Logout Endpoint Flow

Triggered from `More` -> `Logout` (`MoreScreen._handleLogout` -> `LoginRepositoryImpl.logout` -> [`OAuthService._finishLogout`](file:///d:/New%20CRM/tickora-crm-mobile-app/crm_mobile/lib/core/services/oauth_service.dart#L1453-L1510)):

- **Method & URL:** `POST https://qa.69-46-84-35.sslip.io/api/platform/auth/session/logout`
- **Headers:**
  - `Authorization: Bearer <accessToken>`
  - `Accept: application/json`
- **Local Cleanup (runs even if logout API fails/times out at 5s):**
  - Clears `SecureTokenStorage` tokens & PKCE state
  - Removes session, tenant, and cached dropdown keys from `SharedPreferences` & `DropdownCacheHelper.clear()`
  - Clears `PrivilegeService` and `LeadsBloc` in-memory caches
  - Calls `FcmService.instance.deleteToken()`
  - Navigates back to `LoginScreen`

---

## 5. Other Auth Endpoints Present in Codebase

These methods exist in [`OAuthService`](file:///d:/New%20CRM/tickora-crm-mobile-app/crm_mobile/lib/core/services/oauth_service.dart#L152-L361) and [`LoginRepositoryImpl`](file:///d:/New%20CRM/tickora-crm-mobile-app/crm_mobile/lib/repositories/login_repository.dart#L47-L381) for in-app/legacy authentication & profile management:

| Flow / Purpose | Method & Endpoint | Source Location |
| :--- | :--- | :--- |
| Platform JSON Login (Step 1) | `POST /api/v1/auth/login` | [`OAuthService.loginWithPlatformOAuth`](file:///d:/New%20CRM/tickora-crm-mobile-app/crm_mobile/lib/core/services/oauth_service.dart#L172-L181) |
| Platform JSON Authorize (Step 2, no `response_type=code`) | `GET /oauth2/authorize` | [`OAuthService.loginWithPlatformOAuth`](file:///d:/New%20CRM/tickora-crm-mobile-app/crm_mobile/lib/core/services/oauth_service.dart#L226-L241) |
| Legacy CRM Password Login | `POST /api/crm/identity-service/auth/login` | [`LoginRepositoryImpl.login`](file:///d:/New%20CRM/tickora-crm-mobile-app/crm_mobile/lib/repositories/login_repository.dart#L48-L55) |
| Verify Email (Password Reset) | `POST /api/crm/identity-service/auth/verify-mail` | [`LoginRepositoryImpl.verifyMail`](file:///d:/New%20CRM/tickora-crm-mobile-app/crm_mobile/lib/repositories/login_repository.dart#L206-L210) |
| Reset Password | `POST /api/crm/identity-service/auth/reset-password` | [`LoginRepositoryImpl.resetPassword`](file:///d:/New%20CRM/tickora-crm-mobile-app/crm_mobile/lib/repositories/login_repository.dart#L227-L243) |
| Get Profile | `GET /api/crm/identity-service/auth/profile` | [`LoginRepositoryImpl.getProfile`](file:///d:/New%20CRM/tickora-crm-mobile-app/crm_mobile/lib/repositories/login_repository.dart#L314-L317) |
| Update Profile | `PUT /api/crm/identity-service/auth/profile` | [`LoginRepositoryImpl.updateProfile`](file:///d:/New%20CRM/tickora-crm-mobile-app/crm_mobile/lib/repositories/login_repository.dart#L358-L361) |
