import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:crm_mobile/core/services/oauth_service.dart';
import 'package:crm_mobile/core/services/secure_token_storage.dart';
import 'package:crm_mobile/core/network/api_constants.dart';
import 'package:crm_mobile/models/user.dart';

class BrowserLinks extends Fake implements AppLinks {
  @override
  Stream<Uri> get uriLinkStream => const Stream.empty();
  @override
  Future<Uri?> getInitialLink() async => null;
}

class SuccessfulBrowserOAuth extends OAuthService {
  SuccessfulBrowserOAuth(SecureTokenStorage storage, SharedPreferences prefs)
    : super(
        tokenStorage: storage,
        sharedPreferences: prefs,
        appLinks: BrowserLinks(),
        preferSystemBrowser: true,
        browserLauncher: (_) async => true,
        browserReturnGrace: const Duration(milliseconds: 30),
      );
  @override
  Future<User> exchangeAuthorizationCode({
    required String code,
    required String codeVerifier,
  }) async => const User(
    accessToken: 'access',
    expiresIn: 1800,
    tokenType: 'Bearer',
    userId: 'staff',
    userName: 'Staff',
    role: 'STAFF',
    privileges: [],
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.example.crm_mobile/call_recording');
  late SharedPreferences prefs;
  late SecureTokenStorage storage;
  OAuthService? service;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    storage = SecureTokenStorage(sharedPreferences: prefs);
  });
  tearDown(() {
    service?.dispose();
    service = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test(
    'explicit browser sign-in uses PKCE with the native app callback',
    () async {
      Uri? opened;
      var nativeOpens = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'openOAuthWebView') nativeOpens++;
            return true;
          });
      service = OAuthService(
        tokenStorage: storage,
        sharedPreferences: prefs,
        appLinks: BrowserLinks(),
        preferSystemBrowser: true,
        browserLauncher: (uri) async {
          opened = uri;
          return true;
        },
      );
      expect(await service!.startAuthorizationFlow(), isTrue);
      expect(nativeOpens, 0);
      expect(opened!.path, '/oauth2/authorize');
      expect(opened!.queryParameters['client_id'], 'tickora-crm-mobile');
      expect(
        opened!.queryParameters['redirect_uri'],
        'com.tickora.crm://oauth/callback',
      );
      expect(opened!.queryParameters['code_challenge_method'], 'S256');
      await service!.cancelAuthorizationFlow();
    },
  );

  test(
    'returning from a dismissed browser restores sign-in without tapping Cancel',
    () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (_) async => true);
      service = OAuthService(
        tokenStorage: storage,
        sharedPreferences: prefs,
        appLinks: BrowserLinks(),
        preferSystemBrowser: true,
        browserLauncher: (_) async => true,
        browserReturnGrace: const Duration(milliseconds: 20),
      );
      expect(await service!.startAuthorizationFlow(), isTrue);
      final returned = service!.callbackStream.first;
      service!.didChangeAppLifecycleState(AppLifecycleState.inactive);
      service!.didChangeAppLifecycleState(AppLifecycleState.resumed);
      expect((await returned).isCancelled, isTrue);
      expect(await storage.getPendingState(), isNull);
      expect(await service!.startAuthorizationFlow(), isTrue);
      await service!.cancelAuthorizationFlow();
    },
  );

  test('Android sign-in uses the native view before any browser fallback', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final opened = Completer<void>();
    final browser = Completer<String?>();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'openOAuthWebView') {
            opened.complete();
            return browser.future;
          }
          if (call.method == 'closeOAuthWebView' && !browser.isCompleted) browser.complete(null);
          return true;
        });
    service = OAuthService(tokenStorage: storage, sharedPreferences: prefs, appLinks: BrowserLinks());
    final flow = service!.startAuthorizationFlow();
    await opened.future;
    expect(await storage.getPendingVerifier(), isNotEmpty);
    await service!.cancelAuthorizationFlow();
    await flow;
  });

  test(
    'valid callback on browser return wins over cancellation recovery',
    () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (_) async => true);
      service = SuccessfulBrowserOAuth(storage, prefs);
      await service!.startAuthorizationFlow();
      final state = await storage.getPendingState();
      final result = service!.callbackStream.first;
      service!.didChangeAppLifecycleState(AppLifecycleState.paused);
      service!.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await service!.handleAuthorizationCallback(
        Uri.parse(
          ApiUrl.mobileRedirectUri,
        ).replace(queryParameters: {'code': 'test-code', 'state': state!}),
      );
      expect((await result).isSuccess, isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(await storage.getPendingState(), isNull);
    },
  );

  test(
    'native page-load failure automatically falls back with the same PKCE attempt',
    () async {
      Uri? launched;
      String? nativeState;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'openOAuthWebView') {
              nativeState = Uri.parse(
                (call.arguments as Map)['url'] as String,
              ).queryParameters['state'];
              throw PlatformException(code: 'AUTH_PAGE_LOAD_FAILED');
            }
            return true;
          });
      service = OAuthService(
        tokenStorage: storage,
        sharedPreferences: prefs,
        appLinks: BrowserLinks(),
        preferSystemBrowser: false,
        browserLauncher: (uri) async {
          launched = uri;
          return true;
        },
      );
      expect(await service!.startAuthorizationFlow(), isTrue);
      expect(launched, isNotNull);
      expect(launched!.queryParameters['state'], nativeState);
      expect(await storage.getPendingState(), nativeState);
      expect(await storage.getPendingVerifier(), isNotEmpty);
      await service!.cancelAuthorizationFlow();
    },
  );

  test(
    'a failed fallback clears its pending login and a second launch can succeed',
    () async {
      var launches = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'openOAuthWebView') {
              throw PlatformException(code: 'AUTH_BROWSER_UNAVAILABLE');
            }
            return true;
          });
      service = OAuthService(
        tokenStorage: storage,
        sharedPreferences: prefs,
        appLinks: BrowserLinks(),
        preferSystemBrowser: false,
        browserLauncher: (_) async => ++launches > 1,
      );
      expect(await service!.startAuthorizationFlow(), isFalse);
      expect(await storage.getPendingState(), isNull);
      expect(await service!.startAuthorizationFlow(), isTrue);
      expect(await storage.getPendingState(), isNotEmpty);
      await service!.cancelAuthorizationFlow();
    },
  );

  test(
    'uncompleted browser flow times out, clears state, and allows another attempt',
    () async {
      Completer<String?>? pending;
      var nativeLaunches = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'openOAuthWebView') {
              nativeLaunches++;
              pending = Completer<String?>();
              return pending!.future;
            }
            if (call.method == 'closeOAuthWebView') {
              if (pending != null && !pending!.isCompleted) {
                pending!.complete(null);
              }
            }
            return true;
          });
      service = OAuthService(
        tokenStorage: storage,
        sharedPreferences: prefs,
        appLinks: BrowserLinks(),
        preferSystemBrowser: false,
        authorizationTimeout: const Duration(milliseconds: 60),
      );
      final timedOut = service!.callbackStream.first;
      final first = service!.startAuthorizationFlow();
      final event = await timedOut;
      expect(event.isSuccess, isFalse);
      expect(event.errorMessage, contains('timed out'));
      await first;
      expect(await storage.getPendingState(), isNull);
      final second = service!.startAuthorizationFlow();
      while (nativeLaunches < 2) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      await service!.cancelAuthorizationFlow();
      await second;
      expect(nativeLaunches, 2);
    },
  );
}
