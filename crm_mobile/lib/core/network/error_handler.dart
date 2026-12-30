import 'dart:io';
import 'package:dio/dio.dart';
import 'api_exception.dart';
import '../error/failure.dart';

class ErrorHandler {
  static const String _serverUnavailableMessage =
      'Service Unavailable (503). The server is temporarily unavailable. Please try again shortly.';

  static bool isServerDownMessage(String? message) {
    if (message == null || message.trim().isEmpty) return false;
    final lower = message.toLowerCase();
    return lower.contains('503') ||
        lower.contains('502') ||
        lower.contains('504') ||
        lower.contains('500') ||
        lower.contains('501') ||
        lower.contains('505') ||
        lower.contains('server 5') ||
        lower.contains('service unavailable') ||
        lower.contains('server unavailable') ||
        lower.contains('server is unavailable') ||
        lower.contains('server error') ||
        lower.contains('server down') ||
        lower.contains('server is down') ||
        lower.contains('bad gateway') ||
        lower.contains('gateway timeout') ||
        lower.contains('internal server error') ||
        lower.contains('under maintenance') ||
        lower.contains('temporarily unavailable') ||
        lower.contains('session could not be renewed') ||
        lower.contains('platform_security_context_unavailable') ||
        lower.contains('security_context_unavailable') ||
        lower.contains('service_unavailable');
  }

  static bool isNetworkMessage(String? message) {
    if (message == null || message.trim().isEmpty) return false;
    if (isServerDownMessage(message)) return false;
    final lower = message.toLowerCase();
    return lower.contains('internet') ||
        lower.contains('connection') ||
        lower.contains('timed out') ||
        lower.contains('timeout');
  }

  static ApiException handle(dynamic error) {
    if (error is DioException) {
      return _handleDioError(error);
    } else if (error is SocketException) {
      return ApiException(message: 'No Internet connection');
    } else if (error is FormatException) {
      return ApiException(message: 'JSON Parsing Error');
    } else {
      return ApiException(message: 'Unknown error occurred: $error');
    }
  }

  static ApiException _handleDioError(DioException error) {
    if (error.error is ApiException) return error.error as ApiException;
    switch (error.type) {
      case DioExceptionType.connectionTimeout:
        return ApiException(message: 'Connection timed out. Please check your internet connection.');
      case DioExceptionType.sendTimeout:
        return ApiException(message: 'Send request timed out. Please try again.');
      case DioExceptionType.receiveTimeout:
        return ApiException(message: 'Server response timed out. Please try again.');
      case DioExceptionType.badCertificate:
        return ApiException(message: 'Bad certificate');
      case DioExceptionType.badResponse:
        return _handleStatusCode(error.response?.statusCode, error.response?.data);
      case DioExceptionType.cancel:
        return ApiException(message: 'Request was cancelled');
      case DioExceptionType.connectionError:
        return ApiException(message: 'Unable to connect to server. Please check your internet connection.');
      case DioExceptionType.transformTimeout:
        return ApiException(message: 'Data processing timed out');
      case DioExceptionType.unknown:
        if (error.error is SocketException) {
          return ApiException(message: 'No Internet connection. Please check your network.');
        }
        return ApiException(message: 'Network error occurred. Please try again.');
    }
  }

  static String cleanErrorMessage(String rawMessage) {
    if (rawMessage.trim().isEmpty) return 'An unexpected error occurred.';

    final trimmed = rawMessage.trim();
    final upper = trimmed.toUpperCase();
    if (upper.contains('PLATFORM_SECURITY_CONTEXT_UNAVAILABLE') ||
        upper.contains('SECURITY_CONTEXT_UNAVAILABLE') ||
        upper.contains('SERVICE_UNAVAILABLE')) {
      return _serverUnavailableMessage;
    }

    // 1. Extract "message": "..." from embedded JSON strings
    final messageRegex = RegExp(r'"message"\s*:\s*"([^"\\]*(?:\\.[^"\\]*)*)"');
    final messageMatch = messageRegex.firstMatch(trimmed);
    if (messageMatch != null && messageMatch.group(1) != null) {
      final extracted = messageMatch.group(1)!.replaceAll(r'\"', '"').trim();
      if (extracted.isNotEmpty) {
        return extracted.toUpperCase().contains('UNAVAILABLE')
            ? _serverUnavailableMessage
            : extracted;
      }
    }

    // 2. Extract "error": "..." from embedded JSON strings
    final errorRegex = RegExp(r'"error"\s*:\s*"([^"\\]*(?:\\.[^"\\]*)*)"');
    final errorMatch = errorRegex.firstMatch(trimmed);
    if (errorMatch != null && errorMatch.group(1) != null) {
      final extracted = errorMatch.group(1)!.replaceAll(r'\"', '"').trim();
      if (extracted.isNotEmpty) {
        return extracted.toUpperCase().contains('UNAVAILABLE')
            ? _serverUnavailableMessage
            : extracted;
      }
    }

    // 2b. Convert raw JSON errorCode responses cleanly instead of displaying raw JSON
    final codeRegex = RegExp(r'"errorCode"\s*:\s*"([^"\\]*(?:\\.[^"\\]*)*)"');
    final codeMatch = codeRegex.firstMatch(trimmed);
    if (codeMatch != null && codeMatch.group(1) != null) {
      final code = codeMatch.group(1)!.trim();
      final codeUpper = code.toUpperCase();
      if (codeUpper.contains('UNAVAILABLE') ||
          codeUpper.contains('DOWN') ||
          codeUpper.contains('GATEWAY') ||
          codeUpper.contains('TIMEOUT') ||
          codeUpper.contains('INTERNAL_SERVER')) {
        return _serverUnavailableMessage;
      }
      if (code.isNotEmpty) {
        return code.replaceAll('_', ' ');
      }
    }

    // 3. Handle common HTTP / Feign Client 403 / 401 patterns
    if (trimmed.contains('403') || trimmed.toLowerCase().contains('access denied')) {
      return 'Access Denied: You do not have sufficient privileges.';
    }
    if (trimmed.contains('401') || trimmed.toLowerCase().contains('unauthorized')) {
      return 'Session expired or unauthorized access. Please log in again.';
    }

    // 4. Strip technical Feign client log prefixes like [403] during [GET] to [http://...]:
    if (trimmed.contains(']: ')) {
      final afterColon = trimmed.split(']: ').last.trim();
      if (afterColon.isNotEmpty && !afterColon.startsWith('[')) {
        return afterColon;
      }
    }

    return trimmed;
  }

  static ApiException _handleStatusCode(int? statusCode, dynamic data) {
    String defaultMessage = 'Something went wrong';
    if (data is Map) {
      if (data['message'] != null && data['message'].toString().trim().isNotEmpty) {
        defaultMessage = data['message'].toString().trim();
      } else if (data['error'] != null && data['error'].toString().trim().isNotEmpty) {
        defaultMessage = data['error'].toString().trim();
      } else if (data['detail'] != null && data['detail'].toString().trim().isNotEmpty) {
        defaultMessage = data['detail'].toString().trim();
      } else if (data['errorCode'] != null && data['errorCode'].toString().trim().isNotEmpty) {
        defaultMessage = data['errorCode'].toString().trim();
      }
    } else if (data is String && data.trim().isNotEmpty) {
      final trimmedData = data.trim();
      if (!trimmedData.startsWith('<')) {
        defaultMessage = cleanErrorMessage(trimmedData);
      }
    }

    defaultMessage = cleanErrorMessage(defaultMessage);

    final hasServerMessage = !defaultMessage.startsWith('Something went wrong');

    switch (statusCode) {
      case 400:
        return ApiException(message: defaultMessage, statusCode: 400);
      case 401:
        return ApiException(message: hasServerMessage ? defaultMessage : 'Unauthorized access', statusCode: 401);
      case 403:
        return ApiException(message: hasServerMessage ? defaultMessage : 'Access Denied: You do not have sufficient privileges.', statusCode: 403);
      case 404:
        return ApiException(message: hasServerMessage ? defaultMessage : 'Resource not found', statusCode: 404);
      case 409:
        return ApiException(message: defaultMessage, statusCode: 409);
      case 422:
        return ApiException(message: defaultMessage, statusCode: 422);
      case 429:
        return ApiException(message: hasServerMessage ? defaultMessage : 'Too many requests', statusCode: 429);
      case 500:
        return ApiException(
          message: hasServerMessage
              ? (isServerDownMessage(defaultMessage) ? defaultMessage : '$defaultMessage (500)')
              : 'Internal server error (500). Please try again shortly.',
          statusCode: 500,
        );
      case 502:
        return ApiException(
          message: hasServerMessage
              ? (isServerDownMessage(defaultMessage) ? defaultMessage : '$defaultMessage (502)')
              : 'Bad gateway (502). Server is temporarily unavailable.',
          statusCode: 502,
        );
      case 503:
        return ApiException(
          message: hasServerMessage
              ? (isServerDownMessage(defaultMessage) ? defaultMessage : '$defaultMessage (503)')
              : _serverUnavailableMessage,
          statusCode: 503,
        );
      case 504:
        return ApiException(
          message: hasServerMessage
              ? (isServerDownMessage(defaultMessage) ? defaultMessage : '$defaultMessage (504)')
              : 'Gateway timeout (504). Server is temporarily unavailable.',
          statusCode: 504,
        );
      default:
        final msg = (statusCode != null && statusCode >= 500 && !isServerDownMessage(defaultMessage))
            ? '$defaultMessage ($statusCode)'
            : defaultMessage;
        return ApiException(message: msg, statusCode: statusCode);
    }
  }

  static Failure mapExceptionToFailure(Object e) {
    if (e is ApiException) {
      final cleaned = cleanErrorMessage(e.message);
      final msg = ((e.statusCode ?? 0) >= 500 && !isServerDownMessage(cleaned))
          ? '$cleaned (${e.statusCode})'
          : cleaned;
      return ServerFailure(msg);
    } else if (e is DioException || e is SocketException || e is FormatException) {
      final handled = handle(e);
      final cleaned = cleanErrorMessage(handled.message);
      final msg = ((handled.statusCode ?? 0) >= 500 && !isServerDownMessage(cleaned))
          ? '$cleaned (${handled.statusCode})'
          : cleaned;
      return ServerFailure(msg);
    }
    return ServerFailure(cleanErrorMessage(e.toString()));
  }
}
