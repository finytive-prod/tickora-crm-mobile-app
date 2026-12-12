import 'package:crm_mobile/blocs/leads_bloc.dart';
import 'package:crm_mobile/blocs/leads_event.dart';
import 'package:crm_mobile/blocs/leads_state.dart';
import 'package:crm_mobile/core/error/failure.dart';
import 'package:crm_mobile/core/network/api_client.dart';
import 'package:crm_mobile/core/services/notification_service.dart';
import 'package:crm_mobile/core/services/privilege_service.dart';
import 'package:crm_mobile/injection/injection.dart';
import 'package:crm_mobile/models/lead.dart';
import 'package:crm_mobile/models/lead_filter_params.dart';
import 'package:crm_mobile/models/lead_form_layout.dart';
import 'package:crm_mobile/models/staff_user.dart';
import 'package:crm_mobile/models/dialpad_lead_search_result.dart';
import 'package:crm_mobile/repositories/leads_repository.dart';
import 'package:crm_mobile/repositories/settings_repository.dart';
import 'package:crm_mobile/screens/leads/leads_screen.dart';
import 'package:crm_mobile/screens/notifications/notifications_screen.dart';
import 'package:crm_mobile/widgets/animated_bell_icon.dart';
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
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logger/logger.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _DummyApiClient extends Fake implements ApiClient {}

class _RecordingLeadsRepo extends Fake implements LeadsRepository {
  final Future<List<Lead>> Function(
    int page,
    int size,
    LeadFilterParams? filterParams,
  )
  onGetLeads;
  final Future<DialpadLeadSearchResult> Function(String phone)?
  onSearchByNumber;
  LeadFilterParams? lastFilterParams;
  final List<int> requestedPages = [];
  String? lastSearchedPhone;
  String? lastSearchQuery;

  _RecordingLeadsRepo(this.onGetLeads, {this.onSearchByNumber});

  @override
  Future<Either<Failure, DialpadLeadSearchResult>> searchLeadByNumber(
    String phoneNumber,
  ) async {
    lastSearchedPhone = phoneNumber;
    if (onSearchByNumber != null) {
      return Right(await onSearchByNumber!(phoneNumber));
    }
    return Right(DialpadLeadSearchResult(alreadyMapped: false));
  }

  @override
  Future<Either<Failure, List<Lead>>> getLeads(
    int page,
    int size, {
    String? statusId,
    bool? isActive,
    LeadFilterParams? filterParams,
    String? searchQuery,
  }) async {
    requestedPages.add(page);
    lastFilterParams = filterParams;
    lastSearchQuery = searchQuery ?? filterParams?.search;
    return Right(await onGetLeads(page, size, filterParams));
  }

  @override
  Future<Either<Failure, List<String>>> getLeadPriorities() async =>
      const Right(['HIGH', 'MEDIUM', 'LOW']);

  @override
  Future<Either<Failure, List<StaffUser>>> getStaffUsers({
    String? search,
  }) async => const Right([]);
}

class _FakeSettingsRepo extends Fake implements SettingsRepository {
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

Lead _lead(
  String id,
  String firstName, {
  String? ownerUserId,
  String? ownerUserName,
}) => Lead(
  id: id,
  leadNumber: 'LD-$id',
  firstName: firstName,
  lastName: 'Lead',
  companyName: 'Acme',
  email: '$id@example.com',
  phone: '9876543210',
  ownerUserId: ownerUserId,
  ownerUserName: ownerUserName,
  status: const LeadStatus(
    id: 'st-1',
    statusName: 'Fresh',
    color: '#3B82F6',
    isDefault: true,
    isClosed: false,
    displayOrder: 1,
  ),
);

LeadsBloc _buildBloc(LeadsRepository leadsRepo) {
  final settingsRepo = _FakeSettingsRepo();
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
  tearDown(() async {
    LeadsBloc.clearCache();
    await sl.reset();
  });

  test(
    'Staff sees own leads in Assigned to Me and nothing in Managed by Me',
    () async {
      SharedPreferences.setMockInitialValues({
        'userId': 'staff-1',
        'userRole': 'TELE_CALLER',
      });
      final prefs = await SharedPreferences.getInstance();
      await sl.reset();
      sl.registerSingleton<SharedPreferences>(prefs);

      final staffLeads = [
        _lead(
          '1',
          'StaffOne',
          ownerUserId: 'staff-1',
          ownerUserName: 'Staff 1',
        ),
      ];
      final repo = _RecordingLeadsRepo((_, __, ___) async => staffLeads);
      final bloc = _buildBloc(repo);

      bloc.add(
        const FetchLeads(ownershipFilter: LeadOwnershipFilter.assignedToMe),
      );
      final assignedState =
          await bloc.stream.firstWhere(
                (s) => s is LeadsLoaded && s.isLeadsLoaded,
              )
              as LeadsLoaded;
      expect(repo.lastFilterParams?.assignedToIds, ['staff-1']);
      expect(assignedState.filterParams, isNull);
      expect(assignedState.leads.map((e) => e.id), ['1']);

      bloc.add(
        const FetchLeads(ownershipFilter: LeadOwnershipFilter.managedByMe),
      );
      final managedState =
          await bloc.stream.firstWhere(
                (s) =>
                    s is LeadsLoaded &&
                    s.isLeadsLoaded &&
                    s.ownershipFilter == LeadOwnershipFilter.managedByMe,
              )
              as LeadsLoaded;
      expect(repo.lastFilterParams, isNull);
      expect(managedState.leads, isEmpty);
      await bloc.close();
    },
  );

  test(
    'Admin Managed by Me excludes own leads and skips own-only pages cleanly',
    () async {
      SharedPreferences.setMockInitialValues({
        'userId': 'admin-1',
        'userRole': 'ADMIN',
      });
      final prefs = await SharedPreferences.getInstance();
      await sl.reset();
      sl.registerSingleton<SharedPreferences>(prefs);

      final page0 = List.generate(
        15,
        (i) => _lead('a$i', 'Admin$i', ownerUserId: 'admin-1'),
      );
      final page1 = [
        _lead('s1', 'StaffAssigned', ownerUserId: 'staff-2'),
        _lead('u1', 'UnassignedLead'),
      ];
      final repo = _RecordingLeadsRepo(
        (page, _, __) async => page == 0 ? page0 : page1,
      );
      final bloc = _buildBloc(repo);

      bloc.add(
        const FetchLeads(
          page: 0,
          size: 15,
          ownershipFilter: LeadOwnershipFilter.managedByMe,
        ),
      );
      final managedState =
          await bloc.stream.firstWhere(
                (s) =>
                    s is LeadsLoaded &&
                    s.isLeadsLoaded &&
                    s.ownershipFilter == LeadOwnershipFilter.managedByMe,
              )
              as LeadsLoaded;

      expect(repo.requestedPages, [0, 1]);
      expect(managedState.currentPage, 1);
      expect(managedState.leads.map((e) => e.id), ['s1', 'u1']);
      await bloc.close();
    },
  );

  testWidgets(
    'LeadsScreen shows Assigned to Me and Managed by Me tabs under Search Bar and filters on tap',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'userId': 'admin-1',
        'userRole': 'ADMIN',
      });
      final prefs = await SharedPreferences.getInstance();
      await sl.reset();
      LeadsBloc.clearCache();
      sl.registerSingleton<SharedPreferences>(prefs);
      final priv = PrivilegeService(
        apiClient: _DummyApiClient(),
        logger: Logger(),
      );
      priv.setPrivileges(['LEAD_READ'], replace: true);
      sl.registerSingleton<PrivilegeService>(priv);

      final allOrgLeads = [
        _lead('1', 'AdminOwn', ownerUserId: 'admin-1', ownerUserName: 'Admin'),
        _lead(
          '2',
          'StaffOwned',
          ownerUserId: 'staff-9',
          ownerUserName: 'Staff Nine',
        ),
      ];
      final repo = _RecordingLeadsRepo((_, __, filter) async {
        if (filter != null && filter.assignedToIds.isNotEmpty) {
          return allOrgLeads
              .where((l) => filter.assignedToIds.contains(l.ownerUserId))
              .toList();
        }
        return allOrgLeads;
      });
      sl.registerFactory<LeadsBloc>(() => _buildBloc(repo));

      await tester.pumpWidget(const MaterialApp(home: LeadsScreen()));
      await tester.pumpAndSettle();

      final searchY = tester.getBottomLeft(find.byType(TextField)).dy;
      final assignedTabY = tester.getTopLeft(find.text('Assigned to Me')).dy;
      final managedTabY = tester.getTopLeft(find.text('Managed by Me')).dy;

      expect(assignedTabY, greaterThan(searchY));
      expect(managedTabY, greaterThan(searchY));
      expect(find.text('AdminOwn Lead'), findsOneWidget);
      expect(find.text('StaffOwned Lead'), findsNothing);

      await tester.tap(find.text('Managed by Me'));
      await tester.pumpAndSettle();

      expect(find.text('StaffOwned Lead'), findsOneWidget);
      expect(find.text('AdminOwn Lead'), findsNothing);
    },
  );

  testWidgets(
    'LeadsScreen search bar finds lead assigned to other staff by phone number without duplicating local match',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'userId': 'staff-1',
        'userRole': 'TELE_CALLER',
      });
      final prefs = await SharedPreferences.getInstance();
      await sl.reset();
      LeadsBloc.clearCache();
      sl.registerSingleton<SharedPreferences>(prefs);
      final priv = PrivilegeService(
        apiClient: _DummyApiClient(),
        logger: Logger(),
      );
      priv.setPrivileges(['LEAD_READ'], replace: true);
      sl.registerSingleton<PrivilegeService>(priv);

      final ownLead = _lead(
        '1',
        'MyOwn',
        ownerUserId: 'staff-1',
        ownerUserName: 'Staff One',
      );
      final repo = _RecordingLeadsRepo(
        (_, __, filter) async {
          final search = filter?.search ?? '';
          if (search == '9876501215') return [];
          return [ownLead];
        },
        onSearchByNumber: (phone) async {
          if (phone == '9876501215') {
            return DialpadLeadSearchResult(
              alreadyMapped: true,
              leadId: 'other-lead-1',
              leadNumber: 'LD999',
              name: 'Raj Patel',
              initial: 'R',
              phone: '9876501215',
              sourceName: 'Website',
              statusName: 'Fresh',
              statusColor: '#3B82F6',
              assignedToId: 'staff-2',
              assignedToName: 'Owner One',
              canView: false,
            );
          }
          return DialpadLeadSearchResult(alreadyMapped: false);
        },
      );
      sl.registerSingleton<LeadsRepository>(repo);
      sl.registerFactory<LeadsBloc>(() => _buildBloc(repo));

      await tester.pumpWidget(const MaterialApp(home: LeadsScreen()));
      await tester.pumpAndSettle();
      expect(find.text('MyOwn Lead'), findsOneWidget);

      await tester.enterText(find.byType(TextField), '9876501215');
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();

      expect(repo.lastSearchedPhone, '9876501215');
      expect(find.text('Raj Patel'), findsOneWidget);
      expect(
        find.textContaining('Owner One', findRichText: true),
        findsWidgets,
      );

      await tester.tap(find.text('Raj Patel'));
      await tester.pumpAndSettle();
      expect(find.textContaining('View access restricted'), findsOneWidget);
      expect(find.text('Skip'), findsOneWidget);
      expect(
        tester.getTopLeft(find.textContaining('View access restricted')).dy,
        lessThan(tester.getTopLeft(find.byType(TextField)).dy),
      );
      await tester.tap(find.text('Skip'));
      await tester.pump();
      expect(find.textContaining('View access restricted'), findsNothing);

      await tester.tap(find.byIcon(Icons.clear));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      expect(find.text('Raj Patel'), findsNothing);
      expect(find.text('MyOwn Lead'), findsOneWidget);
    },
  );

  testWidgets('LeadsScreen header bell icon opens NotificationsScreen', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'userId': 'staff-1',
      'userRole': 'TELE_CALLER',
    });
    final prefs = await SharedPreferences.getInstance();
    await sl.reset();
    LeadsBloc.clearCache();
    sl.registerSingleton<SharedPreferences>(prefs);
    final priv = PrivilegeService(
      apiClient: _DummyApiClient(),
      logger: Logger(),
    );
    priv.setPrivileges(['LEAD_READ'], replace: true);
    sl.registerSingleton<PrivilegeService>(priv);

    final repo = _RecordingLeadsRepo((_, __, ___) async => []);
    sl.registerFactory<LeadsBloc>(() => _buildBloc(repo));

    await tester.pumpWidget(const MaterialApp(home: LeadsScreen()));
    await tester.pumpAndSettle();

    expect(find.byType(AnimatedBellIcon), findsOneWidget);
    await tester.tap(find.byType(AnimatedBellIcon));
    await tester.pumpAndSettle();

    expect(find.byType(NotificationsScreen), findsOneWidget);
  });

  testWidgets(
    'AnimatedBellIcon keeps LeadsScreen header and body stationary with unread notifications',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'userId': 'staff-1',
        'userRole': 'TELE_CALLER',
      });
      final prefs = await SharedPreferences.getInstance();
      await sl.reset();
      LeadsBloc.clearCache();
      sl.registerSingleton<SharedPreferences>(prefs);
      final priv = PrivilegeService(
        apiClient: _DummyApiClient(),
        logger: Logger(),
      );
      priv.setPrivileges(['LEAD_READ'], replace: true);
      sl.registerSingleton<PrivilegeService>(priv);

      NotificationService.instance.value = const [];
      addTearDown(() => NotificationService.instance.value = const []);

      final repo = _RecordingLeadsRepo((_, __, ___) async => []);
      sl.registerFactory<LeadsBloc>(() => _buildBloc(repo));

      await tester.pumpWidget(const MaterialApp(home: LeadsScreen()));
      await tester.pumpAndSettle();

      final initialBellSize = tester.getSize(find.byType(AnimatedBellIcon));
      final initialRefreshPos = tester.getTopLeft(
        find.byTooltip('Refresh Leads'),
      );
      final initialSearchPos = tester.getTopLeft(find.byType(TextField));

      expect(initialBellSize, const Size(48, 48));

      NotificationService.instance.value = [
        AppNotification(
          id: 'n1',
          title: 'Lead Assigned',
          body: 'New lead assigned to you',
          type: 'SYSTEM_ALERT',
          timestamp: DateTime(2026, 12, 8),
        ),
      ];

      for (final stepMs in [100, 300, 350, 350, 300]) {
        await tester.pump(Duration(milliseconds: stepMs));
        expect(find.byIcon(Icons.notifications_active_rounded), findsOneWidget);
        expect(tester.getSize(find.byType(AnimatedBellIcon)), initialBellSize);
        expect(
          tester.getTopLeft(find.byTooltip('Refresh Leads')),
          initialRefreshPos,
        );
        expect(tester.getTopLeft(find.byType(TextField)), initialSearchPos);
      }
    },
  );

  testWidgets(
    'LeadsScreen search bar allows spaces in search queries while normalizing full prefixed phones',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'userId': 'staff-1',
        'userRole': 'TELE_CALLER',
      });
      final prefs = await SharedPreferences.getInstance();
      await sl.reset();
      LeadsBloc.clearCache();
      sl.registerSingleton<SharedPreferences>(prefs);
      final priv = PrivilegeService(
        apiClient: _DummyApiClient(),
        logger: Logger(),
      );
      priv.setPrivileges(['LEAD_READ'], replace: true);
      sl.registerSingleton<PrivilegeService>(priv);

      final repo = _RecordingLeadsRepo((_, __, ___) async => []);
      sl.registerSingleton<LeadsRepository>(repo);
      sl.registerFactory<LeadsBloc>(() => _buildBloc(repo));

      await tester.pumpWidget(const MaterialApp(home: LeadsScreen()));
      await tester.pumpAndSettle();

      final searchFieldFinder = find.byType(TextField);

      await tester.enterText(searchFieldFinder, 'Rahul ');
      await tester.pump();
      expect(
        tester.widget<TextField>(searchFieldFinder).controller?.text,
        'Rahul ',
      );

      await tester.enterText(searchFieldFinder, 'Rahul Sharma');
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(searchFieldFinder).controller?.text,
        'Rahul Sharma',
      );
      expect(repo.lastSearchQuery, 'Rahul Sharma');

      await tester.enterText(searchFieldFinder, '+91 9090909090');
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(searchFieldFinder).controller?.text,
        '9090909090',
      );
    },
  );

  testWidgets(
    'LeadsScreen shows dialpad FAB for all roles even without CALL_READ privilege',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'userId': 'staff-1',
        'userRole': 'TELE_CALLER',
      });
      final prefs = await SharedPreferences.getInstance();
      await sl.reset();
      LeadsBloc.clearCache();
      sl.registerSingleton<SharedPreferences>(prefs);
      final priv = PrivilegeService(
        apiClient: _DummyApiClient(),
        logger: Logger(),
      );
      priv.setPrivileges(['LEAD_READ'], replace: true);
      sl.registerSingleton<PrivilegeService>(priv);

      final repo = _RecordingLeadsRepo((_, __, ___) async => []);
      sl.registerSingleton<LeadsRepository>(repo);
      sl.registerFactory<LeadsBloc>(() => _buildBloc(repo));

      await tester.pumpWidget(const MaterialApp(home: LeadsScreen()));
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.dialpad), findsOneWidget);
      expect(find.byIcon(Icons.menu), findsNothing);
    },
  );
}
