import 'package:dartz/dartz.dart';
import 'package:dio/dio.dart';
import 'package:crm_mobile/core/error/failure.dart';
import 'package:crm_mobile/core/network/api_client.dart';
import 'package:crm_mobile/core/network/api_exception.dart';
import 'package:crm_mobile/core/network/error_handler.dart';
import 'package:crm_mobile/models/lead.dart';
import 'package:crm_mobile/models/custom_field.dart';
import 'package:crm_mobile/models/permission_module.dart';
import 'package:crm_mobile/models/role_entity.dart';
import 'package:crm_mobile/models/staff_member.dart';
import 'package:crm_mobile/models/staff_stats.dart';

import 'package:crm_mobile/models/lead_form_layout.dart';
import 'package:crm_mobile/core/network/api_constants.dart';

abstract class SettingsRepository {
  Future<Either<Failure, LeadFormLayout>> getCustomFieldsForm();
  Future<Either<Failure, List<CustomField>>> getCustomFields();
  Future<Either<Failure, void>> createCustomFields(List<Map<String, dynamic>> fields);
  Future<Either<Failure, void>> updateCustomFields(List<Map<String, dynamic>> fields);
  Future<Either<Failure, List<String>>> getCustomFieldTypes();

  Future<Either<Failure, List<LeadStatus>>> getLeadStatuses();
  Future<Either<Failure, void>> reorderLeadStatus(String id, int displayOrder);
  Future<Either<Failure, void>> setDefaultLeadStatus(String id);
  Future<Either<Failure, void>> createLeadStatus(Map<String, dynamic> statusData);

  Future<Either<Failure, List<LeadSource>>> getLeadSources();
  Future<Either<Failure, void>> createLeadSource(Map<String, dynamic> sourceData);
  Future<Either<Failure, void>> updateLeadSource(String id, Map<String, dynamic> sourceData);
  Future<Either<Failure, void>> deleteLeadSource(String id);
  Future<Either<Failure, List<String>>> getLeadSourceCategories();

  Future<Either<Failure, List<PermissionModule>>> getPermissionModules();
  Future<Either<Failure, List<RoleDropdownItem>>> getRolesDropdown();
  Future<Either<Failure, RoleDetail>> getRoleDetails(String id);
  Future<Either<Failure, void>> createRole(Map<String, dynamic> roleData);
  Future<Either<Failure, void>> updateRole(String id, Map<String, dynamic> roleData);
  Future<Either<Failure, void>> reorderRolePriority(String roleId, int newPriority);

  Future<Either<Failure, List<StaffMember>>> getStaffMembers(int page, int size, String status, {String? searchQuery});
  Future<Either<Failure, StaffStats>> getStaffStats();
  Future<Either<Failure, StaffMember>> createStaffMember(Map<String, dynamic> data);
  Future<Either<Failure, void>> updateStaffMember(String id, Map<String, dynamic> data);
  Future<Either<Failure, void>> toggleStaffStatus(String id, bool isActive);
  Future<Either<Failure, StaffMember>> getStaffMemberById(String id);
}

class SettingsRepositoryImpl implements SettingsRepository {
  final ApiClient apiClient;

  SettingsRepositoryImpl({required this.apiClient});

  String get _leadsBaseUrl => ApiUrl.leadService;
  String get _identityBaseUrl => ApiUrl.identityService;

  @override
  Future<Either<Failure, LeadFormLayout>> getCustomFieldsForm() async {
    try {
      final leadsBaseUrl = _leadsBaseUrl;
      final response = await apiClient.get('$leadsBaseUrl/lead-settings/custom-fields/form');
      
      final body = response.data;
      if (body != null && body['success'] == true && body['data'] != null) {
        final layout = LeadFormLayout.fromJson(body['data']);
        return Right(layout);
      } else {
        throw ApiException(message: body?['message'] ?? 'Failed to load lead form layout');
      }
    } on Exception catch (e) {
      return Left(ErrorHandler.mapExceptionToFailure(e));
    }
  }

  @override
  Future<Either<Failure, List<CustomField>>> getCustomFields() async {
    try {
      final leadsBaseUrl = _leadsBaseUrl;
      final response = await apiClient.get('$leadsBaseUrl/lead-settings/custom-fields');
      
      final body = response.data;
      if (body != null && body['success'] == true && body['data'] != null) {
        final List<dynamic> content = body['data'];
        final fields = content.map((json) => CustomFieldModel.fromJson(json)).toList();
        return Right(fields);
      } else {
        throw ApiException(message: body['message'] ?? 'Failed to load custom fields');
      }
    } on Exception catch (e) {
      return Left(ErrorHandler.mapExceptionToFailure(e));
    }
  }

  @override
  Future<Either<Failure, void>> createCustomFields(List<Map<String, dynamic>> fields) async {
    try {
      final leadsBaseUrl = _leadsBaseUrl;
      final response = await apiClient.post(
        '$leadsBaseUrl/lead-settings/custom-fields',
        data: fields,
      );
      
      final body = response.data;
      if (body != null && body['success'] == true) {
        return const Right(null);
      } else {
        throw ApiException(message: body['message'] ?? 'Failed to create custom fields');
      }
    } on Exception catch (e) {
      return Left(ErrorHandler.mapExceptionToFailure(e));
    }
  }

  @override
  Future<Either<Failure, void>> updateCustomFields(List<Map<String, dynamic>> fields) async {
    try {
      final leadsBaseUrl = _leadsBaseUrl;
      final response = await apiClient.put(
        '$leadsBaseUrl/lead-settings/custom-fields',
        data: fields,
      );
      
      final body = response.data;
      if (body != null && body['success'] == true) {
        return const Right(null);
      } else {
        throw ApiException(message: body['message'] ?? 'Failed to update custom fields');
      }
    } on Exception catch (e) {
      return Left(ErrorHandler.mapExceptionToFailure(e));
    }
  }

  @override
  Future<Either<Failure, List<String>>> getCustomFieldTypes() async {
    try {
      final leadsBaseUrl = _leadsBaseUrl;
      final response = await apiClient.get('$leadsBaseUrl/lead-settings/custom-fields/field-types');
      
      final body = response.data;
      if (body != null && body['success'] == true && body['data'] != null) {
        final List<dynamic> content = body['data'];
        final types = content.map((e) => e.toString()).toList();
        return Right(types);
      } else {
        throw ApiException(message: body['message'] ?? 'Failed to load custom field types');
      }
    } on Exception catch (e) {
      return Left(ErrorHandler.mapExceptionToFailure(e));
    }
  }

  @override
  Future<Either<Failure, List<LeadStatus>>> getLeadStatuses() async {
    try {
      final leadsBaseUrl = _leadsBaseUrl;
      final response = await apiClient.get('$leadsBaseUrl/lead-settings/statuses?isActive=true');
      final body = response.data;
      if (body['success'] == true && body['data'] != null) {
        final List<dynamic> content = body['data'];
        final statuses = content.map((json) => LeadStatusModel.fromJson(json)).toList();
        return Right(statuses);
      } else {
        throw ApiException(message: body['message'] ?? 'Failed to load lead statuses');
      }
    } on Exception catch (e) {
      return Left(ErrorHandler.mapExceptionToFailure(e));
    }
  }

  @override
  Future<Either<Failure, void>> reorderLeadStatus(String id, int displayOrder) async {
    try {
      final leadsBaseUrl = _leadsBaseUrl;
      final response = await apiClient.patch('$leadsBaseUrl/lead-settings/statuses/$id/reorder?displayOrder=$displayOrder');
      
      final body = response.data;
      if (body != null && body['success'] == true) {
        return const Right(null);
      } else {
        throw ApiException(message: body['message'] ?? 'Failed to reorder lead status');
      }
    } on Exception catch (e) {
      return Left(ErrorHandler.mapExceptionToFailure(e));
    }
  }

  @override
  Future<Either<Failure, void>> setDefaultLeadStatus(String id) async {
    try {
      final leadsBaseUrl = _leadsBaseUrl;
      final response = await apiClient.patch('$leadsBaseUrl/lead-settings/statuses/$id/set-default');
      
      final body = response.data;
      if (body != null && body['success'] == true) {
        return const Right(null);
      } else {
        throw ApiException(message: body['message'] ?? 'Failed to set default lead status');
      }
    } on Exception catch (e) {
      return Left(ErrorHandler.mapExceptionToFailure(e));
    }
  }

  @override
  Future<Either<Failure, void>> createLeadStatus(Map<String, dynamic> statusData) async {
    try {
      final leadsBaseUrl = _leadsBaseUrl;
      final response = await apiClient.post(
        '$leadsBaseUrl/lead-settings/statuses',
        data: statusData,
      );
      
      final body = response.data;
      if (body != null && body['success'] == true) {
        return const Right(null);
      } else {
        throw ApiException(message: body['message'] ?? 'Failed to create lead status');
      }
    } on Exception catch (e) {
      return Left(ErrorHandler.mapExceptionToFailure(e));
    }
  }

  bool _shouldStopSourceFallback(Object error) {
    int? statusCode;
    if (error is DioException) {
      if (error.type != DioExceptionType.badResponse) {
        return true;
      }
      statusCode = error.response?.statusCode;
    } else if (error is ApiException) {
      if (ErrorHandler.isNetworkMessage(error.message) ||
          ErrorHandler.isServerDownMessage(error.message)) {
        return true;
      }
      statusCode = error.statusCode;
      if (statusCode == null) return true;
    }
    return statusCode == 401 || (statusCode != null && statusCode >= 500);
  }

  List<dynamic> _extractListFromData(
    dynamic raw, {
    List<String> keys = const ['content', 'sources', 'items', 'records', 'data'],
  }) {
    if (raw is List) return raw;
    if (raw is Map) {
      for (final key in keys) {
        final nested = raw[key];
        if (nested is List) return nested;
        if (nested is Map) {
          final deep = _extractListFromData(nested, keys: keys);
          if (deep.isNotEmpty) return deep;
        }
      }
    }
    return const [];
  }

  List<LeadSource> _parseSourcesPayload(dynamic body, int? statusCode) {
    if (body is List) {
      return _dedupeSources(body.map(LeadSourceModel.fromJson));
    }
    if (body is Map) {
      final isOk = body['success'] == true ||
          body['statusCode'] == 200 ||
          statusCode == 200;
      if (isOk && body['data'] != null) {
        final rawList = _extractListFromData(body['data']);
        return _dedupeSources(rawList.map(LeadSourceModel.fromJson));
      }
    }
    return const [];
  }

  List<LeadSource> _extractSourcesFromLeadsPayload(dynamic body, int? statusCode) {
    if (body is! Map && body is! List) return const [];
    if (body is Map) {
      final isOk = body['success'] == true ||
          body['statusCode'] == 200 ||
          statusCode == 200;
      if (!isOk || body['data'] == null) return const [];
    }
    final rawLeads = body is List
        ? body
        : _extractListFromData(
            body['data'],
            keys: const ['leads', 'content', 'items', 'records', 'data'],
          );
    final extracted = <LeadSource>[];
    for (final item in rawLeads) {
      if (item is! Map) continue;
      if (item['source'] != null) {
        extracted.add(LeadSourceModel.fromJson(item['source']));
      } else if (item['sourceId'] != null || item['sourceName'] != null) {
        extracted.add(LeadSourceModel.fromJson({
          'id': item['sourceId'] ?? item['sourceName'],
          'name': item['sourceName'] ?? item['sourceId'],
        }));
      }
    }
    final deduped = _dedupeSources(extracted)
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return deduped;
  }

  List<LeadSource> _dedupeSources(Iterable<LeadSource> items) {
    final seen = <String>{};
    final result = <LeadSource>[];
    for (final s in items) {
      final id = s.id.trim();
      final name = s.name.trim();
      if (id.isNotEmpty && name.isNotEmpty && seen.add(id)) {
        result.add(s);
      }
    }
    return result;
  }

  @override
  Future<Either<Failure, List<LeadSource>>> getLeadSources() async {
    final leadsBaseUrl = _leadsBaseUrl;
    final candidates = [
      '$leadsBaseUrl/lead-settings/sources',
      '$leadsBaseUrl/lead-settings/sources?isActive=true',
      '$leadsBaseUrl/leads/sources',
      '$leadsBaseUrl/lead-settings/sources/dropdown',
      '$leadsBaseUrl/lead-settings/sources/active',
    ];
    Object? lastError;

    final slowTimeout = Options(
      sendTimeout: const Duration(seconds: 25),
      receiveTimeout: const Duration(seconds: 25),
    );

    for (final endpoint in candidates) {
      try {
        final response = await apiClient.get(endpoint, options: slowTimeout);
        final body = response.data;
        final sources = _parseSourcesPayload(body, response.statusCode);
        if (sources.isNotEmpty) {
          return Right(sources);
        }
        if (body is Map &&
            body['success'] == false &&
            lastError == null) {
          lastError = ApiException(
            message: body['message']?.toString() ?? 'Failed to load lead sources',
            statusCode: response.statusCode,
          );
        }
      } catch (e) {
        lastError = e;
        if (_shouldStopSourceFallback(e)) {
          return Left(
            ErrorHandler.mapExceptionToFailure(
              e is Exception ? e : Exception(e.toString()),
            ),
          );
        }
      }
    }

    // Non-admin roles may get 403 on settings endpoints; derive sources from accessible leads.
    for (final call in [
      () => apiClient.get(
            '$leadsBaseUrl/leads',
            queryParameters: {'page': 0, 'size': 50},
            options: slowTimeout,
          ),
      () => apiClient.post(
            '$leadsBaseUrl/leads/filter',
            queryParameters: {'page': 0, 'size': 50},
            data: const <String, dynamic>{},
            options: slowTimeout,
          ),
    ]) {
      try {
        final response = await call();
        final sources = _extractSourcesFromLeadsPayload(
          response.data,
          response.statusCode,
        );
        if (sources.isNotEmpty) {
          return Right(sources);
        }
      } catch (e) {
        if (_shouldStopSourceFallback(e)) {
          return Left(
            ErrorHandler.mapExceptionToFailure(
              e is Exception ? e : Exception(e.toString()),
            ),
          );
        }
      }
    }

    if (lastError != null) {
      return Left(
        ErrorHandler.mapExceptionToFailure(
          lastError is Exception ? lastError : Exception(lastError.toString()),
        ),
      );
    }
    return const Right([]);
  }

  @override
  Future<Either<Failure, void>> createLeadSource(Map<String, dynamic> sourceData) async {
    try {
      final leadsBaseUrl = _leadsBaseUrl;
      final response = await apiClient.post(
        '$leadsBaseUrl/lead-settings/sources',
        data: sourceData,
      );
      
      final body = response.data;
      if (body != null && body['success'] == true) {
        return const Right(null);
      } else {
        throw ApiException(message: body['message'] ?? 'Failed to create lead source');
      }
    } on Exception catch (e) {
      return Left(ErrorHandler.mapExceptionToFailure(e));
    }
  }

  @override
  Future<Either<Failure, void>> updateLeadSource(
    String id,
    Map<String, dynamic> sourceData,
  ) async {
    try {
      final leadsBaseUrl = _leadsBaseUrl;
      final response = await apiClient.put(
        '$leadsBaseUrl/lead-settings/sources/$id',
        data: sourceData,
      );

      final body = response.data;
      if (body != null &&
          (body['success'] == true || body['statusCode'] == 200)) {
        return const Right(null);
      } else {
        throw ApiException(
          message: body?['message'] ?? 'Failed to update lead source',
        );
      }
    } on Exception catch (e) {
      return Left(ErrorHandler.mapExceptionToFailure(e));
    }
  }

  @override
  Future<Either<Failure, void>> deleteLeadSource(String id) async {
    try {
      final leadsBaseUrl = _leadsBaseUrl;
      final response = await apiClient.delete('$leadsBaseUrl/lead-settings/sources/$id');
      
      final body = response.data;
      if (body != null && body['success'] == true) {
        return const Right(null);
      } else {
        throw ApiException(message: body['message'] ?? 'Failed to delete lead source');
      }
    } on Exception catch (e) {
      return Left(ErrorHandler.mapExceptionToFailure(e));
    }
  }

  @override
  Future<Either<Failure, List<String>>> getLeadSourceCategories() async {
    try {
      final leadsBaseUrl = _leadsBaseUrl;
      final response = await apiClient.get('$leadsBaseUrl/lead-settings/sources/categories');
      
      final body = response.data;
      if (body != null && body['success'] == true && body['data'] != null) {
        final List<dynamic> content = body['data'];
        final categories = content.map((e) => e.toString()).toList();
        return Right(categories);
      } else {
        throw ApiException(message: body['message'] ?? 'Failed to load source categories');
      }
    } on Exception catch (e) {
      return Left(ErrorHandler.mapExceptionToFailure(e));
    }
  }

  @override
  Future<Either<Failure, List<PermissionModule>>> getPermissionModules() async {
    try {
      final identityBaseUrl = _identityBaseUrl;
      final response = await apiClient.get('$identityBaseUrl/permissions/modules');
      
      final body = response.data;
      if (body != null && body['success'] == true && body['data'] != null) {
        final List<dynamic> content = body['data'];
        final modules = content.map((json) => PermissionModuleModel.fromJson(json)).toList();
        return Right(modules);
      } else {
        throw ApiException(message: body['message'] ?? 'Failed to load permission modules');
      }
    } on Exception catch (e) {
      return Left(ErrorHandler.mapExceptionToFailure(e));
    }
  }

  @override
  Future<Either<Failure, List<RoleDropdownItem>>> getRolesDropdown() async {
    try {
      final identityBaseUrl = _identityBaseUrl;
      dynamic response;
      try {
        response = await apiClient.get('$identityBaseUrl/roles/dropdown');
      } catch (_) {
        response = await apiClient.get('$identityBaseUrl/roles', queryParameters: {'page': 0, 'size': 50});
      }
      
      final body = response.data;
      if (body != null && body['data'] != null) {
        List<dynamic> content = [];
        final rawData = body['data'];
        if (rawData is List) {
          content = rawData;
        } else if (rawData is Map && rawData['content'] is List) {
          content = rawData['content'];
        }
        final roles = content.map((json) => RoleDropdownItemModel.fromJson(json)).toList();
        roles.sort((a, b) => a.priority.compareTo(b.priority));
        return Right(roles);
      } else {
        throw ApiException(message: body?['message'] ?? 'Failed to load roles');
      }
    } catch (e) {
      return Left(ErrorHandler.mapExceptionToFailure(e is Exception ? e : Exception(e.toString())));
    }
  }

  @override
  Future<Either<Failure, RoleDetail>> getRoleDetails(String id) async {
    try {
      final identityBaseUrl = _identityBaseUrl;
      final response = await apiClient.get('$identityBaseUrl/roles/$id');
      
      final body = response.data;
      if (body != null && body['success'] == true && body['data'] != null) {
        final roleDetail = RoleDetailModel.fromJson(body['data']);
        return Right(roleDetail);
      } else {
        throw ApiException(message: body['message'] ?? 'Failed to load role details');
      }
    } on Exception catch (e) {
      return Left(ErrorHandler.mapExceptionToFailure(e));
    }
  }

  @override
  Future<Either<Failure, void>> createRole(Map<String, dynamic> roleData) async {
    try {
      final identityBaseUrl = _identityBaseUrl;
      final response = await apiClient.post(
        '$identityBaseUrl/roles',
        data: roleData,
      );
      
      final body = response.data;
      if (body != null && body['success'] == true) {
        return const Right(null);
      } else {
        throw ApiException(message: body['message'] ?? 'Failed to create role');
      }
    } on Exception catch (e) {
      return Left(ErrorHandler.mapExceptionToFailure(e));
    }
  }

  @override
  Future<Either<Failure, void>> updateRole(String id, Map<String, dynamic> roleData) async {
    try {
      final identityBaseUrl = _identityBaseUrl;
      final response = await apiClient.put(
        '$identityBaseUrl/roles/$id',
        data: roleData,
      );
      
      final body = response.data;
      if (body != null && body['success'] == true) {
        return const Right(null);
      } else {
        throw ApiException(message: body['message'] ?? 'Failed to update role');
      }
    } on Exception catch (e) {
      return Left(ErrorHandler.mapExceptionToFailure(e));
    }
  }

  @override
  Future<Either<Failure, void>> reorderRolePriority(String roleId, int newPriority) async {
    try {
      final identityBaseUrl = _identityBaseUrl;
      final response = await apiClient.put(
        '$identityBaseUrl/roles/$roleId/reorder?newPriority=$newPriority',
      );
      
      final body = response.data;
      if (body != null && body['success'] == true) {
        return const Right(null);
      } else {
        throw ApiException(message: body?['message'] ?? 'Failed to reorder role priority');
      }
    } on Exception catch (e) {
      return Left(ErrorHandler.mapExceptionToFailure(e));
    }
  }

  @override
  Future<Either<Failure, List<StaffMember>>> getStaffMembers(int page, int size, String status, {String? searchQuery}) async {
    try {
      final identityBaseUrl = _identityBaseUrl;
      final leadsBaseUrl = _leadsBaseUrl;
      final q = (searchQuery != null && searchQuery.trim().isNotEmpty) ? searchQuery.trim() : null;

      final queryParams = <String, dynamic>{
        'page': page,
        'size': size,
        'sort': 'createdAt,desc',
      };
      if (status.toUpperCase() == 'INACTIVE') {
        queryParams['isActive'] = false;
      } else if (status.toUpperCase() == 'ACTIVE') {
        queryParams['isActive'] = true;
      }
      if (q != null && q.isNotEmpty) {
        queryParams['search'] = q;
        queryParams['query'] = q;
      }

      // 1. Try /identity/users/staff (primary endpoint containing full user info with email)
      try {
        dynamic response;
        try {
          response = await apiClient.get(
            '$identityBaseUrl/users/staff',
            queryParameters: queryParams,
          );
        } on DioException catch (e) {
          if (e.response?.statusCode == 400) {
            final fallbackParams = Map<String, dynamic>.from(queryParams)..remove('sort');
            response = await apiClient.get(
              '$identityBaseUrl/users/staff',
              queryParameters: fallbackParams,
            );
          } else {
            rethrow;
          }
        }

        final body = response.data;
        if (body != null && (body['success'] == true || response.statusCode == 200) && body['data'] != null) {
          final List<dynamic> content;
          if (body['data'] is List) {
            content = body['data'];
          } else if (body['data'] is Map && body['data']['content'] is List) {
            content = body['data']['content'];
          } else {
            content = [];
          }
          final staff = content.map((json) => StaffMemberModel.fromJson(json)).toList();
          return Right(staff);
        }
      } catch (_) {}

      // 2. Try /identity/users (fallback identity endpoint)
      try {
        dynamic response;
        try {
          response = await apiClient.get(
            '$identityBaseUrl/users',
            queryParameters: queryParams,
          );
        } on DioException catch (e) {
          if (e.response?.statusCode == 400) {
            final fallbackParams = Map<String, dynamic>.from(queryParams)..remove('sort');
            response = await apiClient.get(
              '$identityBaseUrl/users',
              queryParameters: fallbackParams,
            );
          } else {
            rethrow;
          }
        }

        final body = response.data;
        if (body != null && (body['success'] == true || response.statusCode == 200) && body['data'] != null) {
          final List<dynamic> content;
          if (body['data'] is List) {
            content = body['data'];
          } else if (body['data'] is Map && body['data']['content'] is List) {
            content = body['data']['content'];
          } else {
            content = [];
          }
          final staff = content.map((json) => StaffMemberModel.fromJson(json)).toList();
          return Right(staff);
        }
      } catch (_) {}

      // 3. Fallback to /leads/search/global if identity endpoints return empty or fail
      final response = await apiClient.post(
        '$leadsBaseUrl/leads/search/global',
        queryParameters: {
          'page': page,
          'size': size,
        },
        data: {
          'query': q,
          'isLead': false,
          'isCustomer': false,
          'isUser': true,
          'isFollowup': false,
        },
      );

      final body = response.data;
      if (body != null && body['success'] == true && body['data'] != null) {
        final List<dynamic> content;
        if (body['data'] is List) {
          content = body['data'];
        } else if (body['data'] is Map && body['data']['content'] is List) {
          content = body['data']['content'];
        } else {
          content = [];
        }
        var staff = content.map((json) => StaffMemberModel.fromJson(json)).toList();

        if (q != null && q.isNotEmpty) {
          final queryLower = q.toLowerCase();
          staff = staff.where((s) {
            final name = s.fullName.toLowerCase();
            final phone = s.phone.toLowerCase();
            final email = s.email.toLowerCase();
            final username = s.username.toLowerCase();
            final code = s.userCode.toLowerCase();
            return name.contains(queryLower) || phone.contains(queryLower) || email.contains(queryLower) || username.contains(queryLower) || code.contains(queryLower);
          }).toList();
          return Right(staff);
        }

        if (status.toUpperCase() == 'ACTIVE') {
          staff = staff.where((s) => s.isActive).toList();
        } else if (status.toUpperCase() == 'INACTIVE') {
          staff = staff.where((s) => !s.isActive).toList();
        }

        return Right(staff);
      } else {
        throw ApiException(message: body?['message'] ?? 'Failed to load staff members');
      }
    } on Exception catch (e) {
      return Left(ErrorHandler.mapExceptionToFailure(e));
    }
  }

  @override
  Future<Either<Failure, StaffMember>> createStaffMember(Map<String, dynamic> data) async {
    try {
      final identityBaseUrl = _identityBaseUrl;
      
      dynamic response;
      try {
        response = await apiClient.post(
          '$identityBaseUrl/users',
          data: data,
        );
      } on DioException catch (e) {
        if (e.response?.statusCode == 404) {
          response = await apiClient.post(
            '$identityBaseUrl/users/staff',
            data: data,
          );
        } else {
          rethrow;
        }
      }

      final body = response.data;
      if (body != null && (body['success'] == true || response.statusCode == 201 || response.statusCode == 200)) {
        final Map<String, dynamic> staffJson = (body is Map<String, dynamic> && body.containsKey('data') && body['data'] is Map<String, dynamic>)
            ? Map<String, dynamic>.from(body['data'])
            : (body is Map<String, dynamic> ? Map<String, dynamic>.from(body) : Map<String, dynamic>.from(data));

        if (staffJson['id'] == null || staffJson['id'].toString().isEmpty) {
          staffJson['id'] = (body is Map && body['id'] != null) ? body['id'].toString() : 'temp_${DateTime.now().millisecondsSinceEpoch}';
        }
        if (staffJson['createdAt'] == null || staffJson['createdAt'].toString().isEmpty) {
          staffJson['createdAt'] = DateTime.now().toIso8601String();
        }
        if (staffJson['fullName'] == null || staffJson['fullName'].toString().isEmpty) {
          staffJson['fullName'] = data['fullName'] ?? '${data['firstName'] ?? ''} ${data['lastName'] ?? ''}'.trim();
        }
        if (staffJson['email'] == null || staffJson['email'].toString().isEmpty) {
          staffJson['email'] = data['email'] ?? '';
        }
        if (staffJson['phone'] == null || staffJson['phone'].toString().isEmpty) {
          staffJson['phone'] = data['phone'] ?? data['phoneNumber'] ?? '';
        }
        if (staffJson['accountStatus'] == null || staffJson['accountStatus'].toString().isEmpty) {
          staffJson['accountStatus'] = 'ACTIVE';
        }
        if (staffJson['roles'] == null) {
          final r = data['role'] ?? data['roleId'] ?? 'STAFF';
          staffJson['roles'] = [r.toString()];
        }

        final staffMember = StaffMemberModel.fromJson(staffJson);
        return Right(staffMember);
      } else {
        throw ApiException(message: body is Map ? (body['message'] ?? 'Failed to create staff member') : 'Failed to create staff member');
      }
    } on Exception catch (e) {
      return Left(ErrorHandler.mapExceptionToFailure(e));
    }
  }

  @override
  Future<Either<Failure, void>> updateStaffMember(String id, Map<String, dynamic> data) async {
    try {
      final identityBaseUrl = _identityBaseUrl;
      final response = await apiClient.put(
        '$identityBaseUrl/users/$id',
        data: data,
      );
      
      if (response.statusCode == 200 || response.statusCode == 201 || response.statusCode == 204) {
        return const Right(null);
      } else {
        throw ApiException(message: 'Failed to update staff member');
      }
    } on Exception catch (e) {
      return Left(ErrorHandler.mapExceptionToFailure(e));
    }
  }

  @override
  Future<Either<Failure, void>> toggleStaffStatus(String id, bool isActive) async {
    try {
      final identityBaseUrl = _identityBaseUrl;
      final response = await apiClient.put(
        '$identityBaseUrl/users/$id/status',
        queryParameters: {'isActive': isActive},
      );
      
      final body = response.data;
      if (body != null && body['success'] == true) {
        return const Right(null);
      } else {
        throw ApiException(message: body['message'] ?? 'Failed to update staff status');
      }
    } on Exception catch (e) {
      return Left(ErrorHandler.mapExceptionToFailure(e));
    }
  }

  @override
  Future<Either<Failure, StaffStats>> getStaffStats() async {
    try {
      final identityBaseUrl = _identityBaseUrl;
      
      dynamic responseData;
      try {
        final response = await apiClient.get('$identityBaseUrl/users/stats');
        responseData = response.data;
      } catch (_) {
        final response = await apiClient.get('$identityBaseUrl/api/v1/users/stats');
        responseData = response.data;
      }
      
      final body = responseData;
      if (body != null && body['success'] == true && body['data'] != null) {
        final stats = StaffStats.fromJson(body['data']);
        return Right(stats);
      } else {
        throw ApiException(message: body?['message'] ?? 'Failed to load staff statistics');
      }
    } on Exception catch (e) {
      return Left(ErrorHandler.mapExceptionToFailure(e));
    }
  }

  @override
  Future<Either<Failure, StaffMember>> getStaffMemberById(String id) async {
    try {
      final identityBaseUrl = _identityBaseUrl;
      final response = await apiClient.get('$identityBaseUrl/users/$id');
      final body = response.data;
      if (body != null && body['data'] != null) {
        final staffMember = StaffMemberModel.fromJson(body['data']);
        return Right(staffMember);
      } else {
        throw ApiException(message: body?['message'] ?? 'Failed to load staff member details');
      }
    } on Exception catch (e) {
      return Left(ErrorHandler.mapExceptionToFailure(e));
    }
  }
}
