import 'dart:async';
import 'package:crm_mobile/blocs/followups_bloc.dart';
import 'package:crm_mobile/blocs/leads_bloc.dart';
import 'package:crm_mobile/blocs/staff_bloc.dart';
import 'package:crm_mobile/core/error/failure.dart';
import 'package:crm_mobile/core/network/api_client.dart';
import 'package:crm_mobile/core/services/notification_service.dart';
import 'package:crm_mobile/core/services/privilege_service.dart';
import 'package:crm_mobile/core/utils/navigation_service.dart';
import 'package:crm_mobile/injection/injection.dart';
import 'package:crm_mobile/models/activity_lead.dart';
import 'package:crm_mobile/models/attachment.dart';
import 'package:crm_mobile/models/follow_up.dart';
import 'package:crm_mobile/models/lead.dart';
import 'package:crm_mobile/models/lead_audio.dart';
import 'package:crm_mobile/models/lead_call_log.dart';
import 'package:crm_mobile/models/lead_detail.dart';
import 'package:crm_mobile/models/lead_filter_params.dart';
import 'package:crm_mobile/models/lead_followups.dart';
import 'package:crm_mobile/models/lead_form_layout.dart';
import 'package:crm_mobile/models/staff_member.dart';
import 'package:crm_mobile/models/staff_stats.dart';
import 'package:crm_mobile/models/staff_user.dart';
import 'package:crm_mobile/repositories/followups_repository.dart';
import 'package:crm_mobile/repositories/leads_repository.dart';
import 'package:crm_mobile/repositories/settings_repository.dart';
import 'package:crm_mobile/screens/followups/followups_screen.dart';
import 'package:crm_mobile/screens/followups/lead_followup_details_screen.dart';
import 'package:crm_mobile/screens/leads/lead_details_screen.dart';
import 'package:crm_mobile/screens/notifications/notifications_screen.dart';
import 'package:crm_mobile/screens/staff/staff_detail_screen.dart';
import 'package:crm_mobile/screens/staff/staff_list_screen.dart';
import 'package:crm_mobile/usecases/add_followup_usecase.dart';
import 'package:crm_mobile/usecases/create_lead_usecase.dart';
import 'package:crm_mobile/usecases/create_staff_member_usecase.dart';
import 'package:crm_mobile/usecases/get_custom_fields_usecase.dart';
import 'package:crm_mobile/usecases/get_followups_usecase.dart';
import 'package:crm_mobile/usecases/get_lead_attachments_usecase.dart';
import 'package:crm_mobile/usecases/get_lead_audios_usecase.dart';
import 'package:crm_mobile/usecases/get_lead_audit_logs_usecase.dart';
import 'package:crm_mobile/usecases/get_lead_call_logs_usecase.dart';
import 'package:crm_mobile/usecases/get_lead_details_usecase.dart';
import 'package:crm_mobile/usecases/get_lead_followups_usecase.dart';
import 'package:crm_mobile/usecases/get_lead_priorities_usecase.dart';
import 'package:crm_mobile/usecases/get_lead_sources_usecase.dart';
import 'package:crm_mobile/usecases/get_lead_statuses_usecase.dart';
import 'package:crm_mobile/usecases/get_leads_usecase.dart';
import 'package:crm_mobile/usecases/get_staff_member_by_id_usecase.dart';
import 'package:crm_mobile/usecases/get_staff_members_usecase.dart';
import 'package:crm_mobile/usecases/get_staff_stats_usecase.dart';
import 'package:crm_mobile/usecases/get_staff_users_usecase.dart';
import 'package:crm_mobile/usecases/quick_invite_lead_usecase.dart';
import 'package:crm_mobile/usecases/search_leads_usecase.dart';
import 'package:crm_mobile/usecases/toggle_staff_status_usecase.dart';
import 'package:crm_mobile/usecases/update_followup_usecase.dart';
import 'package:crm_mobile/usecases/update_lead_active_status_usecase.dart';
import 'package:crm_mobile/usecases/update_lead_usecase.dart';
import 'package:crm_mobile/usecases/update_staff_member_usecase.dart';
import 'package:crm_mobile/usecases/upload_lead_attachment_usecase.dart';
import 'package:crm_mobile/usecases/upload_lead_audio_usecase.dart';
import 'package:crm_mobile/widgets/spinning_logo.dart';
import 'package:dartz/dartz.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logger/logger.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _RecordingApiClient extends Fake implements ApiClient {
  final Future<Response<dynamic>> Function(
    String url, {
    Map<String, dynamic>? queryParameters,
  }) onGet;

  final List<Map<String, dynamic>> requests = [];

  _RecordingApiClient(this.onGet);

  @override
  Future<Response<dynamic>> get(
    String url, {
    Map<String, dynamic>? queryParameters,
    Options? options,
    CancelToken? cancelToken,
    ProgressCallback? onReceiveProgress,
  }) {
    requests.add({'url': url, 'queryParameters': queryParameters});
    return onGet(url, queryParameters: queryParameters);
  }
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
  Future<Either<Failure, List<Lead>>> searchLeads(
    String query, {
    int page = 0,
    int size = 10,
    LeadFilterParams? filterParams,
  }) async {
    if (query.toLowerCase().contains('vetrivel')) {
      return Right([
        Lead(
          id: 'lead-vetrivel-1',
          leadNumber: 'LD070845',
          firstName: 'Vetrivel',
          lastName: '(26 File)',
          companyName: 'Test Co',
          email: 'vetrivel@example.com',
          phone: '9876543210',
          priority: 'HIGH',
          createdAt: DateTime(2026, 12, 10),
        ),
      ]);
    }
    return const Right([]);
  }

  @override
  Future<Either<Failure, List<StaffUser>>> getStaffUsers({
    String? search,
  }) async =>
      const Right([]);

  @override
  Future<Either<Failure, LeadDetail>> getLeadDetails(String id) async =>
      Right(
        LeadDetail(
          id: id,
          leadNumber: 'LD-100',
          firstName: 'Test',
          lastName: 'Lead',
          companyName: 'Acme',
          email: 'lead@example.com',
          phone: '9876543210',
        ),
      );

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

class _StubFollowUpsRepo extends Fake implements FollowUpsRepository {
  @override
  Future<Either<Failure, FollowUpResponse>> getFollowUps({
    required String category,
    int page = 0,
    int size = 10,
    String? searchQuery,
  }) async =>
      const Right(
        FollowUpResponse(
          summary: FollowUpSummary(today: 0, upcoming: 0, missed: 0, completed: 0),
          followUps: [],
          totalElements: 0,
          totalPages: 0,
          size: 10,
          number: 0,
          numberOfElements: 0,
          first: true,
          last: true,
          empty: true,
        ),
      );

  @override
  Future<Either<Failure, LeadFollowUps>> getLeadFollowUps(String leadId) async =>
      Right(
        LeadFollowUps(
          leadDetails: LeadDetail(
            id: leadId,
            leadNumber: 'LD-202',
            firstName: 'Followup',
            lastName: 'Lead',
            companyName: 'Acme',
            email: '',
            phone: '9999900000',
          ),
          followups: const [],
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

  @override
  Future<Either<Failure, StaffMember>> getStaffMemberById(String id) async =>
      Right(
        StaffMember(
          id: id,
          userCode: 'ST-1',
          username: 'priya',
          email: 'priya@example.com',
          phone: '9876543210',
          accountStatus: 'ACTIVE',
          createdAt: '2026-12-01T00:00:00',
          fullName: 'Priya Staff',
          roles: const ['STAFF'],
        ),
      );

  @override
  Future<Either<Failure, List<StaffMember>>> getStaffMembers(
    int page,
    int size,
    String status, {
    String? searchQuery,
  }) async =>
      const Right([]);

  @override
  Future<Either<Failure, StaffStats>> getStaffStats() async =>
      const Right(StaffStats(activeMembers: 0, inactiveMembers: 0, totalMembers: 0));
}

Future<void> _registerNavDependencies(
  _RecordingApiClient api, {
  List<String> privileges = const ['LEAD_READ', 'FOLLOWUP_READ', 'STAFF_READ'],
}) async {
  final logger = Logger();
  final leadsRepo = _StubLeadsRepo();
  final followUpsRepo = _StubFollowUpsRepo();
  final settingsRepo = _StubSettingsRepo();
  final priv = PrivilegeService(apiClient: api, logger: logger)
    ..setPrivileges(privileges, replace: true);

  sl
    ..registerSingleton<ApiClient>(api)
    ..registerSingleton<Logger>(logger)
    ..registerSingleton<PrivilegeService>(priv)
    ..registerSingleton<LeadsRepository>(leadsRepo)
    ..registerSingleton<FollowUpsRepository>(followUpsRepo)
    ..registerSingleton<SettingsRepository>(settingsRepo)
    ..registerFactory<LeadsBloc>(
      () => LeadsBloc(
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
      ),
    )
    ..registerFactory<FollowUpsBloc>(
      () => FollowUpsBloc(
        getFollowUpsUseCase: GetFollowUpsUseCase(followUpsRepo),
        getLeadFollowUpsUseCase: GetLeadFollowUpsUseCase(followUpsRepo),
        updateFollowUpUseCase: UpdateFollowUpUseCase(followUpsRepo),
        addFollowUpUseCase: AddFollowUpUseCase(followUpsRepo),
      ),
    )
    ..registerFactory<StaffBloc>(
      () => StaffBloc(
        getStaffMembersUseCase: GetStaffMembersUseCase(settingsRepo),
        getStaffStatsUseCase: GetStaffStatsUseCase(settingsRepo),
        updateStaffMemberUseCase: UpdateStaffMemberUseCase(settingsRepo),
        toggleStaffStatusUseCase: ToggleStaffStatusUseCase(settingsRepo),
        createStaffMemberUseCase: CreateStaffMemberUseCase(settingsRepo),
        getStaffMemberByIdUseCase: GetStaffMemberByIdUseCase(settingsRepo),
      ),
    );
}

Response<dynamic> _okResponse(String url, dynamic data) {
  return Response<dynamic>(
    data: data,
    statusCode: 200,
    requestOptions: RequestOptions(path: url),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final sampleNotifications = [
    {
      'id': 'e802f27e-8de5-4a83-b0d7-5b25b2771d8c',
      'organizationId': '73ded997-21ce-5e72-9168-d8bad53f016e',
      'userId': '08e7feb4-a25d-4fa5-a9a9-d85977ee76bc',
      'title': 'New Lead Created',
      'message': "You have been assigned to new lead 'Vetrivel (26 File)'",
      'notificationType': 'LEAD',
      'referenceId': 'd2cb8da1-6ebb-4689-b43b-ba78a3bddb59',
      'referenceType': 'LEAD',
      'isRead': false,
      'createdAt': '2026-12-07T18:53:22.87835',
      'channels': null,
    },
    {
      'id': '958b40e6-f94e-4e34-9feb-09ac6b4dc95f',
      'organizationId': '73ded997-21ce-5e72-9168-d8bad53f016e',
      'userId': '08e7feb4-a25d-4fa5-a9a9-d85977ee76bc',
      'title': 'New Lead Created',
      'message': "You have been assigned to new lead 'quick call user'",
      'notificationType': 'LEAD',
      'referenceId': 'da5fb793-e263-4a4f-b948-48431a0db61a',
      'referenceType': 'LEAD',
      'isRead': false,
      'createdAt': '2026-12-07T18:38:17.90863',
      'channels': null,
    },
  ];

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await sl.reset();
    sl.registerSingleton<SharedPreferences>(prefs);
    NotificationService.instance.value = const [];
  });

  tearDown(() async {
    NavigationService.dismissInAppNotificationBanner();
    NavigationService.isAppReady = false;
    NavigationService.isLoginScreenActive = false;
    NotificationService.instance.value = const [];
    await sl.reset();
  });

  test('AppNotification.fromJson maps backend DTO fields and preserves referenceId over id', () {
    final parsed = AppNotification.fromJson(sampleNotifications.first);

    expect(parsed.id, 'e802f27e-8de5-4a83-b0d7-5b25b2771d8c');
    expect(parsed.title, 'New Lead Created');
    expect(parsed.body, "You have been assigned to new lead 'Vetrivel (26 File)'");
    expect(parsed.type, 'LEAD');
    expect(parsed.isRead, false);
    expect(parsed.timestamp.year, 2026);
    expect(parsed.timestamp.month, 12);
    expect(parsed.timestamp.day, 7);
    expect(
      NotificationService.extractLeadId(parsed.data),
      'd2cb8da1-6ebb-4689-b43b-ba78a3bddb59',
    );
  });

  testWidgets('NotificationsScreen fetches GET /notification-service/notifications?page=0&size=20 and renders items', (tester) async {
    final api = _RecordingApiClient((url, {queryParameters}) async {
      return _okResponse(url, {
        'success': true,
        'data': {
          'content': sampleNotifications,
          'last': true,
          'totalPages': 1,
        },
      });
    });
    sl.registerSingleton<ApiClient>(api);

    await tester.pumpWidget(const MaterialApp(home: NotificationsScreen()));
    await tester.pumpAndSettle();

    expect(api.requests.length, 1);
    expect(
      api.requests.first['url'].toString(),
      endsWith('/api/crm/notification-service/notifications'),
    );
    expect(api.requests.first['queryParameters'], {'page': 0, 'size': 20});

    expect(find.text('New Lead Created'), findsNWidgets(2));
    expect(
      find.text("You have been assigned to new lead 'Vetrivel (26 File)'"),
      findsOneWidget,
    );
    expect(
      find.text("You have been assigned to new lead 'quick call user'"),
      findsOneWidget,
    );
    expect(NotificationService.instance.unreadCount, 2);

    await tester.tap(find.byTooltip('Refresh Notifications'));
    await tester.pumpAndSettle();
    expect(api.requests.length, 2);
  });

  testWidgets('NotificationsScreen shows Retry on API failure and recovers on retry', (tester) async {
    var attempts = 0;
    final api = _RecordingApiClient((url, {queryParameters}) async {
      attempts++;
      if (attempts == 1) {
        throw Exception('Network error');
      }
      return _okResponse(url, sampleNotifications);
    });
    sl.registerSingleton<ApiClient>(api);

    await tester.pumpWidget(const MaterialApp(home: NotificationsScreen()));
    await tester.pumpAndSettle();

    expect(find.text('Retry'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();

    expect(attempts, 2);
    expect(find.text('Retry'), findsNothing);
    expect(
      find.text("You have been assigned to new lead 'Vetrivel (26 File)'"),
      findsOneWidget,
    );
  });

  testWidgets('NotificationsScreen shows SpinningLogo loader while loading', (tester) async {
    final completer = Completer<Response<dynamic>>();
    final api = _RecordingApiClient((url, {queryParameters}) => completer.future);
    sl.registerSingleton<ApiClient>(api);

    await tester.pumpWidget(const MaterialApp(home: NotificationsScreen()));
    await tester.pump();

    expect(find.byType(SpinningLogo), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);

    completer.complete(
      _okResponse('https://qa.69-46-84-35.sslip.io/api/crm/notification-service/notifications', sampleNotifications),
    );
    await tester.pumpAndSettle();

    expect(find.byType(SpinningLogo), findsNothing);
    expect(find.text('New Lead Created'), findsNWidgets(2));
  });

  test('NotificationService.classifyNotification separates Lead, Follow-up, Staff, and Other', () {
    expect(
      NotificationService.classifyNotification(
        type: 'LEAD',
        title: 'New Lead Created',
        body: 'Created by Staff Admin',
        data: {'notificationType': 'LEAD', 'referenceId': 'lead-1'},
      ),
      NotificationNavigationTarget.lead,
    );
    expect(
      NotificationService.classifyNotification(
        type: 'FOLLOWUP',
        title: 'Follow-up Reminder for Lead John',
        body: 'Scheduled today',
        data: {'notificationType': 'FOLLOWUP', 'referenceId': 'fu-1'},
      ),
      NotificationNavigationTarget.followup,
    );
    expect(
      NotificationService.classifyNotification(
        type: 'STAFF',
        title: 'Staff Updated',
        body: 'Staff member Priya updated',
        data: {'notificationType': 'STAFF', 'referenceType': 'STAFF', 'referenceId': 'staff-1'},
      ),
      NotificationNavigationTarget.staff,
    );
    expect(
      NotificationService.classifyNotification(
        title: 'Create Staff',
        body: 'New staff Rahul created',
      ),
      NotificationNavigationTarget.staff,
    );
    expect(
      NotificationService.classifyNotification(
        type: 'SYSTEM_ALERT',
        title: 'Maintenance Notice',
        body: 'Server restart tonight',
      ),
      NotificationNavigationTarget.other,
    );
  });

  testWidgets('Tapping Lead in-app notification goes directly to LeadDetailsScreen', (tester) async {
    final api = _RecordingApiClient((url, {queryParameters}) async {
      return _okResponse(url, {
        'success': true,
        'data': {
          'content': [
            {
              'id': 'notif-lead-1',
              'title': 'Lead Assigned',
              'message': 'Assigned lead Test Lead',
              'notificationType': 'LEAD',
              'referenceType': 'LEAD',
              'referenceId': 'lead-101',
              'isRead': false,
              'createdAt': '2026-12-10T10:00:00',
            },
          ],
          'last': true,
          'totalPages': 1,
        },
      });
    });
    await _registerNavDependencies(api);
    NavigationService.isAppReady = true;

    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: NavigationService.navigatorKey,
        home: const NotificationsScreen(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Lead Assigned'));
    await tester.pumpAndSettle();

    final screen = tester.widget<LeadDetailsScreen>(find.byType(LeadDetailsScreen));
    expect(screen.leadId, 'lead-101');

    Navigator.of(tester.element(find.byType(LeadDetailsScreen))).pop();
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
  });

  testWidgets('Tapping Follow-up in-app notification resolves leadId from followup and goes to LeadFollowUpDetailsScreen', (tester) async {
    final api = _RecordingApiClient((url, {queryParameters}) async {
      if (url.contains('/leads/followups/fu-77')) {
        return _okResponse(url, {
          'success': true,
          'data': {'id': 'fu-77', 'leadId': 'lead-202'},
        });
      }
      return _okResponse(url, {
        'success': true,
        'data': {
          'content': [
            {
              'id': 'notif-fu-1',
              'title': 'Follow-up Reminder',
              'message': 'Call back lead at 4 PM',
              'notificationType': 'FOLLOWUP',
              'referenceType': 'FOLLOWUP',
              'referenceId': 'fu-77',
              'isRead': false,
              'createdAt': '2026-12-10T10:05:00',
            },
          ],
          'last': true,
          'totalPages': 1,
        },
      });
    });
    await _registerNavDependencies(api);
    NavigationService.isAppReady = true;

    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: NavigationService.navigatorKey,
        home: const NotificationsScreen(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Follow-up Reminder'));
    await tester.pumpAndSettle();

    final screen = tester.widget<LeadFollowUpDetailsScreen>(
      find.byType(LeadFollowUpDetailsScreen),
    );
    expect(screen.leadId, 'lead-202');
  });

  testWidgets('Tapping Follow-up notification without entity ID opens FollowUpsScreen instead of passing notification ID as leadId', (tester) async {
    final api = _RecordingApiClient((url, {queryParameters}) async {
      return _okResponse(url, {
        'success': true,
        'data': {
          'content': [
            {
              'id': 'notif-fu-summary',
              'title': 'Follow-up Digest',
              'message': 'You have pending follow-ups today',
              'notificationType': 'FOLLOWUP',
              'referenceType': 'FOLLOWUP',
              'referenceId': null,
              'isRead': false,
              'createdAt': '2026-12-10T10:10:00',
            },
          ],
          'last': true,
          'totalPages': 1,
        },
      });
    });
    await _registerNavDependencies(api);
    NavigationService.isAppReady = true;

    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: NavigationService.navigatorKey,
        home: const NotificationsScreen(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Follow-up Digest'));
    await tester.pumpAndSettle();

    expect(find.byType(FollowUpsScreen), findsOneWidget);
    expect(find.byType(LeadDetailsScreen), findsNothing);
    expect(find.byType(LeadFollowUpDetailsScreen), findsNothing);
  });

  testWidgets('Tapping Update Staff / Create Staff in-app notification opens Staff screen and never LeadDetailsScreen', (tester) async {
    final api = _RecordingApiClient((url, {queryParameters}) async {
      return _okResponse(url, {
        'success': true,
        'data': {
          'content': [
            {
              'id': 'notif-staff-update',
              'title': 'Staff Updated',
              'message': 'Updated staff member Priya',
              'notificationType': 'STAFF',
              'referenceType': 'STAFF',
              'referenceId': 'staff-55',
              'isRead': false,
              'createdAt': '2026-12-10T10:15:00',
            },
            {
              'id': 'notif-staff-create',
              'title': 'Create Staff',
              'message': 'New staff member onboarded',
              'notificationType': 'STAFF',
              'referenceType': 'STAFF',
              'referenceId': null,
              'isRead': false,
              'createdAt': '2026-12-10T10:14:00',
            },
          ],
          'last': true,
          'totalPages': 1,
        },
      });
    });
    await _registerNavDependencies(api);
    NavigationService.isAppReady = true;

    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: NavigationService.navigatorKey,
        home: const NotificationsScreen(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Staff Updated'));
    await tester.pumpAndSettle();

    final detail = tester.widget<StaffDetailScreen>(find.byType(StaffDetailScreen));
    expect(detail.staff.id, 'staff-55');
    expect(find.byType(LeadDetailsScreen), findsNothing);

    Navigator.of(tester.element(find.byType(StaffDetailScreen))).pop();
    await tester.pumpAndSettle();

    await tester.tap(find.text('Create Staff'));
    await tester.pumpAndSettle();

    expect(find.byType(StaffListScreen), findsOneWidget);
    expect(find.byType(LeadDetailsScreen), findsNothing);
  });

  testWidgets('Foreground in-app notification banner routes Lead and Follow-up taps directly', (tester) async {
    final api = _RecordingApiClient((url, {queryParameters}) async {
      return _okResponse(url, const {'success': true, 'data': []});
    });
    await _registerNavDependencies(api);
    NavigationService.isAppReady = true;

    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: NavigationService.navigatorKey,
        home: const Scaffold(body: Center(child: Text('Dashboard'))),
      ),
    );
    await tester.pumpAndSettle();

    NavigationService.showInAppNotificationBanner(
      title: 'Follow-up Due',
      body: 'Follow-up scheduled with Test Lead',
      type: 'FOLLOWUP',
      data: const {
        'notificationType': 'FOLLOWUP',
        'referenceType': 'LEAD',
        'referenceId': 'lead-banner-1',
      },
      onTap: () => NotificationService.handleNotificationNavigation(
        type: 'FOLLOWUP',
        title: 'Follow-up Due',
        body: 'Follow-up scheduled with Test Lead',
        data: const {
          'notificationType': 'FOLLOWUP',
          'referenceType': 'LEAD',
          'referenceId': 'lead-banner-1',
        },
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Follow-up Due'), findsOneWidget);
    await tester.tap(find.text('Follow-up Due'));
    await tester.pumpAndSettle();

    final fuScreen = tester.widget<LeadFollowUpDetailsScreen>(
      find.byType(LeadFollowUpDetailsScreen),
    );
    expect(fuScreen.leadId, 'lead-banner-1');
  });

  testWidgets('Lead notification without referenceId resolves lead by name from message and opens LeadDetailsScreen', (tester) async {
    final api = _RecordingApiClient((url, {queryParameters}) async {
      return _okResponse(url, {
        'success': true,
        'data': {
          'content': [
            {
              'id': 'notif-lead-no-ref',
              'title': 'New Lead Created',
              'message': "You have been assigned to new lead 'Vetrivel (26 File)'",
              'notificationType': 'LEAD',
              'referenceType': 'LEAD',
              'referenceId': null,
              'isRead': false,
              'createdAt': '2026-12-10T10:20:00',
            },
          ],
          'last': true,
          'totalPages': 1,
        },
      });
    });
    await _registerNavDependencies(api);
    NavigationService.isAppReady = true;

    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: NavigationService.navigatorKey,
        home: const NotificationsScreen(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('New Lead Created'));
    await tester.pumpAndSettle();

    final screen = tester.widget<LeadDetailsScreen>(find.byType(LeadDetailsScreen));
    expect(screen.leadId, 'lead-vetrivel-1');

    Navigator.of(tester.element(find.byType(LeadDetailsScreen))).pop();
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
  });

  testWidgets('FCM lead payload with notificationType LEAD and id opens LeadDetailsScreen', (tester) async {
    final api = _RecordingApiClient((url, {queryParameters}) async {
      return _okResponse(url, const {'success': true, 'data': []});
    });
    await _registerNavDependencies(api);
    NavigationService.isAppReady = true;

    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: NavigationService.navigatorKey,
        home: const Scaffold(body: Center(child: Text('Home'))),
      ),
    );
    await tester.pumpAndSettle();

    await NotificationService.handleNotificationNavigation(
      id: 'lead-fcm-direct',
      type: 'LEAD',
      title: 'Lead Created',
      body: 'New lead added',
      data: const {
        'notificationType': 'LEAD',
        'id': 'lead-fcm-direct',
      },
    );
    await tester.pumpAndSettle();

    final screen = tester.widget<LeadDetailsScreen>(find.byType(LeadDetailsScreen));
    expect(screen.leadId, 'lead-fcm-direct');

    Navigator.of(tester.element(find.byType(LeadDetailsScreen))).pop();
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
  });
}
