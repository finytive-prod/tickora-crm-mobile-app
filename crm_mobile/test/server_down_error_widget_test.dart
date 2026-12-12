import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:crm_mobile/core/network/api_exception.dart';
import 'package:crm_mobile/core/network/error_handler.dart';
import 'package:crm_mobile/widgets/server_error_503_widget.dart';

void main() {
  group('Server down error handling', () {
    test('normalizes raw PLATFORM_SECURITY_CONTEXT_UNAVAILABLE JSON to server down message', () {
      final err = DioException(
        requestOptions: RequestOptions(path: '/leads'),
        type: DioExceptionType.badResponse,
        response: Response(
          requestOptions: RequestOptions(path: '/leads'),
          statusCode: 503,
          data: '{"errorCode":"PLATFORM_SECURITY_CONTEXT_UNAVAILABLE"}',
        ),
      );

      final failure = ErrorHandler.mapExceptionToFailure(err);

      expect(failure.message, isNot(contains('{')));
      expect(failure.message, isNot(contains('PLATFORM_SECURITY_CONTEXT_UNAVAILABLE')));
      expect(ErrorHandler.isServerDownMessage(failure.message), isTrue);
      expect(ErrorHandler.isNetworkMessage(failure.message), isFalse);
    });

    test('handles Map errorCode and 502/503/504 status codes as server down', () {
      for (final status in [500, 502, 503, 504]) {
        final err = DioException(
          requestOptions: RequestOptions(path: '/leads'),
          type: DioExceptionType.badResponse,
          response: Response(
            requestOptions: RequestOptions(path: '/leads'),
            statusCode: status,
            data: {'errorCode': 'PLATFORM_SECURITY_CONTEXT_UNAVAILABLE'},
          ),
        );
        final failure = ErrorHandler.mapExceptionToFailure(err);
        expect(ErrorHandler.isServerDownMessage(failure.message), isTrue);
      }
    });

    test('treats connectivity errors and renewal 503 offline guidance as network issues', () {
      final offline = ErrorHandler.mapExceptionToFailure(
        const SocketException('Failed host lookup'),
      );
      expect(ErrorHandler.isNetworkMessage(offline.message), isTrue);
      expect(ErrorHandler.isServerDownMessage(offline.message), isFalse);

      final sessionRenew503 = ErrorHandler.mapExceptionToFailure(
        ApiException(
          message:
              'Your session could not be renewed. Please check your connection and try again.',
          statusCode: 503,
        ),
      );
      expect(ErrorHandler.isNetworkMessage(sessionRenew503.message), isTrue);
      expect(ErrorHandler.isServerDownMessage(sessionRenew503.message), isFalse);
    });

    testWidgets('ServerError503Widget renders server maintenance UI and retry button', (
      tester,
    ) async {
      var retried = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ServerError503Widget(onRetry: () => retried = true),
          ),
        ),
      );

      expect(find.text('Server Under Maintenance'), findsOneWidget);
      await tester.tap(find.text('RETRY NOW'));
      expect(retried, isTrue);
    });
  });
}
