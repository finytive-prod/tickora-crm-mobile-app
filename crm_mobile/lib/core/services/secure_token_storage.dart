import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

class SecureTokenStorage {
  static const String _keyAccessToken = 'oauth_access_token';
  static const String _keyRefreshToken = 'oauth_refresh_token';
  static const String _keyTokenType = 'oauth_token_type';
  static const String _keyTokenExpiresAt = 'oauth_token_expires_at';
  static const String _keyPendingVerifier = 'oauth_code_verifier';
  static const String _keyPendingState = 'oauth_state';

  final FlutterSecureStorage _storage;
  final SharedPreferences _sharedPreferences;

  SecureTokenStorage({
    FlutterSecureStorage? storage,
    required SharedPreferences sharedPreferences,
  })  : _storage = storage ??
            const FlutterSecureStorage(
              aOptions: AndroidOptions(encryptedSharedPreferences: true),
              iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock),
            ),
        _sharedPreferences = sharedPreferences;

  static const Duration _secureIoTimeout = Duration(seconds: 2);

  Future<T?> _guardSecureIo<T>(Future<T> Function() action, String label) async {
    try {
      return await action().timeout(_secureIoTimeout);
    } catch (e) {
      debugPrint('SecureTokenStorage: $label fallback ($e)');
      return null;
    }
  }

  DateTime? _parseJwtExpiration(String? token) {
    if (token == null || token.isEmpty) return null;
    try {
      final parts = token.split('.');
      if (parts.length == 3) {
        final payload = parts[1];
        final normalized = base64Url.normalize(payload);
        final decoded = jsonDecode(utf8.decode(base64Url.decode(normalized)));
        if (decoded is Map && decoded['exp'] is num) {
          final exp = (decoded['exp'] as num).toInt();
          return DateTime.fromMillisecondsSinceEpoch(exp * 1000);
        }
      }
    } catch (_) {}
    return null;
  }

  /// Saves the OAuth access and refresh tokens securely with their expiration time.
  Future<void> saveTokens({
    required String accessToken,
    required String refreshToken,
    required int expiresIn,
    String tokenType = 'Bearer',
  }) async {
    final jwtExpiration = _parseJwtExpiration(accessToken);
    final int expiresAtMs;
    if (expiresIn > 0) {
      expiresAtMs = DateTime.now().millisecondsSinceEpoch + (expiresIn * 1000);
    } else if (jwtExpiration != null) {
      expiresAtMs = jwtExpiration.millisecondsSinceEpoch;
    } else {
      expiresAtMs = DateTime.now().millisecondsSinceEpoch + (86400 * 1000);
    }

    // Mirror to SharedPreferences first so local session state is never blocked by KeyStore latency
    await _sharedPreferences.setString('token', accessToken);
    await _sharedPreferences.setString(_keyAccessToken, accessToken);
    if (refreshToken.isNotEmpty) {
      await _sharedPreferences.setString(_keyRefreshToken, refreshToken);
    } else {
      await _sharedPreferences.remove(_keyRefreshToken);
    }
    await _sharedPreferences.setString(_keyTokenType, tokenType);
    await _sharedPreferences.setString(_keyTokenExpiresAt, expiresAtMs.toString());

    await _guardSecureIo(() async {
      await _storage.write(key: _keyAccessToken, value: accessToken);
      if (refreshToken.isNotEmpty) {
        await _storage.write(key: _keyRefreshToken, value: refreshToken);
      } else {
        await _storage.delete(key: _keyRefreshToken);
      }
      await _storage.write(key: _keyTokenType, value: tokenType);
      await _storage.write(key: _keyTokenExpiresAt, value: expiresAtMs.toString());
    }, 'saveTokens');
  }

  /// Retrieves the current token type (typically 'Bearer').
  Future<String?> getTokenType() async {
    final type = await _guardSecureIo(
      () => _storage.read(key: _keyTokenType),
      'getTokenType',
    );
    if (type != null && type.isNotEmpty) return type;
    return _sharedPreferences.getString(_keyTokenType) ?? 'Bearer';
  }

  /// Retrieves the current access token from secure storage or fallback preferences.
  Future<String?> getAccessToken() async {
    final token = await _guardSecureIo(
      () => _storage.read(key: _keyAccessToken),
      'getAccessToken',
    );
    if (token != null && token.isNotEmpty) {
      return token;
    }

    // Fallback migration check from SharedPreferences
    final legacyToken = _sharedPreferences.getString('token') ??
        _sharedPreferences.getString(_keyAccessToken);
    if (legacyToken != null && legacyToken.isNotEmpty) {
      await _guardSecureIo(
        () => _storage.write(key: _keyAccessToken, value: legacyToken),
        'migrateAccessToken',
      );
      return legacyToken;
    }
    return null;
  }

  /// Retrieves the current refresh token from secure storage or fallback preferences.
  Future<String?> getRefreshToken() async {
    final token = await _guardSecureIo(
      () => _storage.read(key: _keyRefreshToken),
      'getRefreshToken',
    );
    if (token != null && token.isNotEmpty) {
      return token;
    }

    final fallback = _sharedPreferences.getString(_keyRefreshToken);
    if (fallback != null && fallback.isNotEmpty) {
      await _guardSecureIo(
        () => _storage.write(key: _keyRefreshToken, value: fallback),
        'migrateRefreshToken',
      );
      return fallback;
    }
    return null;
  }

  /// Retrieves token expiration epoch timestamp in milliseconds.
  Future<int?> getTokenExpiresAt() async {
    final raw = await _guardSecureIo(
      () => _storage.read(key: _keyTokenExpiresAt),
      'getTokenExpiresAt',
    );
    if (raw != null) {
      final parsed = int.tryParse(raw);
      if (parsed != null && parsed > 0) return parsed;
    }

    final fallbackRaw = _sharedPreferences.getString(_keyTokenExpiresAt);
    if (fallbackRaw != null) {
      return int.tryParse(fallbackRaw);
    }
    return null;
  }

  /// Returns the known expiration timestamp of the stored session token, if any.
  Future<DateTime?> getTokenExpirationTime() async {
    final expiresAt = await getTokenExpiresAt();
    if (expiresAt != null && expiresAt > 0) {
      return DateTime.fromMillisecondsSinceEpoch(expiresAt);
    }
    final token = await getAccessToken();
    return _parseJwtExpiration(token);
  }

  /// Returns true if the token is already expired or within [buffer] of expiring.
  Future<bool> isTokenExpired({Duration buffer = const Duration(seconds: 30)}) async {
    final token = await getAccessToken();
    if (token == null || token.isEmpty) return true;

    final expiresAt = await getTokenExpiresAt();
    if (expiresAt != null && expiresAt > 0) {
      final expirationDate = DateTime.fromMillisecondsSinceEpoch(expiresAt);
      return DateTime.now().add(buffer).isAfter(expirationDate);
    }

    // If explicit expires_at is not recorded, check JWT 'exp' claim if possible
    final jwtExp = _parseJwtExpiration(token);
    if (jwtExp != null) {
      return DateTime.now().add(buffer).isAfter(jwtExp);
    }

    // If expiration cannot be parsed, treat as valid so we don't preemptively log out
    return false;
  }

  /// Securely stores the pending PKCE code_verifier and state during the authorization flow.
  Future<void> savePendingPkce({
    required String codeVerifier,
    required String state,
  }) async {
    await _sharedPreferences.setString(_keyPendingVerifier, codeVerifier);
    await _sharedPreferences.setString(_keyPendingState, state);
    await _guardSecureIo(() async {
      await _storage.write(key: _keyPendingVerifier, value: codeVerifier);
      await _storage.write(key: _keyPendingState, value: state);
    }, 'savePendingPkce');
  }

  /// Retrieves the pending PKCE code verifier.
  Future<String?> getPendingVerifier() async {
    final v = await _guardSecureIo(
      () => _storage.read(key: _keyPendingVerifier),
      'getPendingVerifier',
    );
    if (v != null && v.isNotEmpty) return v;
    return _sharedPreferences.getString(_keyPendingVerifier);
  }

  /// Retrieves the pending PKCE state.
  Future<String?> getPendingState() async {
    final s = await _guardSecureIo(
      () => _storage.read(key: _keyPendingState),
      'getPendingState',
    );
    if (s != null && s.isNotEmpty) return s;
    return _sharedPreferences.getString(_keyPendingState);
  }

  /// Clears the pending PKCE verifier and state after exchange or failure.
  Future<void> clearPendingPkce() async {
    await _sharedPreferences.remove(_keyPendingVerifier);
    await _sharedPreferences.remove(_keyPendingState);
    await _guardSecureIo(() async {
      await Future.wait([
        _storage.delete(key: _keyPendingVerifier),
        _storage.delete(key: _keyPendingState),
      ]);
    }, 'clearPendingPkce');
  }

  /// Clears session tokens. Pending authorization is owned by OAuthService and
  /// must survive late session-expiration responses from the previous session.
  Future<void> clearTokens() async {
    await _sharedPreferences.remove('token');
    await _sharedPreferences.remove(_keyAccessToken);
    await _sharedPreferences.remove(_keyRefreshToken);
    await _sharedPreferences.remove(_keyTokenType);
    await _sharedPreferences.remove(_keyTokenExpiresAt);
    await _guardSecureIo(() async {
      await Future.wait([
        _storage.delete(key: _keyAccessToken),
        _storage.delete(key: _keyRefreshToken),
        _storage.delete(key: _keyTokenType),
        _storage.delete(key: _keyTokenExpiresAt),
      ]);
    }, 'clearTokens');
  }

  /// Checks if there is any stored session token.
  Future<bool> hasValidSession() async {
    final token = await getAccessToken();
    return token != null && token.isNotEmpty;
  }
}
