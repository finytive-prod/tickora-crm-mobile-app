import 'package:dartz/dartz.dart';
import 'package:crm_mobile/core/error/failure.dart';
import 'package:crm_mobile/core/network/api_client.dart';
import 'package:crm_mobile/core/network/api_constants.dart';
import 'package:crm_mobile/core/network/api_exception.dart';
import 'package:crm_mobile/core/network/error_handler.dart';
import 'package:crm_mobile/models/branch.dart';

class BranchRepository {
  final ApiClient apiClient;

  BranchRepository({required this.apiClient});

  String get _branchesUrl => '${ApiUrl.leadService}/settings/branches';

  Future<Either<Failure, List<Branch>>> getBranches() => _fetchBranches(_branchesUrl);

  Future<Either<Failure, List<Branch>>> getActiveBranches() =>
      _fetchBranches('$_branchesUrl/active');

  Future<Either<Failure, List<Branch>>> _fetchBranches(String url) async {
    try {
      final response = await apiClient.get(url);
      final body = response.data;
      if (body is Map && (body['success'] == true || body['statusCode'] == 200)) {
        final list = body['data'] is List ? body['data'] as List : const [];
        return Right(
          list
              .whereType<Map>()
              .map((e) => Branch.fromJson(Map<String, dynamic>.from(e)))
              .toList(),
        );
      }
      throw ApiException(
        message: body is Map ? (body['message']?.toString() ?? 'Failed to load branches') : 'Failed to load branches',
      );
    } on Exception catch (e) {
      return Left(ErrorHandler.mapExceptionToFailure(e));
    }
  }

  Future<Either<Failure, Branch>> createBranch({
    required String branchName,
    required String address,
  }) async {
    try {
      final response = await apiClient.post(
        _branchesUrl,
        data: {'branchName': branchName.trim(), 'address': address.trim()},
      );
      return _parseMutationResponse(response.data, 'Failed to create branch');
    } on Exception catch (e) {
      return Left(ErrorHandler.mapExceptionToFailure(e));
    }
  }

  Future<Either<Failure, Branch>> updateBranch({
    required String id,
    required String branchName,
    required String address,
  }) async {
    try {
      final response = await apiClient.put(
        '$_branchesUrl/$id',
        data: {'branchName': branchName.trim(), 'address': address.trim()},
      );
      return _parseMutationResponse(response.data, 'Failed to update branch');
    } on Exception catch (e) {
      return Left(ErrorHandler.mapExceptionToFailure(e));
    }
  }

  Either<Failure, Branch> _parseMutationResponse(dynamic body, String fallbackError) {
    if (body is Map && (body['success'] == true || body['statusCode'] == 200 || body['statusCode'] == 201)) {
      final data = body['data'];
      if (data is Map) {
        return Right(Branch.fromJson(Map<String, dynamic>.from(data)));
      }
      return const Right(Branch(id: '', branchName: ''));
    }
    throw ApiException(
      message: body is Map ? (body['message']?.toString() ?? fallbackError) : fallbackError,
    );
  }
}
