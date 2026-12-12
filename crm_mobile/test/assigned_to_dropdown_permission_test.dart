import 'package:crm_mobile/blocs/leads_bloc.dart';
import 'package:crm_mobile/blocs/leads_event.dart';
import 'package:crm_mobile/core/error/failure.dart';
import 'package:crm_mobile/core/network/api_client.dart';
import 'package:crm_mobile/core/network/api_exception.dart';
import 'package:crm_mobile/core/services/privilege_service.dart';
import 'package:crm_mobile/core/utils/dropdown_cache_helper.dart';
import 'package:crm_mobile/injection/injection.dart';
import 'package:crm_mobile/models/lead.dart';
import 'package:crm_mobile/models/lead_form_layout.dart';
import 'package:crm_mobile/models/staff_user.dart';
import 'package:crm_mobile/repositories/leads_repository.dart';
import 'package:crm_mobile/repositories/settings_repository.dart';
import 'package:crm_mobile/screens/leads/add_lead_screen.dart';
import 'package:crm_mobile/screens/leads/quick_invite_screen.dart';
import 'package:crm_mobile/usecases/create_lead_usecase.dart';
import 'package:crm_mobile/usecases/get_custom_fields_usecase.dart';
import 'package:crm_mobile/usecases/get_lead_attachments_usecase.dart';
import 'package:crm_mobile/usecases/get_lead_audios_usecase.dart';
import 'package:crm_mobile/usecases/get_lead_audit_logs_usecase.dart';
import 'package:crm_mobile/usecases/get_lead_call_logs_usecase.dart';
import 'package:crm_mobile/usecases/get_lead_details_usecase.dart';
import 'package:crm_mobile/usecases/get_lead_priorities_usecase.dart';
import 'package:crm_mobile/usecases/get_lead_sources_usecase.dart';
import 'package:crm_mobile/usecases/get_lead_statuses_usecase.dart';
import 'package:crm_mobile/usecases/get_leads_usecase.dart';
import 'package:crm_mobile/usecases/get_staff_users_usecase.dart';
import 'package:crm_mobile/usecases/quick_invite_lead_usecase.dart';
import 'package:crm_mobile/usecases/search_leads_usecase.dart';
import 'package:crm_mobile/usecases/update_lead_active_status_usecase.dart';
import 'package:crm_mobile/usecases/update_lead_usecase.dart';
import 'package:crm_mobile/usecases/upload_lead_attachment_usecase.dart';
import 'package:crm_mobile/usecases/upload_lead_audio_usecase.dart';
import 'package:crm_mobile/widgets/custom_dropdown_field.dart';
import 'package:dartz/dartz.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logger/logger.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _DropdownApiClient extends Fake implements ApiClient {
  final Future<Response> Function(String url) onGet;
  final List<String> requestedUrls = [];

  _DropdownApiClient(this.onGet);

  @override
  Future<Response> get(
    String url, {
    Map<String, dynamic>? queryParameters,
    Options? options,
    CancelToken? cancelToken,
    ProgressCallback? onReceiveProgress,
  }) async {
    requestedUrls.add(url);
    return onGet(url);
  }
}

class _StubLeadsRepo extends Fake implements LeadsRepository {
  final List<StaffUser> dropdownUsers;
  _StubLeadsRepo(this.dropdownUsers);

  @override
  Future<Either<Failure, List<StaffUser>>> getStaffUsers({String? search}) async =>
      Right(dropdownUsers);

  @override
  Future<Either<Failure, List<String>>> getLeadPriorities() async =>
      const Right(['HIGH', 'MEDIUM', 'LOW']);
}

class _StubSettingsRepo extends Fake implements SettingsRepository {
  @override
  Future<Either<Failure, LeadFormLayout>> getCustomFieldsForm() async =>
      const Left(ServerFailure('unused'));

  @override
  Future<Either<Failure, List<LeadStatus>>> getLeadStatuses() async =>
      const Right([
        LeadStatus(
          id: 'st1',
          statusName: 'Fresh',
          color: '#3B82F6',
          isDefault: true,
          isClosed: false,
          displayOrder: 1,
        ),
      ]);

  @override
  Future<Either<Failure, List<LeadSource>>> getLeadSources() async =>
      const Right([
        LeadSource(id: 'src1', name: 'Website', category: 'ONLINE', description: ''),
      ]);
}

LeadsBloc _buildBloc(LeadsRepository leadsRepo, SettingsRepository settingsRepo) => LeadsBloc(
      getLeadsUseCase: GetLeadsUseCase(leadsRepo),
      getLeadStatusesUseCase: GetLeadStatusesUseCase(settingsRepo),
      getLeadSourcesUseCase: GetLeadSourcesUseCase(settingsRepo),
      getLeadPrioritiesUseCase: GetLeadPrioritiesUseCase(leadsRepo),
      getStaffUsersUseCase: GetStaffUsersUseCase(leadsRepo),
      getCustomFieldsUseCase: GetCustomFieldsUseCase(settingsRepo),
      createLeadUseCase: CreateLeadUseCase(leadsRepo),
      getLeadDetailsUseCase: GetLeadDetailsUseCase(leadsRepo),
      getLeadAuditLogsUseCase: GetLeadAuditLogsUseCase(leadsRepo),
      getLeadAttachmentsUseCase: GetLeadAttachmentsUseCase(leadsRepo),
      uploadLeadAttachmentUseCase: UploadLeadAttachmentUseCase(leadsRepo),
      getLeadAudiosUseCase: GetLeadAudiosUseCase(leadsRepo),
      getLeadCallLogsUseCase: GetLeadCallLogsUseCase(leadsRepo),
      uploadLeadAudioUseCase: UploadLeadAudioUseCase(leadsRepo),
      updateLeadUseCase: UpdateLeadUseCase(leadsRepo),
      searchLeadsUseCase: SearchLeadsUseCase(leadsRepo),
      updateLeadActiveStatusUseCase: UpdateLeadActiveStatusUseCase(leadsRepo),
      quickInviteLeadUseCase: QuickInviteLeadUseCase(leadsRepo),
    );

void main() {
  setUp(() {
    dotenv.loadFromString(envString: 'BASE_URL=https://qa.69-46-84-35.sslip.io\n');
  });

  tearDown(() async {
    LeadsBloc.clearCache();
    await sl.reset();
  });

  test('getStaffUsers uses /users/dropdown strictly and stops on empty 200 or 403', () async {
    final emptyClient = _DropdownApiClient((url) async {
      return Response(
        requestOptions: RequestOptions(path: url),
        statusCode: 200,
        data: {'success': true, 'data': []},
      );
    });
    final emptyRepo = LeadsRepositoryImpl(apiClient: emptyClient);
    final emptyRes = await emptyRepo.getStaffUsers();
    expect(emptyRes.getOrElse(() => [StaffUser(userId: 'bad', name: 'Bad')]), isEmpty);
    expect(emptyClient.requestedUrls, hasLength(1));
    expect(emptyClient.requestedUrls.first, endsWith('/users/dropdown'));

    final dtoClient = _DropdownApiClient((url) async {
      return Response(
        requestOptions: RequestOptions(path: url),
        statusCode: 200,
        data: {
          'success': true,
          'data': [
            {'userId': 'u2', 'firstName': 'Zara', 'lastName': 'Ali'},
            {'id': 'u1', 'userName': 'Arun Kumar'},
          ],
        },
      );
    });
    final dtoRepo = LeadsRepositoryImpl(apiClient: dtoClient);
    final dtoRes = await dtoRepo.getStaffUsers();
    final users = dtoRes.getOrElse(() => []);
    expect(users.map((e) => '${e.userId}:${e.name}'), ['u1:Arun Kumar', 'u2:Zara Ali']);

    final forbiddenClient = _DropdownApiClient((url) async {
      throw ApiException(message: 'Forbidden', statusCode: 403);
    });
    final forbiddenRepo = LeadsRepositoryImpl(apiClient: forbiddenClient);
    final forbiddenRes = await forbiddenRepo.getStaffUsers();
    expect(forbiddenRes.getOrElse(() => [StaffUser(userId: 'bad', name: 'Bad')]), isEmpty);
    expect(forbiddenClient.requestedUrls, hasLength(1));
    expect(forbiddenClient.requestedUrls.first, endsWith('/users/dropdown'));
  });

  testWidgets('QuickInviteScreen shows and enables Assigned To dropdown from /users/dropdown even without LEAD_ASSIGNMENTS privilege', (tester) async {
    SharedPreferences.setMockInitialValues({'userId': 'u1', 'userName': 'Admin User'});
    final prefs = await SharedPreferences.getInstance();
    await sl.reset();
    LeadsBloc.clearCache();
    sl.registerSingleton<SharedPreferences>(prefs);

    final priv = PrivilegeService(apiClient: _DropdownApiClient((_) async => Response(requestOptions: RequestOptions(path: ''), data: {})), logger: Logger());
    priv.setPrivileges(['LEAD_READ', 'LEAD_CREATE'], replace: true);
    sl.registerSingleton<PrivilegeService>(priv);

    final leadsRepo = _StubLeadsRepo([
      StaffUser(userId: 'u1', name: 'Admin User'),
      StaffUser(userId: 'u2', name: 'Staff Two'),
    ]);
    final settingsRepo = _StubSettingsRepo();
    sl.registerSingleton<LeadsRepository>(leadsRepo);
    sl.registerSingleton<GetStaffUsersUseCase>(GetStaffUsersUseCase(leadsRepo));
    sl.registerSingleton<GetLeadSourcesUseCase>(GetLeadSourcesUseCase(settingsRepo));

    final bloc = _buildBloc(leadsRepo, settingsRepo);
    addTearDown(bloc.close);

    await tester.pumpWidget(
      MaterialApp(
        home: BlocProvider<LeadsBloc>.value(value: bloc, child: const QuickInviteScreen()),
      ),
    );
    await tester.pumpAndSettle();

    final assignedDropdown = tester.widgetList<CustomDropdownField<String>>(
      find.byType(CustomDropdownField<String>),
    ).firstWhere((d) => d.label == 'Assigned To');

    expect(assignedDropdown.enabled, isTrue);
    expect(assignedDropdown.items.map((i) => i.value), ['u1', 'u2']);
  });

  testWidgets('AddLeadScreen keeps single self user disabled when /users/dropdown returns only 1 user, and enables all when multiple', (tester) async {
    SharedPreferences.setMockInitialValues({'userId': 'u1', 'userName': 'Staff One'});
    final prefs = await SharedPreferences.getInstance();
    await sl.reset();
    LeadsBloc.clearCache();
    sl.registerSingleton<SharedPreferences>(prefs);

    final priv = PrivilegeService(apiClient: _DropdownApiClient((_) async => Response(requestOptions: RequestOptions(path: ''), data: {})), logger: Logger());
    priv.setPrivileges(['LEAD_READ', 'LEAD_CREATE'], replace: true);
    sl.registerSingleton<PrivilegeService>(priv);

    final singleRepo = _StubLeadsRepo([StaffUser(userId: 'u1', name: 'Staff One')]);
    final settingsRepo = _StubSettingsRepo();
    sl.registerSingleton<GetStaffUsersUseCase>(GetStaffUsersUseCase(singleRepo));

    final bloc = _buildBloc(singleRepo, settingsRepo);
    addTearDown(bloc.close);

    await tester.pumpWidget(
      MaterialApp(
        home: BlocProvider<LeadsBloc>.value(value: bloc, child: const AddLeadScreen()),
      ),
    );
    await tester.pumpAndSettle();

    final singleDropdown = tester.widgetList<CustomDropdownField<String>>(
      find.byType(CustomDropdownField<String>),
    ).firstWhere((d) => d.label == 'Assigned To');
    expect(singleDropdown.enabled, isFalse);
    expect(singleDropdown.items.map((i) => i.value), ['u1']);

    await sl.unregister<GetStaffUsersUseCase>();
    LeadsBloc.clearCache();
    final multiRepo = _StubLeadsRepo([
      StaffUser(userId: 'u1', name: 'Staff One'),
      StaffUser(userId: 'u2', name: 'Staff Two'),
    ]);
    sl.registerSingleton<GetStaffUsersUseCase>(GetStaffUsersUseCase(multiRepo));
    final bloc2 = _buildBloc(multiRepo, settingsRepo);
    addTearDown(bloc2.close);

    await tester.pumpWidget(
      MaterialApp(
        home: BlocProvider<LeadsBloc>.value(
          value: bloc2,
          child: const AddLeadScreen(key: ValueKey('multi')),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final multiDropdown = tester.widgetList<CustomDropdownField<String>>(
      find.byType(CustomDropdownField<String>),
    ).firstWhere((d) => d.label == 'Assigned To');
    expect(multiDropdown.enabled, isTrue);
    expect(multiDropdown.items.map((i) => i.value), ['u1', 'u2']);
  });

  testWidgets('QuickInviteScreen ignores stale LeadsBloc owners and does not fabricate hardcoded users when backend returns empty', (tester) async {
    SharedPreferences.setMockInitialValues({'userId': 'u-curr', 'userName': 'Current User'});
    final prefs = await SharedPreferences.getInstance();
    await sl.reset();
    LeadsBloc.clearCache();
    sl.registerSingleton<SharedPreferences>(prefs);

    final priv = PrivilegeService(
      apiClient: _DropdownApiClient((_) async => Response(requestOptions: RequestOptions(path: ''), data: {})),
      logger: Logger(),
    );
    priv.setPrivileges(['LEAD_READ', 'LEAD_CREATE'], replace: true);
    sl.registerSingleton<PrivilegeService>(priv);

    final otherOrgRepo = _StubLeadsRepo([
      StaffUser(userId: 'other-org-u', name: 'Other Org Staff'),
    ]);
    final currentOrgRepo = _StubLeadsRepo([
      StaffUser(userId: 'org-u1', name: 'Org Staff One'),
      StaffUser(userId: 'org-u2', name: 'Org Staff Two'),
    ]);
    final settingsRepo = _StubSettingsRepo();

    final staleBloc = _buildBloc(otherOrgRepo, settingsRepo);
    addTearDown(staleBloc.close);
    await tester.runAsync(() async {
      staleBloc.add(const FetchStaffUsers());
      await Future<void>.delayed(const Duration(milliseconds: 10));
    });

    sl.registerSingleton<LeadsRepository>(currentOrgRepo);
    sl.registerSingleton<GetStaffUsersUseCase>(GetStaffUsersUseCase(currentOrgRepo));
    sl.registerSingleton<GetLeadSourcesUseCase>(GetLeadSourcesUseCase(settingsRepo));

    await tester.pumpWidget(
      MaterialApp(
        home: BlocProvider<LeadsBloc>.value(value: staleBloc, child: const QuickInviteScreen()),
      ),
    );
    await tester.pumpAndSettle();

    final assigned = tester.widgetList<CustomDropdownField<String>>(
      find.byType(CustomDropdownField<String>),
    ).firstWhere((d) => d.label == 'Assigned To');
    expect(assigned.items.map((i) => i.value), ['org-u1', 'org-u2']);
    expect(find.text('Other Org Staff'), findsNothing);

    // When backend /users/dropdown returns empty [], UI must show empty list without fabricating 'Me' / 'Assigned Staff'
    await sl.unregister<GetStaffUsersUseCase>();
    await sl.unregister<LeadsRepository>();
    final emptyRepo = _StubLeadsRepo([]);
    sl.registerSingleton<LeadsRepository>(emptyRepo);
    sl.registerSingleton<GetStaffUsersUseCase>(GetStaffUsersUseCase(emptyRepo));

    await tester.pumpWidget(
      MaterialApp(
        home: BlocProvider<LeadsBloc>.value(
          value: staleBloc,
          child: const QuickInviteScreen(key: ValueKey('empty-dropdown')),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final emptyAssigned = tester.widgetList<CustomDropdownField<String>>(
      find.byType(CustomDropdownField<String>),
    ).firstWhere((d) => d.label == 'Assigned To');
    expect(emptyAssigned.items, isEmpty);
    expect(emptyAssigned.enabled, isFalse);
  });

  testWidgets(
    'QuickInviteScreen pre-populates cached staff on low network and clears cache cleanly',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'userId': 'u1',
        'userName': 'Alice',
        'organizationId': 'org-low-net',
      });
      final prefs = await SharedPreferences.getInstance();
      await sl.reset();
      LeadsBloc.clearCache();
      sl.registerSingleton<SharedPreferences>(prefs);

      final priv = PrivilegeService(
        apiClient: _DropdownApiClient((_) async => Response(requestOptions: RequestOptions(path: ''), data: {})),
        logger: Logger(),
      );
      priv.setPrivileges(['LEAD_READ', 'LEAD_CREATE', 'LEAD_ASSIGN'], replace: true);
      sl.registerSingleton<PrivilegeService>(priv);

      await DropdownCacheHelper.saveCachedOwners([
        StaffUser(userId: 'u1', name: 'Alice'),
        StaffUser(userId: 'u2', name: 'Bob'),
      ]);

      final failingRepo = _SwitchableDropdownLeadsRepo(
        const Left(ServerFailure('Connection timed out')),
      );
      final settingsRepo = _StubSettingsRepo();
      sl.registerSingleton<LeadsRepository>(failingRepo);
      sl.registerSingleton<GetStaffUsersUseCase>(GetStaffUsersUseCase(failingRepo));
      sl.registerSingleton<GetLeadSourcesUseCase>(GetLeadSourcesUseCase(settingsRepo));

      final bloc = _buildBloc(failingRepo, settingsRepo);
      addTearDown(bloc.close);

      await tester.pumpWidget(
        MaterialApp(
          home: BlocProvider<LeadsBloc>.value(
            value: bloc,
            child: const QuickInviteScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Tap to load staff'), findsNothing);
      final assigned = tester.widgetList<CustomDropdownField<String>>(
        find.byType(CustomDropdownField<String>),
      ).firstWhere((d) => d.label == 'Assigned To');
      expect(assigned.enabled, isTrue);
      expect(assigned.items.map((i) => i.value), ['u1', 'u2']);

      await DropdownCacheHelper.clear();
      expect(DropdownCacheHelper.loadCachedOwners(), isEmpty);
      expect(DropdownCacheHelper.loadCachedSources(), isEmpty);
    },
  );

  testWidgets(
    'QuickInviteScreen shows Tap to load staff on network failure and recovers on tap',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'userId': 'u1',
        'userName': 'Alice',
        'organizationId': 'org-retry',
      });
      final prefs = await SharedPreferences.getInstance();
      await sl.reset();
      LeadsBloc.clearCache();
      await DropdownCacheHelper.clear();
      sl.registerSingleton<SharedPreferences>(prefs);

      final priv = PrivilegeService(
        apiClient: _DropdownApiClient((_) async => Response(requestOptions: RequestOptions(path: ''), data: {})),
        logger: Logger(),
      );
      priv.setPrivileges(['LEAD_READ', 'LEAD_CREATE', 'LEAD_ASSIGN'], replace: true);
      sl.registerSingleton<PrivilegeService>(priv);

      final switchRepo = _SwitchableDropdownLeadsRepo(
        const Left(ServerFailure('Connection timed out')),
      );
      final settingsRepo = _StubSettingsRepo();
      sl.registerSingleton<LeadsRepository>(switchRepo);
      sl.registerSingleton<GetStaffUsersUseCase>(GetStaffUsersUseCase(switchRepo));
      sl.registerSingleton<GetLeadSourcesUseCase>(GetLeadSourcesUseCase(settingsRepo));

      final bloc = _buildBloc(switchRepo, settingsRepo);
      addTearDown(bloc.close);

      await tester.pumpWidget(
        MaterialApp(
          home: BlocProvider<LeadsBloc>.value(
            value: bloc,
            child: const QuickInviteScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Tap to load staff'), findsOneWidget);

      switchRepo.nextResult = Right([
        StaffUser(userId: 'u1', name: 'Alice'),
        StaffUser(userId: 'u2', name: 'Bob'),
      ]);
      await tester.tap(find.text('Tap to load staff'));
      await tester.pumpAndSettle();

      expect(find.text('Tap to load staff'), findsNothing);
      final assigned = tester.widgetList<CustomDropdownField<String>>(
        find.byType(CustomDropdownField<String>),
      ).firstWhere((d) => d.label == 'Assigned To');
      expect(assigned.items.map((i) => i.value), ['u1', 'u2']);
    },
  );

  testWidgets(
    'QuickInviteScreen header refresh button fetches recent data for both Lead Source and Assigned To',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'userId': 'u1',
        'userName': 'Alice',
        'organizationId': 'org-manual-refresh',
      });
      final prefs = await SharedPreferences.getInstance();
      await sl.reset();
      LeadsBloc.clearCache();
      await DropdownCacheHelper.clear();
      sl.registerSingleton<SharedPreferences>(prefs);

      final priv = PrivilegeService(
        apiClient: _DropdownApiClient((_) async => Response(requestOptions: RequestOptions(path: ''), data: {})),
        logger: Logger(),
      );
      priv.setPrivileges(['LEAD_READ', 'LEAD_CREATE', 'LEAD_ASSIGN'], replace: true);
      sl.registerSingleton<PrivilegeService>(priv);

      final switchLeadsRepo = _SwitchableDropdownLeadsRepo(
        Right([StaffUser(userId: 'u1', name: 'Alice')]),
      );
      final switchSettingsRepo = _SwitchableSettingsDropdownRepo(
        const Right([
          LeadSource(id: 's1', name: 'Website', category: 'ONLINE', description: ''),
        ]),
      );
      sl.registerSingleton<LeadsRepository>(switchLeadsRepo);
      sl.registerSingleton<GetStaffUsersUseCase>(GetStaffUsersUseCase(switchLeadsRepo));
      sl.registerSingleton<GetLeadSourcesUseCase>(GetLeadSourcesUseCase(switchSettingsRepo));

      final bloc = _buildBloc(switchLeadsRepo, switchSettingsRepo);
      addTearDown(bloc.close);

      await tester.pumpWidget(
        MaterialApp(
          home: BlocProvider<LeadsBloc>.value(
            value: bloc,
            child: const QuickInviteScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Update backend data while QuickInviteScreen is already open.
      switchSettingsRepo.nextSources = const Right([
        LeadSource(id: 's1', name: 'Website', category: 'ONLINE', description: ''),
        LeadSource(id: 's2', name: 'Referral', category: 'PARTNER', description: ''),
      ]);
      switchLeadsRepo.nextResult = Right([
        StaffUser(userId: 'u1', name: 'Alice'),
        StaffUser(userId: 'u2', name: 'Bob'),
      ]);

      await tester.tap(find.byTooltip('Refresh dropdowns'));
      await tester.pumpAndSettle();

      final dropdowns = tester.widgetList<CustomDropdownField<String>>(
        find.byType(CustomDropdownField<String>),
      ).toList();
      final sourceDropdown = dropdowns.firstWhere((d) => d.label == 'Lead Source');
      final assignedDropdown = dropdowns.firstWhere((d) => d.label == 'Assigned To');

      expect(sourceDropdown.items.map((i) => i.value), ['s1', 's2']);
      expect(assignedDropdown.items.map((i) => i.value), ['u1', 'u2']);
      expect(
        DropdownCacheHelper.loadCachedSources().map((s) => s.id),
        ['s1', 's2'],
      );
      expect(
        DropdownCacheHelper.loadCachedOwners().map((u) => u.userId),
        ['u1', 'u2'],
      );
    },
  );
}

class _SwitchableSettingsDropdownRepo extends _StubSettingsRepo {
  Either<Failure, List<LeadSource>> nextSources;

  _SwitchableSettingsDropdownRepo(this.nextSources);

  @override
  Future<Either<Failure, List<LeadSource>>> getLeadSources() async =>
      nextSources;
}

class _SwitchableDropdownLeadsRepo extends _StubLeadsRepo {
  Either<Failure, List<StaffUser>> nextResult;

  _SwitchableDropdownLeadsRepo(this.nextResult) : super(const []);

  @override
  Future<Either<Failure, List<StaffUser>>> getStaffUsers({String? search}) async =>
      nextResult;
}
