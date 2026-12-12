import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:app_links/app_links.dart';
import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:crm_mobile/core/network/api_client.dart';
import 'package:crm_mobile/core/network/interceptors/auth_interceptor.dart';
import 'package:crm_mobile/core/services/oauth_service.dart';
import 'package:crm_mobile/core/services/secure_token_storage.dart';
import 'package:crm_mobile/injection/injection.dart';

class _NoLinks extends Fake implements AppLinks {
  @override
  Stream<Uri> get uriLinkStream => const Stream.empty();
  @override
  Future<Uri?> getInitialLink() async => null;
}

class _Adapter implements HttpClientAdapter {
  _Adapter(this.respond);
  final Future<ResponseBody> Function(RequestOptions) respond;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) => respond(options);

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonResponse(int status, [Map<String, dynamic> body = const {}]) =>
    ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );

class _PermanentFailureOAuth extends OAuthService {
  _PermanentFailureOAuth(this.storage, SharedPreferences prefs)
    : super(
        tokenStorage: storage,
        sharedPreferences: prefs,
        appLinks: _NoLinks(),
      );

  final SecureTokenStorage storage;

  @override
  Future<String?> refreshToken() async {
    await storage.clearTokens();
    return null;
  }
}

class _FakeLogoutApiClient extends Fake implements ApiClient {
  String? lastPostUrl;
  dynamic lastPostData;
  Options? lastPostOptions;

  @override
  Future<Response> post(
    String url, {
    dynamic data,
    Map<String, dynamic>? queryParameters,
    Options? options,
    CancelToken? cancelToken,
    ProgressCallback? onSendProgress,
    ProgressCallback? onReceiveProgress,
  }) async {
    lastPostUrl = url;
    lastPostData = data;
    lastPostOptions = options;
    return Response(
      requestOptions: RequestOptions(path: url),
      statusCode: 200,
      data: const {'statusCode': 200, 'success': true, 'message': 'Logout successful', 'data': null},
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SharedPreferences prefs;
  late SecureTokenStorage storage;
  OAuthService? oauth;
  Dio? apiDio;

  setUp(() async {
    await sl.reset();
    dotenv.loadFromString(
      envString:
          'BASE_URL=https://qa.69-46-84-35.sslip.io/\n'
          'OAUTH_CLIENT_ID=tickora-crm-mobile\n'
          'OAUTH_REDIRECT_URI=com.tickora.crm://oauth/callback\n',
    );
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    sl.registerSingleton<SharedPreferences>(prefs);
    storage = SecureTokenStorage(sharedPreferences: prefs);
  });

  tearDown(() async {
    apiDio?.close(force: true);
    apiDio = null;
    oauth?.dispose();
    oauth = null;
    await sl.reset();
  });

  group('Session token expiration automatic logout', () {
    test('detects permanent refresh failures across standard OAuth error payloads', () {
      final req = RequestOptions(path: '/oauth2/token');
      Response<dynamic> makeResp(int code, dynamic data) => Response(
        requestOptions: req,
        statusCode: code,
        data: data,
      );

      expect(
        OAuthService.isPermanentRefreshError(
          DioException(requestOptions: req, response: makeResp(401, {})),
        ),
        isTrue,
      );
      expect(
        OAuthService.isPermanentRefreshError(
          DioException(
            requestOptions: req,
            response: makeResp(400, {
              'error': 'invalid_request',
              'error_description': 'Refresh token expired',
            }),
          ),
        ),
        isTrue,
      );
      expect(
        OAuthService.isPermanentRefreshError(
          DioException(
            requestOptions: req,
            response: makeResp(400, {
              'errorCode': 'AUTH_400',
              'message': 'Token expired',
            }),
          ),
        ),
        isTrue,
      );
      expect(
        OAuthService.isPermanentRefreshError(
          DioException(
            requestOptions: req,
            response: makeResp(503, {'message': 'Upstream down'}),
          ),
        ),
        isFalse,
      );
      expect(
        OAuthService.isPermanentRefreshError(
          DioException(
            requestOptions: req,
            type: DioExceptionType.connectionTimeout,
          ),
        ),
        isFalse,
      );
    });

    test('401 without refresh token logs out even when local expiry clock has not elapsed', () async {
      await storage.saveTokens(
        accessToken: 'server-revoked-token',
        refreshToken: '',
        expiresIn: 3600,
      );
      var expiredCount = 0;
      oauth = OAuthService(
        tokenStorage: storage,
        sharedPreferences: prefs,
        appLinks: _NoLinks(),
      );
      apiDio = Dio(BaseOptions(baseUrl: 'https://test.invalid'));
      apiDio!.httpClientAdapter = _Adapter((_) async => _jsonResponse(401));
      apiDio!.interceptors.add(
        AuthInterceptor(
          storage,
          oauthService: oauth,
          onSessionExpired: () => expiredCount++,
        ),
      );

      await expectLater(apiDio!.get('/leads'), throwsA(isA<DioException>()));
      expect(expiredCount, 1);
      expect(await storage.getAccessToken(), isNull);
    });

    test('onRequest with strictly expired token and no refresh token logs out immediately', () async {
      final pastExp =
          DateTime.now().subtract(const Duration(minutes: 5)).millisecondsSinceEpoch;
      await prefs.setString('token', 'expired-token');
      await prefs.setString('oauth_access_token', 'expired-token');
      await prefs.setString('oauth_token_expires_at', pastExp.toString());

      var networkCalled = false;
      var expiredCount = 0;
      oauth = OAuthService(
        tokenStorage: storage,
        sharedPreferences: prefs,
        appLinks: _NoLinks(),
      );
      apiDio = Dio(BaseOptions(baseUrl: 'https://test.invalid'));
      apiDio!.httpClientAdapter = _Adapter((_) async {
        networkCalled = true;
        return _jsonResponse(200);
      });
      apiDio!.interceptors.add(
        AuthInterceptor(
          storage,
          oauthService: oauth,
          onSessionExpired: () => expiredCount++,
        ),
      );

      await expectLater(apiDio!.get('/leads'), throwsA(isA<DioException>()));
      expect(networkCalled, isFalse);
      expect(expiredCount, 1);
      expect(await storage.getAccessToken(), isNull);
    });

    test('401 calls onSessionExpired when refresh permanently clears session tokens', () async {
      await storage.saveTokens(
        accessToken: 'access-token',
        refreshToken: 'expired-refresh-token',
        expiresIn: 3600,
      );
      var expiredCount = 0;
      oauth = _PermanentFailureOAuth(storage, prefs);
      apiDio = Dio(BaseOptions(baseUrl: 'https://test.invalid'));
      apiDio!.httpClientAdapter = _Adapter((_) async => _jsonResponse(401));
      apiDio!.interceptors.add(
        AuthInterceptor(
          storage,
          oauthService: oauth,
          onSessionExpired: () => expiredCount++,
        ),
      );

      await expectLater(apiDio!.get('/leads'), throwsA(isA<DioException>()));
      expect(expiredCount, 1);
      expect(await storage.getAccessToken(), isNull);
    });

    test('active foreground session automatically logs out once token expires without refresh token', () async {
      final expiredCompleter = Completer<void>();
      var expiredCount = 0;
      oauth = OAuthService(
        tokenStorage: storage,
        sharedPreferences: prefs,
        appLinks: _NoLinks(),
        onSessionExpired: () {
          expiredCount++;
          if (!expiredCompleter.isCompleted) expiredCompleter.complete();
        },
      );

      final soonExp =
          DateTime.now().add(const Duration(milliseconds: 60)).millisecondsSinceEpoch;
      await prefs.setString('token', 'short-lived-token');
      await prefs.setString('oauth_access_token', 'short-lived-token');
      await prefs.setString('oauth_token_expires_at', soonExp.toString());

      await oauth!.startSessionMonitor();
      await expiredCompleter.future.timeout(const Duration(seconds: 2));

      expect(expiredCount, 1);
      expect(await storage.getAccessToken(), isNull);
    });

    test('active foreground session silently refreshes without logout when refresh token succeeds', () async {
      final refreshDio = Dio();
      refreshDio.httpClientAdapter = _Adapter((options) async {
        expect(options.path, contains('/oauth2/token'));
        return _jsonResponse(200, {
          'accessToken': 'renewed-access-token',
          'refreshToken': 'renewed-refresh-token',
          'tokenType': 'Bearer',
          'expiresIn': 3600,
        });
      });

      var expiredCount = 0;
      oauth = OAuthService(
        tokenStorage: storage,
        sharedPreferences: prefs,
        dio: refreshDio,
        appLinks: _NoLinks(),
        onSessionExpired: () => expiredCount++,
      );

      final soonExp =
          DateTime.now().add(const Duration(milliseconds: 50)).millisecondsSinceEpoch;
      await prefs.setString('token', 'expiring-token');
      await prefs.setString('oauth_access_token', 'expiring-token');
      await prefs.setString('oauth_refresh_token', 'valid-refresh');
      await prefs.setString('oauth_token_expires_at', soonExp.toString());

      await oauth!.startSessionMonitor();
      await Future<void>.delayed(const Duration(milliseconds: 220));

      expect(expiredCount, 0);
      expect(await storage.getAccessToken(), 'renewed-access-token');
      refreshDio.close(force: true);
    });

    test('app resume logs out when refresh token is permanently rejected and preserves credentials on outage', () async {
      final failDio = Dio();
      var returnPermanent = false;
      failDio.httpClientAdapter = _Adapter((_) async {
        if (returnPermanent) {
          return _jsonResponse(400, {
            'error': 'bad_request',
            'error_description': 'Refresh token has expired',
          });
        }
        return _jsonResponse(503, {'message': 'Temporarily unavailable'});
      });

      final expiredCompleter = Completer<void>();
      var expiredCount = 0;
      oauth = OAuthService(
        tokenStorage: storage,
        sharedPreferences: prefs,
        dio: failDio,
        appLinks: _NoLinks(),
        onSessionExpired: () {
          expiredCount++;
          if (!expiredCompleter.isCompleted) expiredCompleter.complete();
        },
      );

      await prefs.setString('token', 'valid-token');
      await prefs.setString('oauth_access_token', 'valid-token');
      await prefs.setString('oauth_refresh_token', 'refresh-token');
      final pastExp =
          DateTime.now().subtract(const Duration(minutes: 2)).millisecondsSinceEpoch;
      await prefs.setString('oauth_token_expires_at', pastExp.toString());
      await oauth!.startSessionMonitor();

      // Offline / 5xx check while expired should keep credentials intact.
      returnPermanent = false;
      final okDuringOutage = await oauth!.checkAndRefreshOrLogoutIfExpired();
      expect(okDuringOutage, isTrue);
      expect(expiredCount, 0);
      expect(await storage.getAccessToken(), 'valid-token');

      // Resuming when server confirms refresh token expired triggers automatic logout.
      returnPermanent = true;
      oauth!.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await expiredCompleter.future.timeout(const Duration(seconds: 2));
      expect(expiredCount, 1);
      expect(await storage.getAccessToken(), isNull);
      failDio.close(force: true);
    });

    test('logout posts to platform session logout with Bearer token and empty body', () async {
      RequestOptions? captured;
      final logoutDio = Dio();
      logoutDio.httpClientAdapter = _Adapter((options) async {
        captured = options;
        return _jsonResponse(200, {'signedOut': true});
      });

      oauth = OAuthService(
        tokenStorage: storage,
        sharedPreferences: prefs,
        dio: logoutDio,
        appLinks: _NoLinks(),
      );
      await storage.saveTokens(
        accessToken: 'acc-logout-123',
        refreshToken: 'ref-logout-123',
        expiresIn: 3600,
      );

      await oauth!.logout();

      expect(captured, isNotNull);
      expect(captured!.method, 'POST');
      expect(captured!.uri.path, '/api/platform/auth/session/logout');
      expect(captured!.headers['Authorization'], 'Bearer acc-logout-123');
      expect(captured!.data, isNull);
      expect(captured!.queryParameters, isEmpty);
      expect(await storage.getAccessToken(), isNull);
      logoutDio.close(force: true);
    });

    test('logout routes through registered ApiClient when using default Dio', () async {
      final apiClient = _FakeLogoutApiClient();
      sl.registerSingleton<ApiClient>(apiClient);

      oauth = OAuthService(
        tokenStorage: storage,
        sharedPreferences: prefs,
        appLinks: _NoLinks(),
      );
      await storage.saveTokens(
        accessToken: 'acc-client-123',
        refreshToken: 'ref-client-123',
        expiresIn: 3600,
      );

      await oauth!.logout();

      expect(
        apiClient.lastPostUrl,
        'https://qa.69-46-84-35.sslip.io/api/platform/auth/session/logout',
      );
      expect(apiClient.lastPostData, isNull);
      expect(apiClient.lastPostOptions?.headers?['Authorization'], 'Bearer acc-client-123');
      expect(apiClient.lastPostOptions?.extra?['isLogout'], isTrue);
      expect(await storage.getAccessToken(), isNull);
    });

    test('AuthInterceptor forwards /api/platform/auth/session/logout even when local token clock is expired', () async {
      var expiredCount = 0;
      RequestOptions? sentOptions;
      final dio = Dio();
      dio.httpClientAdapter = _Adapter((options) async {
        sentOptions = options;
        return _jsonResponse(200, {'success': true});
      });
      apiDio = dio;

      oauth = OAuthService(
        tokenStorage: storage,
        sharedPreferences: prefs,
        appLinks: _NoLinks(),
      );
      dio.interceptors.add(
        AuthInterceptor(
          storage,
          onSessionExpired: () => expiredCount++,
          oauthService: oauth,
        ),
      );

      final pastExp =
          DateTime.now().subtract(const Duration(minutes: 5)).millisecondsSinceEpoch;
      await prefs.setString('token', 'expired-logout-jwt');
      await prefs.setString('oauth_access_token', 'expired-logout-jwt');
      await prefs.setString('oauth_token_expires_at', pastExp.toString());

      final response = await dio.post(
        'https://qa.69-46-84-35.sslip.io/api/platform/auth/session/logout',
        options: Options(extra: const {'isLogout': true}),
      );

      expect(response.statusCode, 200);
      expect(expiredCount, 0);
      expect(sentOptions?.headers['Authorization'], 'Bearer expired-logout-jwt');
    });
  });
}
