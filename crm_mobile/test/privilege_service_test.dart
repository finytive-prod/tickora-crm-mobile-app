import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dartz/dartz.dart';
import 'package:logger/logger.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:crm_mobile/blocs/login_bloc.dart';
import 'package:crm_mobile/core/error/failure.dart';
import 'package:crm_mobile/core/services/privilege_service.dart';
import 'package:crm_mobile/injection/injection.dart';
import 'package:crm_mobile/core/network/api_client.dart';
import 'package:crm_mobile/core/utils/navigation_service.dart';
import 'package:crm_mobile/repositories/login_repository.dart';
import 'package:crm_mobile/screens/auth/login_screen.dart';
import 'package:crm_mobile/screens/more/more_screen.dart';
import 'package:crm_mobile/screens/more/permissions_screen.dart';
import 'package:crm_mobile/screens/notifications/notifications_screen.dart';
import 'package:crm_mobile/usecases/login_usecase.dart';
import 'package:dio/dio.dart';

class DummyApiClient implements ApiClient {
  final dynamic mockData;
  DummyApiClient({this.mockData});

  @override
  Future<Response> get(String url, {Map<String, dynamic>? queryParameters, Options? options, CancelToken? cancelToken, ProgressCallback? onReceiveProgress}) async {
    return Response(
      requestOptions: RequestOptions(path: url),
      data: mockData ?? {'success': true, 'data': {'privileges': ['STAFF_READ', 'DASHBOARD_READ']}},
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeLogoutRepository extends Fake implements LoginRepository {
  @override
  Future<Either<Failure, void>> logout({String? fcmToken}) async {
    await Future<void>.delayed(const Duration(milliseconds: 20));
    sl<PrivilegeService>().setPrivileges([], replace: true);
    return const Right(null);
  }
}

void main() {
  test('PrivilegeService matches STAFF_READ correctly', () async {
    final service = PrivilegeService(
      apiClient: DummyApiClient(),
      logger: Logger(),
    );

    await service.fetchPrivileges();
    expect(service.hasPrivilege('STAFF_READ'), isTrue);
  });

  test('PrivilegeService correctly parses backend module matrix and restricts unassigned permissions', () {
    final matrixData = [
      {'module': 'Lead Custom Fields', 'read': false, 'create': false, 'update': false, 'delete': false},
      {'module': 'Customers', 'read': true, 'create': true, 'update': true, 'delete': false},
      {'module': 'Leads', 'read': true, 'create': true, 'update': true, 'delete': false},
      {'module': 'Lead Assignments', 'read': false, 'create': false, 'update': false, 'delete': false},
      {'module': 'Reports', 'read': true, 'create': false, 'update': false, 'delete': false},
      {'module': 'Calendars', 'read': true, 'create': true, 'update': true, 'delete': false},
      {'module': 'Permissions', 'read': false, 'create': false, 'update': false, 'delete': false},
      {'module': 'Staffs', 'read': true, 'create': false, 'update': false, 'delete': true},
      {'module': 'Lead Sources', 'read': false, 'create': false, 'update': false, 'delete': false},
      {'module': 'Dashboards', 'read': true, 'create': true, 'update': true, 'delete': false},
    ];

    final parsed = PrivilegeService.parsePrivilegeList(matrixData);
    final service = PrivilegeService(
      apiClient: DummyApiClient(),
      logger: Logger(),
    );
    service.setPrivileges(parsed, replace: true);

    // Granted permissions
    expect(service.hasPrivilege('LEAD_READ'), isTrue);
    expect(service.hasPrivilege('CUSTOMER_READ'), isTrue);
    expect(service.hasPrivilege('REPORT_READ'), isTrue);
    expect(service.hasPrivilege('CALENDAR_READ'), isTrue);
    expect(service.hasPrivilege('STAFF_READ'), isTrue);
    expect(service.hasPrivilege('STAFF_DELETE'), isTrue);

    // Denied permissions (must NOT leak from LEAD_READ)
    expect(service.hasPrivilege('STAFF_UPDATE'), isFalse);
    expect(service.hasPrivilege('STAFF_CREATE'), isFalse);
    expect(service.hasPrivilege('LEAD_SOURCES_READ'), isFalse);
    expect(service.hasPrivilege('LEAD_SOURCE_READ'), isFalse);
    expect(service.hasPrivilege('LEAD_STATUS_READ'), isFalse);
    expect(service.hasPrivilege('LEAD_CUSTOM_FIELDS_READ'), isFalse);
    expect(service.hasPrivilege('PERMISSIONS_READ'), isFalse);
    expect(service.hasPrivilege('ROLES_READ'), isFalse);
    expect(service.canAssignLeads(), isFalse);
  });

  test('hasPrivilege enforces explicit permissions even for ADMIN or SUPERADMIN roles', () async {
    SharedPreferences.setMockInitialValues({'userRole': 'ADMIN'});
    final prefs = await SharedPreferences.getInstance();
    await sl.reset();
    sl.registerSingleton<SharedPreferences>(prefs);
    addTearDown(() async => await sl.reset());

    final service = PrivilegeService(
      apiClient: DummyApiClient(),
      logger: Logger(),
    );
    // Simulate role token + partial permissions without LEAD_DELETE
    service.setPrivileges(['ADMIN', 'SUPER_ADMIN', 'LEAD_READ', 'LEAD_UPDATE'], replace: true);

    expect(prefs.getString('userRole'), 'ADMIN');
    expect(service.hasPrivilege('LEAD_READ'), isTrue);
    expect(service.hasPrivilege('LEAD_UPDATE'), isTrue);
    expect(service.hasPrivilege('LEAD_DELETE'), isFalse);

    service.setPrivileges(['ADMIN', 'LEAD_READ', 'LEAD_DELETE'], replace: true);
    expect(service.hasPrivilege('LEAD_DELETE'), isTrue);
  });

  test('canAssignLeads requires explicit assignment privilege even for ADMIN', () async {
    SharedPreferences.setMockInitialValues({'userRole': 'ADMIN'});
    final prefs = await SharedPreferences.getInstance();
    await sl.reset();
    sl.registerSingleton<SharedPreferences>(prefs);
    addTearDown(() async => await sl.reset());

    final service = PrivilegeService(
      apiClient: DummyApiClient(),
      logger: Logger(),
    );

    service.setPrivileges(['LEAD_READ', 'LEAD_UPDATE'], replace: true);
    expect(service.canAssignLeads(), isFalse);

    service.setPrivileges(['LEAD_ASSIGN'], replace: true);
    expect(service.canAssignLeads(), isTrue);

    service.setPrivileges(['LEAD_ASSIGNMENTS_READ'], replace: true);
    expect(service.canAssignLeads(), isTrue);
  });

  test('hasPrivilege enforces strict backend permissions without shortcuts', () async {
    SharedPreferences.setMockInitialValues({'userRole': 'SUPERADMIN'});
    final prefs = await SharedPreferences.getInstance();
    await sl.reset();
    sl.registerSingleton<SharedPreferences>(prefs);
    addTearDown(() async => await sl.reset());

    final service = PrivilegeService(
      apiClient: DummyApiClient(),
      logger: Logger(),
    );

    service.setPrivileges(
      ['*', 'ALL', 'ADMIN', 'SUPER_ADMIN', 'DASHBOARD_READ', 'LEAD_READ', 'BLOCKLIST_READ'],
      replace: true,
    );

    expect(service.hasPrivilege('BLOCKLIST_READ'), isTrue);
    expect(service.hasPrivilege('BLOCKLIST_DELETE'), isFalse);
    expect(service.hasPrivilege('CALL_READ'), isFalse);
    expect(service.hasPrivilege('SETTINGS_READ'), isFalse);
  });

  test('parsePrivilegeList maps Call Logs and Blocklist without role leakage', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await sl.reset();
    sl.registerSingleton<SharedPreferences>(prefs);
    addTearDown(() async => await sl.reset());

    final parsed = PrivilegeService.parsePrivilegeList([
      {
        'role': 'ADMIN',
        'roleCode': 'SUPERADMIN',
        'moduleName': 'Call Logs',
        'read': true,
        'create': false,
        'update': false,
        'delete': false,
      },
      {
        'moduleName': 'Blocklist',
        'read': true,
        'delete': false,
      },
    ]);

    expect(parsed.contains('ADMIN'), isFalse);
    expect(parsed.contains('SUPERADMIN'), isFalse);

    final service = PrivilegeService(
      apiClient: DummyApiClient(),
      logger: Logger(),
    );
    service.setPrivileges(parsed, replace: true);

    expect(service.hasPrivilege('CALL_READ'), isTrue);
    expect(service.hasPrivilege('CALL_DELETE'), isFalse);
    expect(service.hasPrivilege('BLOCKLIST_READ'), isTrue);
    expect(service.hasPrivilege('BLOCKLIST_DELETE'), isFalse);
  });

  testWidgets('MoreScreen shows Call logs for all roles even without CALL_READ privilege', (tester) async {
    SharedPreferences.setMockInitialValues({
      'userName': 'Tele Caller',
      'userEmail': 'caller@example.com',
      'userRole': 'TELE_CALLER',
    });
    final prefs = await SharedPreferences.getInstance();
    await sl.reset();
    sl.registerSingleton<SharedPreferences>(prefs);
    final service = PrivilegeService(apiClient: DummyApiClient(), logger: Logger());
    service.setPrivileges(['LEAD_READ'], replace: true);
    sl.registerSingleton<PrivilegeService>(service);
    const channel = MethodChannel('com.example.crm_mobile/call_recording');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'getAppPermissionsStatus') return <String, bool>{};
      return null;
    });
    addTearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      await sl.reset();
    });

    await tester.pumpWidget(const MaterialApp(home: MoreScreen()));
    await tester.pump();

    expect(find.text('Call logs'), findsOneWidget);
    expect(find.text('Settings'), findsNothing);
  });

  testWidgets('MoreScreen logout dismisses loader even when Home tabs shift and unmount old MoreScreen', (tester) async {
    SharedPreferences.setMockInitialValues({
      'userName': 'Admin User',
      'userEmail': 'admin@example.com',
      'userRole': 'ADMIN',
    });
    final prefs = await SharedPreferences.getInstance();
    await sl.reset();
    sl.registerSingleton<SharedPreferences>(prefs);
    final service = PrivilegeService(apiClient: DummyApiClient(), logger: Logger());
    service.setPrivileges(['LEAD_READ'], replace: true);
    sl.registerSingleton<PrivilegeService>(service);
    final repo = _FakeLogoutRepository();
    sl.registerSingleton<LoginRepository>(repo);
    sl.registerFactory<LoginBloc>(() => LoginBloc(loginUseCase: LoginUseCase(repo)));
    addTearDown(() async {
      NavigationService.isLoginScreenActive = false;
      NavigationService.isAppReady = false;
      await sl.reset();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: AnimatedBuilder(
          animation: service,
          builder: (_, __) => IndexedStack(
            index: service.hasPrivilege('LEAD_READ') ? 1 : 0,
            children: service.hasPrivilege('LEAD_READ')
                ? const [SizedBox.shrink(), MoreScreen()]
                : const [MoreScreen()],
          ),
        ),
      ),
    );
    await tester.pump();

    await tester.scrollUntilVisible(find.text('Logout'), 100, scrollable: find.byType(Scrollable));
    await tester.ensureVisible(find.text('Logout'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Logout'));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(ElevatedButton, 'Logout'));
    await tester.pumpAndSettle();

    expect(find.text('Signing out...'), findsNothing);
    expect(find.byType(LoginScreen), findsOneWidget);
  });

  testWidgets('MoreScreen shows Notifications option and opens NotificationsScreen', (tester) async {
    SharedPreferences.setMockInitialValues({
      'userName': 'Tele Caller',
      'userEmail': 'caller@example.com',
      'userRole': 'TELE_CALLER',
    });
    final prefs = await SharedPreferences.getInstance();
    await sl.reset();
    sl.registerSingleton<SharedPreferences>(prefs);
    final service = PrivilegeService(apiClient: DummyApiClient(), logger: Logger());
    service.setPrivileges(['LEAD_READ'], replace: true);
    sl.registerSingleton<PrivilegeService>(service);
    const channel = MethodChannel('com.example.crm_mobile/call_recording');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'getAppPermissionsStatus') return <String, bool>{};
      return null;
    });
    addTearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      await sl.reset();
    });

    await tester.pumpWidget(const MaterialApp(home: MoreScreen()));
    await tester.pump();

    await tester.scrollUntilVisible(find.text('Notifications'), 100, scrollable: find.byType(Scrollable));
    await tester.ensureVisible(find.text('Notifications'));
    await tester.pumpAndSettle();
    expect(find.text('Notifications'), findsOneWidget);

    await tester.tap(find.text('Notifications'));
    await tester.pumpAndSettle();

    expect(find.byType(NotificationsScreen), findsOneWidget);
  });

  testWidgets('MoreScreen shows Permissions option and opens PermissionsScreen', (tester) async {
    SharedPreferences.setMockInitialValues({
      'userName': 'Tele Caller',
      'userEmail': 'caller@example.com',
      'userRole': 'TELE_CALLER',
    });
    final prefs = await SharedPreferences.getInstance();
    await sl.reset();
    sl.registerSingleton<SharedPreferences>(prefs);
    final service = PrivilegeService(apiClient: DummyApiClient(), logger: Logger());
    service.setPrivileges(['LEAD_READ'], replace: true);
    sl.registerSingleton<PrivilegeService>(service);
    const channel = MethodChannel('com.example.crm_mobile/call_recording');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'getAppPermissionsStatus') return <String, bool>{};
      return null;
    });
    addTearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      await sl.reset();
    });

    await tester.pumpWidget(const MaterialApp(home: MoreScreen()));
    await tester.pump();

    await tester.scrollUntilVisible(find.text('Permissions'), 100, scrollable: find.byType(Scrollable));
    await tester.ensureVisible(find.text('Permissions'));
    await tester.pumpAndSettle();
    expect(find.text('Permissions'), findsOneWidget);

    await tester.tap(find.text('Permissions'));
    await tester.pumpAndSettle();

    expect(find.byType(PermissionsScreen), findsOneWidget);
  });

  testWidgets('PermissionsScreen separates enabled vs need-to-enable and grants permission on toggle', (tester) async {
    const channel = MethodChannel('test.permissions.channel');
    final currentStatuses = <String, bool>{
      'phone': true,
      'callLog': true,
      'storage': false,
      'overlay': false,
      'notifications': false,
      'microphone': false,
      'contacts': false,
      'callScreening': false,
    };
    final calls = <String>[];

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      calls.add('${call.method}:${(call.arguments as Map?)?['key'] ?? ''}');
      if (call.method == 'getAppPermissionsStatus') {
        return Map<String, bool>.from(currentStatuses);
      }
      if (call.method == 'requestAppPermission') {
        final key = (call.arguments as Map)['key'] as String;
        currentStatuses[key] = true;
        return true;
      }
      return null;
    });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    await tester.pumpWidget(
      const MaterialApp(home: PermissionsScreen(channel: channel)),
    );
    await tester.pumpAndSettle();

    expect(find.text('2 of 8 Permissions Enabled'), findsOneWidget);
    expect(find.text('Need to Enable (6)'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Enabled (2)'),
      100,
      scrollable: find.byType(Scrollable),
    );
    expect(find.text('Enabled (2)'), findsOneWidget);

    // Toggle ON "Call Recordings & Storage"
    await tester.scrollUntilVisible(
      find.text('Call Recordings & Storage'),
      -100,
      scrollable: find.byType(Scrollable),
    );
    final storageRow = find.ancestor(
      of: find.text('Call Recordings & Storage'),
      matching: find.byType(ListTile),
    );
    await tester.ensureVisible(storageRow);
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: storageRow, matching: find.byType(Switch)),
    );
    await tester.pumpAndSettle();

    expect(calls.contains('requestAppPermission:storage'), isTrue);
    await tester.scrollUntilVisible(
      find.text('3 of 8 Permissions Enabled'),
      -100,
      scrollable: find.byType(Scrollable),
    );
    expect(find.text('3 of 8 Permissions Enabled'), findsOneWidget);
    expect(find.text('Need to Enable (5)'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Enabled (3)'),
      100,
      scrollable: find.byType(Scrollable),
    );
    expect(find.text('Enabled (3)'), findsOneWidget);

    // Toggle OFF already-enabled "Phone & Calls" opens settings
    final phoneRow = find.ancestor(
      of: find.text('Phone & Calls'),
      matching: find.byType(ListTile),
    );
    await tester.scrollUntilVisible(phoneRow, 100, scrollable: find.byType(Scrollable));
    await tester.ensureVisible(phoneRow);
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: phoneRow, matching: find.byType(Switch)),
    );
    await tester.pumpAndSettle();

    expect(calls.contains('openPermissionSettings:phone'), isTrue);
  });
}
