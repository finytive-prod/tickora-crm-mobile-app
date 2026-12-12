import 'package:crm_mobile/blocs/leads_bloc.dart';
import 'package:crm_mobile/blocs/leads_state.dart';
import 'package:crm_mobile/core/error/failure.dart';
import 'package:crm_mobile/core/network/api_client.dart';
import 'package:crm_mobile/core/services/privilege_service.dart';
import 'package:crm_mobile/injection/injection.dart';
import 'package:crm_mobile/models/activity_lead.dart';
import 'package:crm_mobile/models/attachment.dart';
import 'package:crm_mobile/models/lead.dart';
import 'package:crm_mobile/models/lead_audio.dart';
import 'package:crm_mobile/models/lead_call_log.dart';
import 'package:crm_mobile/models/lead_detail.dart';
import 'package:crm_mobile/models/lead_filter_params.dart';
import 'package:crm_mobile/models/lead_form_layout.dart';
import 'package:crm_mobile/models/staff_user.dart';
import 'package:crm_mobile/repositories/leads_repository.dart';
import 'package:crm_mobile/repositories/settings_repository.dart';
import 'package:crm_mobile/screens/leads/lead_details_screen.dart';
import 'package:crm_mobile/screens/leads/widgets/lead_documents_tab.dart';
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

class _StubApiClient extends Fake implements ApiClient {
  @override
  Future<Response> get(
    String url, {
    Map<String, dynamic>? queryParameters,
    Options? options,
    CancelToken? cancelToken,
    ProgressCallback? onReceiveProgress,
  }) async =>
      Response(
        requestOptions: RequestOptions(path: url),
        statusCode: 200,
        data: const {'data': []},
      );
}

class _StubLeadsRepo extends Fake implements LeadsRepository {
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

  @override
  Future<Either<Failure, LeadDetail>> getLeadDetails(String id) async =>
      const Left(ServerFailure('unused'));

  @override
  Future<Either<Failure, AuditLogResponse>> getLeadAuditLogs(
    String id, {
    int page = 0,
    int size = 20,
  }) async =>
      const Right(
        AuditLogResponse(content: [], totalPages: 0, totalElements: 0),
      );

  @override
  Future<Either<Failure, List<Attachment>>> getLeadAttachments(
    String id,
  ) async =>
      const Right([]);

  @override
  Future<Either<Failure, List<LeadAudio>>> getLeadAudios(String leadId) async =>
      const Right([]);

  @override
  Future<Either<Failure, LeadCallLogResponse>> getLeadCallLogs(
    String leadId,
  ) async =>
      const Right(
        LeadCallLogResponse(
          totalCalls: 0,
          totalInboundCalls: 0,
          totalOutboundCalls: 0,
          totalMissedCalls: 0,
          totalDuration: 0,
          callHistory: [],
        ),
      );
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
      const Right([]);
}

LeadsBloc _buildBloc(LeadsRepository leadsRepo, SettingsRepository settingsRepo) {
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

const _sampleLeadDetail = LeadDetail(
  id: 'lead-1',
  leadNumber: 'LD-1',
  firstName: 'John',
  lastName: 'Doe',
  companyName: 'Acme',
  email: 'john@example.com',
  phone: '9876543210',
);

void main() {
  late PrivilegeService privilegeService;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    dotenv.loadFromString(
      envString: 'BASE_URL=https://qa.69-46-84-35.sslip.io\n',
    );
    await sl.reset();
    LeadsBloc.clearCache();

    final prefs = await SharedPreferences.getInstance();
    privilegeService = PrivilegeService(
      apiClient: _StubApiClient(),
      logger: Logger(),
    );
    sl.registerSingleton<SharedPreferences>(prefs);
    sl.registerSingleton<PrivilegeService>(privilegeService);
    sl.registerSingleton<LeadsRepository>(_StubLeadsRepo());
    sl.registerSingleton<SettingsRepository>(_StubSettingsRepo());
  });

  tearDown(() async {
    await sl.reset();
    LeadsBloc.clearCache();
  });

  group('LEAD_DELETE privilege gating', () {
    testWidgets(
      'hides 3-dot deactivate menu when LEAD_DELETE privilege is absent and shows it when present',
      (tester) async {
        privilegeService.setPrivileges(['LEAD_READ', 'LEAD_UPDATE'], replace: true);

        final bloc = _buildBloc(sl<LeadsRepository>(), sl<SettingsRepository>());
        addTearDown(bloc.close);

        await tester.pumpWidget(
          MaterialApp(
            home: BlocProvider<LeadsBloc>.value(
              value: bloc,
              child: const LeadDetailsView(leadId: 'lead-1'),
            ),
          ),
        );
        await tester.pump();

        expect(find.byIcon(Icons.more_vert), findsNothing);
        expect(find.byIcon(Icons.edit_outlined), findsOneWidget);

        privilegeService.setPrivileges(
          ['LEAD_READ', 'LEAD_UPDATE', 'LEAD_DELETE'],
          replace: true,
        );
        await tester.pumpWidget(
          MaterialApp(
            home: BlocProvider<LeadsBloc>.value(
              value: bloc,
              child: const LeadDetailsView(leadId: 'lead-1', key: ValueKey('with-del')),
            ),
          ),
        );
        await tester.pump();

        expect(find.byIcon(Icons.more_vert), findsOneWidget);
        await tester.tap(find.byIcon(Icons.more_vert));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.text('Deactivate Lead'), findsOneWidget);
      },
    );

    testWidgets(
      'hides document delete icon without LEAD_DELETE and allows delete dialog with LEAD_DELETE',
      (tester) async {
        final bloc = _buildBloc(sl<LeadsRepository>(), sl<SettingsRepository>());
        addTearDown(bloc.close);

        final state = LeadDetailsLoaded(
          _sampleLeadDetail,
          attachments: [
            Attachment(
              id: 'att-1',
              leadId: 'lead-1',
              fileName: 'proposal.pdf',
              fileType: 'PDF',
              filePath: 'https://example.com/proposal.pdf',
              createdAt: DateTime(2026, 12, 4),
            ),
          ],
        );

        privilegeService.setPrivileges(['LEAD_READ'], replace: true);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BlocProvider<LeadsBloc>.value(
                value: bloc,
                child: LeadDocumentsTab(state: state),
              ),
            ),
          ),
        );
        await tester.pump();

        expect(find.text('proposal.pdf'), findsOneWidget);
        expect(find.byIcon(Icons.download_rounded), findsOneWidget);
        expect(find.byIcon(Icons.delete_outline_rounded), findsNothing);

        privilegeService.setPrivileges(['LEAD_READ', 'LEAD_DELETE'], replace: true);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BlocProvider<LeadsBloc>.value(
                value: bloc,
                child: LeadDocumentsTab(
                  key: const ValueKey('docs-with-delete'),
                  state: state,
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        expect(find.byIcon(Icons.delete_outline_rounded), findsOneWidget);
        await tester.tap(find.byIcon(Icons.delete_outline_rounded));
        await tester.pumpAndSettle();

        expect(find.text('Delete Document'), findsOneWidget);
      },
    );

    testWidgets(
      'hides 3-dot deactivate menu and document delete icon for ADMIN role when LEAD_DELETE is absent',
      (tester) async {
        final prefs = sl<SharedPreferences>();
        await prefs.setString('userRole', 'ADMIN');
        privilegeService.setPrivileges(['ADMIN', 'LEAD_READ', 'LEAD_UPDATE'], replace: true);

        final bloc = _buildBloc(sl<LeadsRepository>(), sl<SettingsRepository>());
        addTearDown(bloc.close);

        await tester.pumpWidget(
          MaterialApp(
            home: BlocProvider<LeadsBloc>.value(
              value: bloc,
              child: const LeadDetailsView(leadId: 'lead-1'),
            ),
          ),
        );
        await tester.pump();

        expect(find.byIcon(Icons.more_vert), findsNothing);
        expect(find.byIcon(Icons.edit_outlined), findsOneWidget);

        final state = LeadDetailsLoaded(
          _sampleLeadDetail,
          attachments: [
            Attachment(
              id: 'att-1',
              leadId: 'lead-1',
              fileName: 'proposal.pdf',
              fileType: 'PDF',
              filePath: 'https://example.com/proposal.pdf',
              createdAt: DateTime(2026, 12, 4),
            ),
          ],
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BlocProvider<LeadsBloc>.value(
                value: bloc,
                child: LeadDocumentsTab(state: state),
              ),
            ),
          ),
        );
        await tester.pump();

        expect(find.byIcon(Icons.delete_outline_rounded), findsNothing);
      },
    );

    testWidgets(
      'LeadDetailModel parses createdByName and LeadDetailsView renders Created By with Created At',
      (tester) async {
        final detail = LeadDetailModel.fromJson({
          'id': '4596426d-2d7d-43f4-9403-cc9118071911',
          'leadNumber': 'LD070845',
          'firstName': 'quick',
          'lastName': 'call user',
          'phone': '9791158153',
          'ownerUserId': '08e7feb4-a25d-4fa5-a9a9-d85977ee76bc',
          'ownerUserName': 'Lisha preethi',
          'createdBy': '08e7feb4-a25d-4fa5-a9a9-d85977ee76bc',
          'createdByName': 'Lisha preethi',
          'createdAt': '2026-12-08T18:51:05.949776',
        });
        expect(detail.createdByName, 'Lisha preethi');

        final bloc = _buildBloc(_StubLeadsRepo(), _StubSettingsRepo());
        addTearDown(bloc.close);
        bloc.emit(LeadDetailsLoaded(detail));

        await tester.pumpWidget(
          MaterialApp(
            home: BlocProvider<LeadsBloc>.value(
              value: bloc,
              child: LeadDetailsView(leadId: detail.id),
            ),
          ),
        );
        await tester.pump();

        expect(find.text('Created At', skipOffstage: false), findsOneWidget);
        expect(find.text('Created By', skipOffstage: false), findsOneWidget);
        expect(find.text('Lisha preethi', skipOffstage: false), findsAtLeastNWidgets(2));
        await tester.pump(const Duration(seconds: 3));
      },
    );
  });
}
