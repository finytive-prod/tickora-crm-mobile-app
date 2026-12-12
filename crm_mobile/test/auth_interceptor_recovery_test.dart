import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:app_links/app_links.dart';
import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:crm_mobile/core/network/error_handler.dart';
import 'package:crm_mobile/core/network/interceptors/auth_interceptor.dart';
import 'package:crm_mobile/core/network/interceptors/logger_interceptor.dart';
import 'package:crm_mobile/core/network/network_log_manager.dart';
import 'package:crm_mobile/core/services/oauth_service.dart';
import 'package:logger/logger.dart';
import 'package:crm_mobile/core/services/secure_token_storage.dart';
import 'package:crm_mobile/injection/injection.dart';

class NoLinks extends Fake implements AppLinks {
  @override
  Stream<Uri> get uriLinkStream => const Stream.empty();
  @override
  Future<Uri?> getInitialLink() async => null;
}

class RecoveryOAuth extends OAuthService {
  RecoveryOAuth(this.storage, SharedPreferences prefs)
    : super(
        tokenStorage: storage,
        sharedPreferences: prefs,
        appLinks: NoLinks(),
      );
  final SecureTokenStorage storage;
  int refreshes = 0;
  int generation = 0;
  String? refreshedToken;
  @override
  int get sessionGeneration => generation;
  @override
  Future<String?> refreshToken() async {
    refreshes++;
    final token = refreshedToken;
    if (token != null) {
      await storage.saveTokens(
        accessToken: token,
        refreshToken: 'rotated',
        expiresIn: 3600,
      );
    }
    return token;
  }
}

class ResponseAdapter implements HttpClientAdapter {
  ResponseAdapter(this.respond);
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

ResponseBody response(int status) => ResponseBody.fromString(
  '{}',
  status,
  headers: {
    Headers.contentTypeHeader: [Headers.jsonContentType],
  },
);

String token(String name, String organization) {
  final header = base64Url.encode(utf8.encode('{"alg":"test"}'));
  final payload = base64Url.encode(
    utf8.encode(
      jsonEncode({
        'sub': name,
        'organizationId': organization,
        'exp':
            DateTime.now()
                .add(const Duration(hours: 1))
                .millisecondsSinceEpoch ~/
            1000,
      }),
    ),
  );
  return '$header.$payload.test-signature';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SecureTokenStorage storage;
  late SharedPreferences prefs;
  late RecoveryOAuth oauth;
  late Dio dio;
  late int expired;
  late int retries;
  late Future<ResponseBody> Function(RequestOptions) retry;
  final oldToken = token('staff', 'org-current');
  final freshToken = token('staff', 'org-current');
  // Distinct token strings model an actual rotated access token.
  final rotatedToken = '$freshToken-rotated';

  setUp(() async {
    await sl.reset();
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    sl.registerSingleton<SharedPreferences>(prefs);
    storage = SecureTokenStorage(sharedPreferences: prefs);
    await storage.saveTokens(
      accessToken: oldToken,
      refreshToken: 'refresh',
      expiresIn: 3600,
    );
    oauth = RecoveryOAuth(storage, prefs);
    expired = 0;
    retries = 0;
    retry = (_) async => response(200);
    dio = Dio(BaseOptions(baseUrl: 'https://test.invalid'));
    dio.interceptors.add(
      AuthInterceptor(
        storage,
        oauthService: oauth,
        onSessionExpired: () => expired++,
        retryClientFactory: (options) =>
            Dio(options)
              ..httpClientAdapter = ResponseAdapter((options) {
                retries++;
                return retry(options);
              }),
      ),
    );
  });
  tearDown(() async {
    dio.close(force: true);
    oauth.dispose();
    await sl.reset();
  });

  test(
    'late 401 reuses rotated access token without another refresh',
    () async {
      dio.httpClientAdapter = ResponseAdapter((options) async {
        expect(options.headers['Authorization'], 'Bearer $oldToken');
        await storage.saveTokens(
          accessToken: rotatedToken,
          refreshToken: 'rotated',
          expiresIn: 3600,
        );
        return response(401);
      });
      retry = (options) async {
        expect(options.headers['Authorization'], 'Bearer $rotatedToken');
        expect(options.headers['X-Tenant-ID'], 'org-current');
        return response(200);
      };
      expect((await dio.get('/calls/report')).statusCode, 200);
      expect(oauth.refreshes, 0);
      expect(retries, 1);
      expect(expired, 0);
    },
  );

  test(
    'token organization replaces a previous tenant header and preference',
    () async {
      await prefs.setString('organizationId', 'old-organization');
      dio.httpClientAdapter = ResponseAdapter((options) async {
        expect(options.headers['X-Tenant-ID'], 'org-current');
        return response(200);
      });
      await dio.get(
        '/calls/report',
        options: Options(headers: {'X-Tenant-ID': 'old-organization'}),
      );
      expect(prefs.getString('organizationId'), 'org-current');
    },
  );

  test(
    'late request from another login cannot refresh or clear the new session',
    () async {
      final other = token('another-staff', 'another-organization');
      dio.httpClientAdapter = ResponseAdapter((_) async {
        oauth.generation++;
        await storage.saveTokens(
          accessToken: other,
          refreshToken: 'other-refresh',
          expiresIn: 3600,
        );
        return response(401);
      });
      await expectLater(dio.get('/calls/report'), throwsA(isA<DioException>()));
      expect(oauth.refreshes, 0);
      expect(retries, 0);
      expect(expired, 0);
      expect(await storage.getAccessToken(), other);
    },
  );

  test(
    'temporary renewal failure preserves credentials and reports a retryable error',
    () async {
      dio.httpClientAdapter = ResponseAdapter((_) async => response(401));
      try {
        await dio.get('/calls/report');
        fail('request must fail until the server can renew the session');
      } on DioException catch (error) {
        final message = ErrorHandler.handle(error);
        expect(message.statusCode, 503);
        expect(message.message, contains('could not be renewed'));
      }
      expect(await storage.getRefreshToken(), 'refresh');
      expect(expired, 0);
    },
  );

  test(
    'confirmed 401 after one fresh-token retry expires only that session',
    () async {
      oauth.refreshedToken = rotatedToken;
      dio.httpClientAdapter = ResponseAdapter((_) async => response(401));
      retry = (_) async => response(401);
      await expectLater(dio.get('/calls/report'), throwsA(isA<DioException>()));
      expect(oauth.refreshes, 1);
      expect(retries, 1);
      expect(expired, 1);
      expect(await storage.getAccessToken(), isNull);
    },
  );

  test(
    'a new login during retry cannot be cleared by the old retry response',
    () async {
      final other = token('new-staff', 'new-organization');
      oauth.refreshedToken = rotatedToken;
      dio.httpClientAdapter = ResponseAdapter((_) async => response(401));
      retry = (_) async {
        oauth.generation++;
        await storage.saveTokens(
          accessToken: other,
          refreshToken: 'other-refresh',
          expiresIn: 3600,
        );
        return response(401);
      };
      await expectLater(dio.get('/calls/report'), throwsA(isA<DioException>()));
      expect(expired, 0);
      expect(await storage.getAccessToken(), other);
    },
  );

  test('permission denial does not refresh tokens or log out', () async {
    dio.httpClientAdapter = ResponseAdapter((_) async => response(403));
    await expectLater(dio.get('/calls/report'), throwsA(isA<DioException>()));
    expect(oauth.refreshes, 0);
    expect(expired, 0);
    expect(await storage.getAccessToken(), oldToken);
  });

  test('401 retry failure and session renewal failure update NetworkLogManager instead of leaving log Pending', () async {
    NetworkLogManager.instance.clearLogs();
    dio.interceptors.add(LoggerInterceptor(Logger()));

    // 1. Refresh fails -> 503 renewal error (UI treats as network issue)
    oauth.refreshedToken = null;
    dio.httpClientAdapter = ResponseAdapter((_) async => response(401));
    await expectLater(dio.get('/leads/renew-fail'), throwsA(isA<DioException>()));
    expect(NetworkLogManager.instance.logs.first.isPending, isFalse);
    expect(NetworkLogManager.instance.logs.first.isError, isTrue);

    // 2. Refresh succeeds -> retry fails with connectionError
    oauth.refreshedToken = rotatedToken;
    retry = (options) async {
      throw DioException(
        requestOptions: options,
        type: DioExceptionType.connectionError,
        message: 'Connection failed',
      );
    };
    await expectLater(dio.get('/leads/retry-net-err'), throwsA(isA<DioException>()));
    expect(NetworkLogManager.instance.logs.first.isPending, isFalse);
    expect(NetworkLogManager.instance.logs.first.isError, isTrue);

    // 3. Refresh succeeds -> retry returns 200
    retry = (_) async => response(200);
    final ok = await dio.get('/leads/retry-ok');
    expect(ok.statusCode, 200);
    expect(NetworkLogManager.instance.logs.first.isPending, isFalse);
    expect(NetworkLogManager.instance.logs.first.statusCode, 200);
  });
}
