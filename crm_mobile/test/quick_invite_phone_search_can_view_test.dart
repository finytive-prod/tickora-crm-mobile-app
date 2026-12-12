import 'package:crm_mobile/blocs/leads_bloc.dart';
import 'package:crm_mobile/core/error/failure.dart';
import 'package:crm_mobile/core/network/api_client.dart';
import 'package:crm_mobile/core/services/privilege_service.dart';
import 'package:crm_mobile/injection/injection.dart';
import 'package:crm_mobile/models/dialpad_lead_search_result.dart';
import 'package:crm_mobile/models/lead.dart';
import 'package:crm_mobile/models/lead_detail.dart';
import 'package:crm_mobile/models/lead_filter_params.dart';
import 'package:crm_mobile/models/lead_form_layout.dart';
import 'package:crm_mobile/models/staff_user.dart';
import 'package:crm_mobile/repositories/leads_repository.dart';
import 'package:crm_mobile/repositories/settings_repository.dart';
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
import 'package:dartz/dartz.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logger/logger.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockSearchApiClient extends Fake implements ApiClient {
  String? lastGetUrl;
  Map<String, dynamic>? lastGetQuery;
  dynamic nextGetData;

  @override
  Future<Response> get(
    String url, {
    Map<String, dynamic>? queryParameters,
    Options? options,
    CancelToken? cancelToken,
    ProgressCallback? onReceiveProgress,
  }) async {
    lastGetUrl = url;
    lastGetQuery = queryParameters;
    return Response(
      requestOptions: RequestOptions(path: url),
      statusCode: 200,
      data: nextGetData ?? const {'data': {}},
    );
  }
}

class _StubLeadsRepo extends Fake implements LeadsRepository {
  DialpadLeadSearchResult nextSearchResult = DialpadLeadSearchResult(
    alreadyMapped: false,
  );
  int getLeadDetailsCalls = 0;

  @override
  Future<Either<Failure, DialpadLeadSearchResult>> searchLeadByNumber(
    String phoneNumber,
  ) async =>
      Right(nextSearchResult);

  @override
  Future<Either<Failure, LeadDetail>> getLeadDetails(String id) async {
    getLeadDetailsCalls++;
    return const Left(ServerFailure('Should not fetch details'));
  }

  @override
  Future<Either<Failure, List<Lead>>> getLeads(
    int page,
    int size, {
    String? statusId,
    bool? isActive,
    LeadFilterParams? filterParams,
    String? searchQuery,
  }) async =>
      const Right([]);

  @override
  Future<Either<Failure, List<StaffUser>>> getStaffUsers({
    String? search,
  }) async =>
      const Right([]);
}

class _StubSettingsRepo extends Fake implements SettingsRepository {
  @override
  Future<Either<Failure, LeadFormLayout>> getCustomFieldsForm() async =>
      const Left(ServerFailure('unused'));

  @override
  Future<Either<Failure, List<LeadStatus>>> getLeadStatuses() async =>
      const Right([]);

  @override
  Future<Either<Failure, List<LeadSource>>> getLeadSources() async =>
      const Right([
        LeadSource(
          id: 'src1',
          name: 'Website',
          category: 'ONLINE',
          description: '',
        ),
      ]);
}

LeadsBloc _createBloc(LeadsRepository leadsRepo, SettingsRepository settingsRepo) {
  return LeadsBloc(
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
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    dotenv.loadFromString(
      envString: 'BASE_URL=https://qa.69-46-84-35.sslip.io\n',
    );
    await sl.reset();
    LeadsBloc.clearCache();
  });

  tearDown(() async {
    await sl.reset();
    LeadsBloc.clearCache();
  });

  group('Quick Invite phone search & canView', () {
    test('searchLeadByNumber calls /leads/search/number and parses canView',
        () async {
      final client = _MockSearchApiClient()
        ..nextGetData = {
          'statusCode': 200,
          'success': true,
          'message': 'Lead search by number completed',
          'data': {
            'alreadyMapped': true,
            'leadId': '3fa85f64-5717-4562-b3fc-2c963f66afa6',
            'leadNumber': 'LD1733300001',
            'name': 'Raj Patel',
            'phone': '9876501215',
            'assignedToName': 'Owner One',
            'createdAt': '2026-12-04T16:00:00',
            'canView': true,
          },
        };
      final repo = LeadsRepositoryImpl(apiClient: client);

      final result = await repo.searchLeadByNumber('9876501215');

      expect(
        client.lastGetUrl,
        'https://qa.69-46-84-35.sslip.io/api/crm/lead-service/leads/search/number',
      );
      expect(client.lastGetQuery, {'phone': '9876501215'});
      expect(result.isRight(), isTrue);
      final parsed = result.getOrElse(() => throw StateError('unexpected'));
      expect(parsed.alreadyMapped, isTrue);
      expect(parsed.canView, isTrue);

      client.nextGetData = {
        'statusCode': 200,
        'success': true,
        'data': {
          'alreadyMapped': true,
          'leadId': '3fa85f64-5717-4562-b3fc-2c963f66afa6',
          'name': 'Raj Patel',
          'canView': false,
        },
      };
      final hidden = await repo.searchLeadByNumber('9876501215');
      expect(hidden.getOrElse(() => throw StateError('unexpected')).canView, isFalse);
    });

    Future<void> pumpQuickInviteWithSearch(
      WidgetTester tester,
      _StubLeadsRepo leadsRepo,
    ) async {
      final prefs = await SharedPreferences.getInstance();
      final settingsRepo = _StubSettingsRepo();
      sl.registerSingleton<SharedPreferences>(prefs);
      sl.registerSingleton<PrivilegeService>(
        PrivilegeService(apiClient: _MockSearchApiClient(), logger: Logger()),
      );
      sl.registerSingleton<LeadsRepository>(leadsRepo);
      sl.registerSingleton<SettingsRepository>(settingsRepo);

      final bloc = _createBloc(leadsRepo, settingsRepo);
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
    }

    testWidgets(
      'shows View Lead button when alreadyMapped is true and canView is true',
      (tester) async {
        final leadsRepo = _StubLeadsRepo()
          ..nextSearchResult = DialpadLeadSearchResult(
            alreadyMapped: true,
            leadId: '3fa85f64-5717-4562-b3fc-2c963f66afa6',
            name: 'Raj Patel',
            assignedToName: 'Owner One',
            createdAt: '2026-12-04T16:00:00',
            canView: true,
          );
        await pumpQuickInviteWithSearch(tester, leadsRepo);

        final phoneField = find.widgetWithText(TextFormField, 'Phone Number');
        await tester.enterText(phoneField, '9876501215');
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pumpAndSettle();

        expect(find.text('Lead Already Exists'), findsOneWidget);
        expect(find.text('View Lead'), findsOneWidget);
        expect(find.text('Invite'), findsNothing);
      },
    );

    testWidgets(
      'hides View Lead button and Invite when alreadyMapped is true and canView is false',
      (tester) async {
        final leadsRepo = _StubLeadsRepo()
          ..nextSearchResult = DialpadLeadSearchResult(
            alreadyMapped: true,
            leadId: '3fa85f64-5717-4562-b3fc-2c963f66afa6',
            name: 'Raj Patel',
            assignedToName: 'Owner One',
            canView: false,
          );
        await pumpQuickInviteWithSearch(tester, leadsRepo);

        final phoneField = find.widgetWithText(TextFormField, 'Phone Number');
        await tester.enterText(phoneField, '9876501215');
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pumpAndSettle();

        expect(find.text('Lead Already Exists'), findsOneWidget);
        expect(find.text('View Lead'), findsNothing);
        expect(find.text('Invite'), findsNothing);
        expect(leadsRepo.getLeadDetailsCalls, 0);
      },
    );

    testWidgets(
      'allows Invite when phone number is new (alreadyMapped is false)',
      (tester) async {
        final leadsRepo = _StubLeadsRepo()
          ..nextSearchResult = DialpadLeadSearchResult(
            alreadyMapped: false,
            canView: false,
          );
        await pumpQuickInviteWithSearch(tester, leadsRepo);

        final phoneField = find.widgetWithText(TextFormField, 'Phone Number');
        await tester.enterText(phoneField, '9876501299');
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pumpAndSettle();

        expect(find.text('Lead Already Exists'), findsNothing);
        expect(find.text('View Lead'), findsNothing);
        expect(find.text('Invite'), findsOneWidget);
      },
    );
  });
}
