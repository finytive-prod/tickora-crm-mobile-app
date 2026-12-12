import 'dart:async';
import 'package:dartz/dartz.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logger/logger.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:crm_mobile/blocs/leads_bloc.dart';
import 'package:crm_mobile/core/error/failure.dart';
import 'package:crm_mobile/core/network/api_client.dart';
import 'package:crm_mobile/core/services/privilege_service.dart';
import 'package:crm_mobile/core/theme/app_colors.dart';
import 'package:crm_mobile/injection/injection.dart';
import 'package:crm_mobile/models/lead.dart';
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
import 'package:crm_mobile/widgets/custom_dropdown_field.dart';

class _DummyApiClient extends Fake implements ApiClient {
  @override
  Future<Response> get(
    String url, {
    Map<String, dynamic>? queryParameters,
    Options? options,
    CancelToken? cancelToken,
    ProgressCallback? onReceiveProgress,
  }) async {
    return Response(requestOptions: RequestOptions(path: url), data: {});
  }
}

class _FakeLeadsRepo extends Fake implements LeadsRepository {
  @override
  Future<Either<Failure, List<StaffUser>>> getStaffUsers({String? search}) async {
    return Right([
      StaffUser(userId: 'u1', name: 'Mohamed Hussain'),
      StaffUser(userId: 'u2', name: 'Asha'),
    ]);
  }
}

class _FakeSettingsRepo extends Fake implements SettingsRepository {
  int blocSourcesCalls = 0;

  @override
  Future<Either<Failure, List<LeadStatus>>> getLeadStatuses() async {
    return const Right([
      LeadStatus(
        id: 'st1',
        statusName: 'Fresh',
        color: '#3B82F6',
        isDefault: true,
        isClosed: false,
        displayOrder: 0,
      ),
    ]);
  }

  @override
  Future<Either<Failure, List<LeadSource>>> getLeadSources() async {
    blocSourcesCalls++;
    // Simulate LeadsBloc source fetch failing while direct usecase succeeds
    return const Left(ServerFailure('bloc failure'));
  }
}

class _DirectSuccessGetLeadSourcesUseCase extends GetLeadSourcesUseCase {
  _DirectSuccessGetLeadSourcesUseCase(super.repository);

  int directCalls = 0;

  @override
  Future<Either<Failure, List<LeadSource>>> call() async {
    directCalls++;
    return const Right([
      LeadSource(id: 'src1', name: 'Website', category: 'ONLINE', description: ''),
      LeadSource(id: 'src2', name: 'Walk-in', category: 'OFFLINE', description: ''),
    ]);
  }
}

class _DelayedGetLeadSourcesUseCase extends GetLeadSourcesUseCase {
  final Completer<Either<Failure, List<LeadSource>>> completer;

  _DelayedGetLeadSourcesUseCase(super.repository, this.completer);

  @override
  Future<Either<Failure, List<LeadSource>>> call() => completer.future;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await sl.reset();
    SharedPreferences.setMockInitialValues({
      'userId': 'u1',
      'userName': 'Mohamed Hussain',
    });
    final prefs = await SharedPreferences.getInstance();
    sl.registerSingleton<SharedPreferences>(prefs);

    final priv = PrivilegeService(
      apiClient: _DummyApiClient(),
      logger: Logger(),
    );
    priv.setPrivileges(['LEAD_CREATE', 'LEAD_ASSIGNMENTS_READ'], replace: true);
    sl.registerSingleton<PrivilegeService>(priv);

    final leadsRepo = _FakeLeadsRepo();
    final settingsRepo = _FakeSettingsRepo();
    sl.registerSingleton<LeadsRepository>(leadsRepo);
    sl.registerSingleton<GetStaffUsersUseCase>(GetStaffUsersUseCase(leadsRepo));
    sl.registerSingleton<GetLeadSourcesUseCase>(
      _DirectSuccessGetLeadSourcesUseCase(settingsRepo),
    );
  });

  tearDown(() async {
    await sl.reset();
  });

  testWidgets(
    'QuickInviteScreen enables Lead Source dropdown when user can assign leads and uses primary color on Invite button',
    (tester) async {
      final leadsRepo = sl<LeadsRepository>();
      final settingsRepo = _FakeSettingsRepo();
      final bloc = LeadsBloc(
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

      // Lead Source dropdown should be populated and enabled even when LeadsBloc failed to load sources
      expect(find.text('Website'), findsOneWidget);
      final sourceDropdown = tester.widget<CustomDropdownField<String>>(
        find.byType(CustomDropdownField<String>).first,
      );
      expect(sourceDropdown.enabled, isTrue);
      expect(sourceDropdown.onChanged, isNotNull);
      expect(sourceDropdown.items.length, 2);

      // Tapping the Lead Source dropdown opens options and allows selecting another source
      await tester.tap(find.byType(DropdownButtonFormField<String>).first);
      await tester.pumpAndSettle();
      expect(find.text('Walk-in').last, findsOneWidget);
      await tester.tap(find.text('Walk-in').last);
      await tester.pumpAndSettle();
      expect(find.text('Walk-in'), findsOneWidget);

      // Invite button should use AppColors.buttonPrimary
      final inviteButton = tester.widget<ElevatedButton>(
        find.widgetWithText(ElevatedButton, 'Invite'),
      );
      final bg = inviteButton.style?.backgroundColor?.resolve({});
      expect(bg, AppColors.buttonPrimary);
    },
  );

  testWidgets(
    'QuickInviteScreen shows loader in Lead Source dropdown until sources arrive',
    (tester) async {
      final leadsRepo = sl<LeadsRepository>();
      final settingsRepo = _FakeSettingsRepo();
      final completer = Completer<Either<Failure, List<LeadSource>>>();
      await sl.unregister<GetLeadSourcesUseCase>();
      sl.registerSingleton<GetLeadSourcesUseCase>(
        _DelayedGetLeadSourcesUseCase(settingsRepo, completer),
      );

      final bloc = LeadsBloc(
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
      addTearDown(bloc.close);

      await tester.pumpWidget(
        MaterialApp(
          home: BlocProvider<LeadsBloc>.value(
            value: bloc,
            child: const QuickInviteScreen(),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Loading lead sources...'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.text('Select Lead Source'), findsNothing);

      completer.complete(const Right([
        LeadSource(id: 'src1', name: 'Website', category: 'ONLINE', description: ''),
      ]));
      await tester.pumpAndSettle();

      expect(find.text('Loading lead sources...'), findsNothing);
      expect(find.text('Website'), findsOneWidget);
    },
  );
}
