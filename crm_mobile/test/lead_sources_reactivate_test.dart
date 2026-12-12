import 'package:crm_mobile/blocs/settings_bloc.dart';
import 'package:crm_mobile/core/error/failure.dart';
import 'package:crm_mobile/core/network/api_client.dart';
import 'package:crm_mobile/injection/injection.dart';
import 'package:crm_mobile/models/lead.dart';
import 'package:crm_mobile/repositories/settings_repository.dart';
import 'package:crm_mobile/screens/settings/lead_sources_screen.dart';
import 'package:crm_mobile/usecases/create_custom_fields_usecase.dart';
import 'package:crm_mobile/usecases/create_lead_source_usecase.dart';
import 'package:crm_mobile/usecases/create_lead_status_usecase.dart';
import 'package:crm_mobile/usecases/create_role_usecase.dart';
import 'package:crm_mobile/usecases/delete_lead_source_usecase.dart';
import 'package:crm_mobile/usecases/get_custom_field_types_usecase.dart';
import 'package:crm_mobile/usecases/get_custom_fields_list_usecase.dart';
import 'package:crm_mobile/usecases/get_lead_source_categories_usecase.dart';
import 'package:crm_mobile/usecases/get_lead_sources_usecase.dart';
import 'package:crm_mobile/usecases/get_lead_statuses_usecase.dart';
import 'package:crm_mobile/usecases/get_permission_modules_usecase.dart';
import 'package:crm_mobile/usecases/get_role_details_usecase.dart';
import 'package:crm_mobile/usecases/get_roles_dropdown_usecase.dart';
import 'package:crm_mobile/usecases/reorder_lead_status_usecase.dart';
import 'package:crm_mobile/usecases/reorder_role_priority_usecase.dart';
import 'package:crm_mobile/usecases/set_default_lead_status_usecase.dart';
import 'package:crm_mobile/usecases/update_custom_fields_usecase.dart';
import 'package:crm_mobile/usecases/update_lead_source_usecase.dart';
import 'package:crm_mobile/usecases/update_role_usecase.dart';
import 'package:dartz/dartz.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _RecordingPutApiClient extends Fake implements ApiClient {
  String? lastPutUrl;
  dynamic lastPutData;

  @override
  Future<Response<dynamic>> put(
    String url, {
    dynamic data,
    Map<String, dynamic>? queryParameters,
    Options? options,
    CancelToken? cancelToken,
    ProgressCallback? onSendProgress,
    ProgressCallback? onReceiveProgress,
  }) async {
    lastPutUrl = url;
    lastPutData = data;
    return Response<dynamic>(
      requestOptions: RequestOptions(path: url),
      statusCode: 200,
      data: const {
        'statusCode': 200,
        'success': true,
        'message': 'Lead source updated successfully',
        'data': {
          'id': '8f85f102-79d8-4710-af55-066a87c1c31f',
          'name': 'insta',
          'category': 'SOCIAL_MEDIA',
          'description': '',
          'active': true,
          'isDefault': false,
        },
      },
    );
  }
}

class _StubSettingsRepo extends Fake implements SettingsRepository {
  bool reactivated = false;
  String? updatedId;
  Map<String, dynamic>? updatedPayload;

  @override
  Future<Either<Failure, List<LeadSource>>> getLeadSources() async => Right([
        const LeadSource(
          id: 'src-active',
          name: 'Website',
          category: 'DIGITAL',
          description: 'Web form',
          active: true,
        ),
        LeadSource(
          id: '8f85f102-79d8-4710-af55-066a87c1c31f',
          name: 'insta',
          category: 'SOCIAL_MEDIA',
          description: '',
          active: reactivated,
        ),
      ]);

  @override
  Future<Either<Failure, List<String>>> getLeadSourceCategories() async =>
      const Right(['SOCIAL_MEDIA', 'DIGITAL']);

  @override
  Future<Either<Failure, void>> updateLeadSource(
    String id,
    Map<String, dynamic> sourceData,
  ) async {
    updatedId = id;
    updatedPayload = Map<String, dynamic>.from(sourceData);
    reactivated = sourceData['active'] == true;
    return const Right(null);
  }
}

SettingsBloc _buildSettingsBloc(SettingsRepository repo) => SettingsBloc(
      getCustomFieldsListUseCase: GetCustomFieldsListUseCase(repo),
      createCustomFieldsUseCase: CreateCustomFieldsUseCase(repo),
      getCustomFieldTypesUseCase: GetCustomFieldTypesUseCase(repo),
      getLeadStatusesUseCase: GetLeadStatusesUseCase(repo),
      getLeadSourcesUseCase: GetLeadSourcesUseCase(repo),
      updateCustomFieldsUseCase: UpdateCustomFieldsUseCase(repo),
      reorderLeadStatusUseCase: ReorderLeadStatusUseCase(repo),
      setDefaultLeadStatusUseCase: SetDefaultLeadStatusUseCase(repo),
      createLeadStatusUseCase: CreateLeadStatusUseCase(repo),
      createLeadSourceUseCase: CreateLeadSourceUseCase(repo),
      updateLeadSourceUseCase: UpdateLeadSourceUseCase(repo),
      deleteLeadSourceUseCase: DeleteLeadSourceUseCase(repo),
      getLeadSourceCategoriesUseCase: GetLeadSourceCategoriesUseCase(repo),
      getPermissionModulesUseCase: GetPermissionModulesUseCase(repo),
      getRolesDropdownUseCase: GetRolesDropdownUseCase(repo),
      getRoleDetailsUseCase: GetRoleDetailsUseCase(repo),
      createRoleUseCase: CreateRoleUseCase(repo),
      updateRoleUseCase: UpdateRoleUseCase(repo),
      reorderRolePriorityUseCase: ReorderRolePriorityUseCase(repo),
    );

void main() {
  tearDown(() async => await sl.reset());

  test('SettingsRepositoryImpl.updateLeadSource calls PUT /lead-settings/sources/<id>', () async {
    final api = _RecordingPutApiClient();
    final repo = SettingsRepositoryImpl(apiClient: api);

    final res = await repo.updateLeadSource(
      '8f85f102-79d8-4710-af55-066a87c1c31f',
      const {
        'name': 'insta',
        'category': 'SOCIAL_MEDIA',
        'description': '',
        'active': true,
      },
    );

    expect(res.isRight(), isTrue);
    expect(
      api.lastPutUrl,
      endsWith('/lead-settings/sources/8f85f102-79d8-4710-af55-066a87c1c31f'),
    );
    expect(api.lastPutData['active'], true);
  });

  testWidgets('LeadSourcesScreen hides delete for inactive and reactivates on confirmation', (tester) async {
    final repo = _StubSettingsRepo();
    sl.registerFactory<SettingsBloc>(() => _buildSettingsBloc(repo));

    await tester.pumpWidget(const MaterialApp(home: LeadSourcesScreen()));
    await tester.pumpAndSettle();

    expect(find.text('Website'), findsOneWidget);
    expect(find.text('insta'), findsOneWidget);
    expect(find.text('Active'), findsOneWidget);
    expect(find.text('Inactive'), findsOneWidget);
    // Only the active source ('Website') shows a delete button
    expect(find.byIcon(Icons.delete_outline), findsOneWidget);

    await tester.tap(find.text('Inactive'));
    await tester.pumpAndSettle();

    expect(find.text('Reactivate Lead Source'), findsOneWidget);
    await tester.tap(find.text('Reactivate'));
    await tester.pumpAndSettle();

    expect(repo.updatedId, '8f85f102-79d8-4710-af55-066a87c1c31f');
    expect(repo.updatedPayload?['active'], true);
    expect(repo.updatedPayload?['name'], 'insta');
    expect(find.text('Inactive'), findsNothing);
    expect(find.text('Active'), findsNWidgets(2));
    expect(find.byIcon(Icons.delete_outline), findsNWidgets(2));
  });
}
