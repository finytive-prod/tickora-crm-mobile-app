import 'dart:async';
import 'dart:convert';
import 'package:app_links/app_links.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:crm_mobile/core/services/oauth_service.dart';
import 'package:crm_mobile/core/services/secure_token_storage.dart';

class NoLogoutLinks extends Fake implements AppLinks {
  @override
  Stream<Uri> get uriLinkStream => const Stream.empty();
  @override
  Future<Uri?> getInitialLink() async => null;
}

class LogoutAdapter implements HttpClientAdapter {
  Completer<void>? logoutGate;
  Completer<void>? exchangeGate;
  final logoutStarted = Completer<void>();
  final exchangeStarted = Completer<void>();
  int logouts = 0;
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (options.path.contains('/logout')) {
      logouts++;
      if (!logoutStarted.isCompleted) logoutStarted.complete();
      if (logoutGate != null) await logoutGate!.future;
    } else if (options.path.contains('/oauth2/token')) {
      if (!exchangeStarted.isCompleted) exchangeStarted.complete();
      if (exchangeGate != null) await exchangeGate!.future;
      return ResponseBody.fromString(
        jsonEncode({
          'access_token': 'late-access',
          'refresh_token': 'late-refresh',
          'expires_in': 1800,
        }),
        200,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }
    return ResponseBody.fromString(
      '{}',
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.example.crm_mobile/call_recording');
  late SharedPreferences prefs;
  late SecureTokenStorage storage;
  late OAuthService oauth;
  late LogoutAdapter adapter;
  var launches = 0;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    storage = SecureTokenStorage(sharedPreferences: prefs);
    adapter = LogoutAdapter();
    launches = 0;
    oauth = OAuthService(
      tokenStorage: storage,
      sharedPreferences: prefs,
      appLinks: NoLogoutLinks(),
      dio: Dio()..httpClientAdapter = adapter,
      preferSystemBrowser: true,
      browserLauncher: (_) async {
        launches++;
        return true;
      },
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => true);
  });
  tearDown(() {
    oauth.dispose();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('new login waits for logout cleanup and keeps its verifier', () async {
    await storage.saveTokens(
      accessToken: 'old-access',
      refreshToken: 'old-refresh',
      expiresIn: 1800,
    );
    await storage.savePendingPkce(
      codeVerifier: 'old-verifier',
      state: 'old-state',
    );
    adapter.logoutGate = Completer<void>();
    final logout = oauth.logout();
    expect(identical(oauth.logout(), logout), isTrue);
    await adapter.logoutStarted.future;
    final login = oauth.startAuthorizationFlow();
    await Future<void>.delayed(Duration.zero);
    expect(launches, 0);
    expect(await storage.getPendingVerifier(), isNull);
    adapter.logoutGate!.complete();
    await logout;
    expect(await login, isTrue);
    expect(launches, 1);
    expect(adapter.logouts, 1);
    expect(await storage.getPendingVerifier(), isNotEmpty);
    expect(await storage.getPendingState(), isNot('old-state'));
    expect(await storage.getAccessToken(), isNull);
    await oauth.cancelAuthorizationFlow();
  });

  test('late authorization exchange cannot save tokens after logout', () async {
    adapter.exchangeGate = Completer<void>();
    final exchange = oauth.exchangeAuthorizationCode(
      code: 'code',
      codeVerifier: 'verifier',
    );
    final failed = expectLater(exchange, throwsA(anything));
    await adapter.exchangeStarted.future;
    await oauth.logout();
    adapter.exchangeGate!.complete();
    await failed;
    expect(await storage.getAccessToken(), isNull);
    expect(await storage.getRefreshToken(), isNull);
  });

  test(
    'clearing an old session does not delete a new pending authorization',
    () async {
      await storage.savePendingPkce(
        codeVerifier: 'new-verifier',
        state: 'new-state',
      );
      await storage.clearTokens();
      expect(await storage.getPendingVerifier(), 'new-verifier');
      expect(await storage.getPendingState(), 'new-state');
      await storage.clearPendingPkce();
      expect(await storage.getPendingVerifier(), isNull);
    },
  );

  test(
    'five logout and immediate login cycles retain independent PKCE state',
    () async {
      final states = <String>{};
      for (var index = 0; index < 5; index++) {
        await storage.saveTokens(
          accessToken: 'old-$index',
          refreshToken: 'refresh-$index',
          expiresIn: 1800,
        );
        final logout = oauth.logout();
        final login = oauth.startAuthorizationFlow();
        await logout;
        expect(await login, isTrue);
        states.add((await storage.getPendingState())!);
        expect(await storage.getPendingVerifier(), isNotEmpty);
        expect(await storage.getAccessToken(), isNull);
        await oauth.cancelAuthorizationFlow();
      }
      expect(states.length, 5);
      expect(launches, 5);
    },
  );
}
