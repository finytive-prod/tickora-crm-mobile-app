import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:crm_mobile/core/network/api_constants.dart';
import 'package:crm_mobile/core/network/api_exception.dart';
import 'package:crm_mobile/core/network/network_log_manager.dart';
import 'package:crm_mobile/core/services/secure_token_storage.dart';
import 'package:crm_mobile/core/services/oauth_service.dart';
import 'package:crm_mobile/injection/injection.dart';

class AuthInterceptor extends Interceptor {
  final SecureTokenStorage _tokenStorage;
  final Function() onSessionExpired;
  OAuthService? _oauthService;
  final Dio Function(BaseOptions) _retryClientFactory;

  AuthInterceptor(
    this._tokenStorage, {
    required this.onSessionExpired,
    OAuthService? oauthService,
    Dio Function(BaseOptions)? retryClientFactory,
  }) : _oauthService = oauthService,
       _retryClientFactory = retryClientFactory ?? ((options) => Dio(options));

  void setOAuthService(OAuthService oauthService) {
    _oauthService = oauthService;
  }

  /// Determines whether a string is a non-empty, non-null representation of a tenant/org ID.
  static bool isValidTenantId(String? id) {
    if (id == null) return false;
    final trimmed = id.trim();
    if (trimmed.isEmpty) return false;
    final lower = trimmed.toLowerCase();
    return lower != 'null' && lower != 'undefined' && lower != 'none' && lower != '{}';
  }

  /// Extracts tenant/organization ID from SharedPreferences if available.
  static String? getStoredTenantId() {
    if (!sl.isRegistered<SharedPreferences>()) return null;
    final prefs = sl<SharedPreferences>();
    for (final key in const [
      'organizationId',
      'tenantId',
      'tenant_id',
      'orgId',
      'organization_id',
      'org_id',
    ]) {
      final val = prefs.getString(key);
      if (isValidTenantId(val)) {
        return val!.trim();
      }
    }
    return null;
  }

  /// Extracts tenant/organization ID from JWT claims.
  static String? extractTenantIdFromToken(String? token) {
    if (token == null || token.isEmpty) return null;
    try {
      final parts = token.split('.');
      if (parts.length == 3) {
        final payload = parts[1];
        final normalized = base64Url.normalize(payload);
        final decoded = jsonDecode(utf8.decode(base64Url.decode(normalized)));
        if (decoded is Map) {
          // Check top-level claims
          for (final key in const [
            'organizationId',
            'orgId',
            'tenantId',
            'tenant_id',
            'organization_id',
            'org_id',
            'tenant',
            'tid',
            'currentOrgId',
          ]) {
            final val = decoded[key]?.toString();
            if (isValidTenantId(val)) {
              final trimmed = val!.trim();
              if (sl.isRegistered<SharedPreferences>()) {
                sl<SharedPreferences>().setString('organizationId', trimmed);
              }
              return trimmed;
            }
          }

          // Check nested claims (user_metadata, app_metadata, crm, etc.)
          for (final parentKey in const [
            'user',
            'user_metadata',
            'app_metadata',
            'crm',
            'attributes',
            'data',
          ]) {
            final nested = decoded[parentKey];
            if (nested is Map) {
              for (final key in const [
                'organizationId',
                'tenantId',
                'tenant_id',
                'orgId',
              ]) {
                final val = nested[key]?.toString();
                if (isValidTenantId(val)) {
                  final trimmed = val!.trim();
                  if (sl.isRegistered<SharedPreferences>()) {
                    sl<SharedPreferences>().setString('organizationId', trimmed);
                  }
                  return trimmed;
                }
              }
            }
          }
        }
      }
    } catch (_) {}
    return null;
  }

  /// Resolves the valid tenant ID either from storage or from token claims.
  static String? resolveTenantId(String? token) {
    return extractTenantIdFromToken(token) ?? getStoredTenantId();
  }

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) async {
    final path = options.path.toLowerCase();
    final isOAuthEndpoint = path.contains('/oauth2/') ||
        path.contains('/auth/login') ||
        path.contains('/auth/verify-mail') ||
        path.contains('/auth/reset-password');

    if (isOAuthEndpoint) {
      return super.onRequest(options, handler);
    }

    try {
      final generation = _oauthService?.sessionGeneration;
      if (generation != null) options.extra['authSessionGeneration'] = generation;
      String? token = await _tokenStorage.getAccessToken();

      final isLogoutRequest =
          options.extra['isLogout'] == true ||
          path.contains('/auth/logout') ||
          path.contains('/session/logout');
      if (token != null && token.isNotEmpty) {
        final isBackground = options.extra['isBackground'] == true;
        final isExpired = await _tokenStorage.isTokenExpired();
        if (!isLogoutRequest && isExpired && _oauthService != null) {
          final refreshToken = await _tokenStorage.getRefreshToken();
          // Attempt proactive refresh only if we have a refresh token.
          if (refreshToken != null && refreshToken.isNotEmpty) {
            try {
              final refreshed = await _oauthService!.refreshToken();
              if (refreshed != null && refreshed.isNotEmpty) {
                token = refreshed;
              } else if (!isBackground &&
                  generation == _oauthService?.sessionGeneration &&
                  await _tokenStorage.getAccessToken() == null) {
                onSessionExpired();
                return handler.reject(DioException(
                  requestOptions: options,
                  type: DioExceptionType.badResponse,
                  error: ApiException(
                    message: 'Session expired. Please log in again.',
                    statusCode: 401,
                  ),
                ));
              }
            } catch (e) {
              debugPrint('AuthInterceptor: Proactive refresh error, continuing with current token: $e');
            }
          } else if (!isBackground &&
              await _tokenStorage.isTokenExpired(buffer: Duration.zero)) {
            await _tokenStorage.clearTokens();
            if (generation == _oauthService?.sessionGeneration) {
              onSessionExpired();
            }
            return handler.reject(DioException(
              requestOptions: options,
              type: DioExceptionType.badResponse,
              error: ApiException(
                message: 'Session expired. Please log in again.',
                statusCode: 401,
              ),
            ));
          }
        }

        if (generation != _oauthService?.sessionGeneration) {
          return handler.reject(DioException(
            requestOptions: options,
            type: DioExceptionType.cancel,
            message: 'Session changed before request was sent.',
          ));
        }
        options.headers['Authorization'] = 'Bearer $token';

        // Check if existing tenant header is present and valid
        final existingTenantHeader = options.headers['X-Tenant-ID']?.toString() ??
            options.headers['x-tenant-id']?.toString();

        final tokenTenant = extractTenantIdFromToken(token);
        if (isValidTenantId(tokenTenant)) {
          options.headers.remove('x-tenant-id');
          options.headers['X-Tenant-ID'] = tokenTenant!.trim();
        } else if (isValidTenantId(existingTenantHeader)) {
          // Normalize to standard 'X-Tenant-ID'
          options.headers.remove('x-tenant-id');
          options.headers['X-Tenant-ID'] = existingTenantHeader!.trim();
        } else {
          // Resolve valid tenant ID from prefs or token claims
          final resolvedTenant = resolveTenantId(token);
          if (isValidTenantId(resolvedTenant)) {
            options.headers.remove('x-tenant-id');
            options.headers['X-Tenant-ID'] = resolvedTenant!.trim();
          } else {
            // Strip any invalid or 'null' tenant headers
            options.headers.remove('X-Tenant-ID');
            options.headers.remove('x-tenant-id');
          }
        }
      }
    } catch (e) {
      debugPrint('AuthInterceptor: onRequest token retrieval warning: $e');
    }

    super.onRequest(options, handler);
  }

  @override
  void onError(DioException err, ErrorInterceptorHandler handler) async {
    try {
      await _recoverRequest(err, handler);
    } catch (error) {
      // Dio cannot finish an async interceptor unless its handler is completed.
      // Storage or recovery failures must not leave the UI waiting forever.
      if (!handler.isCompleted) {
        handler.next(DioException(
          requestOptions: err.requestOptions,
          error: ApiException(
            message: 'Your session could not be renewed. Please try again.',
            statusCode: 503,
          ),
        ));
      }
    }
  }

  Future<void> _recoverRequest(
    DioException err,
    ErrorInterceptorHandler handler,
  ) async {
    final path = err.requestOptions.path.toLowerCase();
    final isAuthEndpoint = err.requestOptions.extra['isLogout'] == true ||
        path.contains('/oauth2/') ||
        path.contains('/auth/login') ||
        path.contains('/auth/logout') ||
        path.contains('/session/logout') ||
        path.contains('/auth/verify-mail') ||
        path.contains('/auth/reset-password') ||
        path.contains('/auth/privileges') ||
        path.contains('/auth/permissions');

    final isBackground = err.requestOptions.extra['isBackground'] == true;
    final is401 = err.response?.statusCode == 401;
    final isRetry = err.requestOptions.extra['isRetry'] == true;
    final requestGeneration = err.requestOptions.extra['authSessionGeneration'];
    bool sameSession() => requestGeneration == null ||
        requestGeneration == _oauthService?.sessionGeneration;

    if (!sameSession()) return super.onError(err, handler);

    // Never log out on background/non-critical probe requests
    if (isBackground) {
      return super.onError(err, handler);
    }

    if (is401 && !isAuthEndpoint && !isRetry && _oauthService != null) {
      err.requestOptions.extra['isRetry'] = true;

      final refreshToken = await _tokenStorage.getRefreshToken();
      final storedToken = await _tokenStorage.getAccessToken();
      final failedHeader = err.requestOptions.headers['Authorization']?.toString();
      final newerToken = storedToken != null && storedToken.isNotEmpty &&
          failedHeader != 'Bearer $storedToken' && !await _tokenStorage.isTokenExpired();
      if (newerToken || (refreshToken != null && refreshToken.isNotEmpty)) {
        String? newToken;
        try {
          // A late 401 for an older access token must not rotate refresh tokens again.
          newToken = newerToken ? storedToken : await _oauthService!.refreshToken();
        } catch (e) {
          debugPrint('AuthInterceptor: Retry refresh error: $e');
        }

        if (!sameSession()) return super.onError(err, handler);
        if (newToken != null && newToken.isNotEmpty) {
          // Update authorization header with refreshed token
          err.requestOptions.headers['Authorization'] = 'Bearer $newToken';

          // Ensure X-Tenant-ID header is present and valid
          final currentTenant = err.requestOptions.headers['X-Tenant-ID']?.toString();
          final tokenTenant = extractTenantIdFromToken(newToken);
          if (isValidTenantId(tokenTenant)) {
            err.requestOptions.headers.remove('x-tenant-id');
            err.requestOptions.headers['X-Tenant-ID'] = tokenTenant!.trim();
          } else if (!isValidTenantId(currentTenant)) {
            final validTenant = resolveTenantId(newToken);
            if (isValidTenantId(validTenant)) {
              err.requestOptions.headers.remove('x-tenant-id');
              err.requestOptions.headers['X-Tenant-ID'] = validTenant!.trim();
            }
          }

          // Build retry client with proper base URL and timeout configuration
          String reqBaseUrl = err.requestOptions.baseUrl;
          if (reqBaseUrl.isEmpty) {
            reqBaseUrl = dotenv.isInitialized
                ? (dotenv.env[ApiConstants.baseUrlEnvKey] ?? ApiUrl.rawBaseUrl)
                : ApiUrl.rawBaseUrl;
          }

          final retryDio = _retryClientFactory(
            BaseOptions(
              baseUrl: reqBaseUrl,
              connectTimeout: err.requestOptions.connectTimeout ??
                  const Duration(milliseconds: ApiConstants.connectTimeout),
              receiveTimeout: err.requestOptions.receiveTimeout ??
                  const Duration(milliseconds: ApiConstants.receiveTimeout),
              sendTimeout: err.requestOptions.sendTimeout ??
                  const Duration(milliseconds: ApiConstants.sendTimeout),
            ),
          );

          try {
            final response = await retryDio.fetch(err.requestOptions);
            NetworkLogManager.instance.logResponse(response);
            return handler.resolve(response);
          } on DioException catch (retryErr) {
            // Only if the retried request with a fresh token STILL gives 401 is session invalid
            if (retryErr.response?.statusCode == 401 && sameSession() &&
                await _tokenStorage.getAccessToken() == newToken) {
              debugPrint('AuthInterceptor: Retried request returned 401 even with fresh token; session invalid.');
              await _tokenStorage.clearTokens();
              onSessionExpired();
            }
            return handler.next(retryErr);
          } catch (retryOtherErr) {
            debugPrint('AuthInterceptor: Retry request non-dio error: $retryOtherErr');
            return handler.next(err);
          } finally {
            retryDio.close();
          }
        }

        if (sameSession()) {
          if (await _tokenStorage.getAccessToken() != null) {
            final renewErr = DioException(
              requestOptions: err.requestOptions,
              error: ApiException(
                message: 'Your session could not be renewed. Please check your connection and try again.',
                statusCode: 503,
              ),
            );
            return handler.next(renewErr);
          }
          // Permanent refresh failure already cleared tokens; ensure caller session expiry fires.
          onSessionExpired();
        }
      } else {
        // Server rejected this request with 401 and no refresh token is available to renew it.
        await _tokenStorage.clearTokens();
        if (sameSession()) {
          onSessionExpired();
        }
      }
    } else if (is401 && !isAuthEndpoint && !isRetry) {
      // Without OAuthService, expire the session if no newer valid token was rotated in.
      final storedToken = await _tokenStorage.getAccessToken();
      final failedHeader = err.requestOptions.headers['Authorization']?.toString();
      final hasNewerToken = storedToken != null &&
          storedToken.isNotEmpty &&
          failedHeader != 'Bearer $storedToken' &&
          !await _tokenStorage.isTokenExpired();
      if (!hasNewerToken) {
        await _tokenStorage.clearTokens();
        onSessionExpired();
      }
    }

    super.onError(err, handler);
  }
}
