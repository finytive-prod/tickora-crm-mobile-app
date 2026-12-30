import 'dart:typed_data';
import 'package:dartz/dartz.dart';
import 'package:dio/dio.dart';
import 'package:crm_mobile/core/error/failure.dart';
import 'package:crm_mobile/core/network/api_client.dart';
import 'package:crm_mobile/core/network/api_constants.dart';
import 'package:crm_mobile/core/network/error_handler.dart';
import 'package:crm_mobile/models/landing_page.dart';

abstract class LandingPagesRepository {
  Future<Either<Failure, List<LandingPage>>> getLandingPages({
    String scope = 'mine',
  });

  Future<Either<Failure, Uint8List>> getLandingPageQrCode({
    required String slug,
    int size = 350,
  });
}

class LandingPagesRepositoryImpl implements LandingPagesRepository {
  final ApiClient apiClient;

  LandingPagesRepositoryImpl({required this.apiClient});

  String get _baseUrl => ApiUrl.leadService;

  @override
  Future<Either<Failure, List<LandingPage>>> getLandingPages({
    String scope = 'mine',
  }) async {
    try {
      final response = await apiClient.get(
        '$_baseUrl/landing-pages',
        queryParameters: {'scope': scope},
      );

      final dynamic raw = response.data;
      List<dynamic> items = const [];

      if (raw is Map<String, dynamic>) {
        final data = raw['data'];
        if (data is List) {
          items = data;
        } else if (data is Map<String, dynamic>) {
          final content = data['content'] ?? data['items'] ?? data['results'];
          if (content is List) {
            items = content;
          }
        }
      } else if (raw is List) {
        items = raw;
      }

      final pages = items
          .whereType<Map>()
          .map((e) => LandingPage.fromJson(Map<String, dynamic>.from(e)))
          .toList();

      return Right(pages);
    } catch (e) {
      final apiException = ErrorHandler.handle(e);
      return Left(ServerFailure(apiException.message));
    }
  }

  @override
  Future<Either<Failure, Uint8List>> getLandingPageQrCode({
    required String slug,
    int size = 350,
  }) async {
    try {
      final cleanSlug = slug
          .trim()
          .replaceFirst(RegExp(r'^/landing/'), '')
          .replaceFirst(RegExp(r'^/+'), '');

      final response = await apiClient.get(
        '$_baseUrl/public/landing-pages/$cleanSlug/qr-code',
        queryParameters: {'size': size},
        options: Options(
          responseType: ResponseType.bytes,
          headers: {'Accept': 'image/png'},
        ),
      );

      final data = response.data;
      if (data is Uint8List) {
        return Right(data);
      }
      if (data is List<int>) {
        return Right(Uint8List.fromList(data));
      }
      return const Left(ServerFailure('Invalid QR code image received.'));
    } catch (e) {
      final apiException = ErrorHandler.handle(e);
      return Left(ServerFailure(apiException.message));
    }
  }
}
