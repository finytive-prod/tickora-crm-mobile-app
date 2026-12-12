import 'package:crm_mobile/blocs/staff_bloc.dart';
import 'package:crm_mobile/core/error/failure.dart';
import 'package:crm_mobile/core/network/api_client.dart';
import 'package:crm_mobile/core/services/privilege_service.dart';
import 'package:crm_mobile/injection/injection.dart';
import 'package:crm_mobile/models/staff_member.dart';
import 'package:crm_mobile/repositories/settings_repository.dart';
import 'package:crm_mobile/screens/staff/staff_detail_screen.dart';
import 'package:crm_mobile/usecases/create_staff_member_usecase.dart';
import 'package:crm_mobile/usecases/get_staff_member_by_id_usecase.dart';
import 'package:crm_mobile/usecases/get_staff_members_usecase.dart';
import 'package:crm_mobile/usecases/get_staff_stats_usecase.dart';
import 'package:crm_mobile/usecases/toggle_staff_status_usecase.dart';
import 'package:crm_mobile/usecases/update_staff_member_usecase.dart';
import 'package:dartz/dartz.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logger/logger.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _DummyApiClient extends Fake implements ApiClient {}

class _StubSettingsRepository extends Fake implements SettingsRepository {
  final StaffMember detail;
  _StubSettingsRepository(this.detail);

  @override
  Future<Either<Failure, StaffMember>> getStaffMemberById(String id) async =>
      Right(detail);
}

StaffBloc _buildStaffBloc(SettingsRepository repo) => StaffBloc(
      getStaffMembersUseCase: GetStaffMembersUseCase(repo),
      getStaffStatsUseCase: GetStaffStatsUseCase(repo),
      updateStaffMemberUseCase: UpdateStaffMemberUseCase(repo),
      toggleStaffStatusUseCase: ToggleStaffStatusUseCase(repo),
      createStaffMemberUseCase: CreateStaffMemberUseCase(repo),
      getStaffMemberByIdUseCase: GetStaffMemberByIdUseCase(repo),
    );

void main() {
  tearDown(() async => await sl.reset());

  test('StaffMemberModel.fromJson parses callTarget and callTimeTarget', () {
    final model = StaffMemberModel.fromJson({
      'id': 'staff-1',
      'fullName': 'Jane Doe',
      'email': 'jane@example.com',
      'phone': '9876543210',
      'createdAt': '2026-12-01T10:00:00Z',
      'callTarget': 50,
      'callTimeTarget': '02:00:00',
    });

    expect(model.callTarget, 50);
    expect(model.callTimeTarget, '02:00:00');
  });

  testWidgets('StaffDetailScreen displays separate Call Target & Time section', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await sl.reset();
    sl.registerSingleton<SharedPreferences>(prefs);
    final priv = PrivilegeService(apiClient: _DummyApiClient(), logger: Logger());
    priv.setPrivileges(['STAFF_READ'], replace: true);
    sl.registerSingleton<PrivilegeService>(priv);

    const initialStaff = StaffMember(
      id: 'staff-1',
      userCode: 'ST001',
      username: 'jane',
      email: 'jane@example.com',
      phone: '9876543210',
      accountStatus: 'ACTIVE',
      createdAt: '2026-12-01T10:00:00Z',
      fullName: 'Jane Doe',
      roles: ['TELE_CALLER'],
    );
    final loadedStaff = StaffMemberModel.fromJson({
      'id': 'staff-1',
      'userCode': 'ST001',
      'username': 'jane',
      'fullName': 'Jane Doe',
      'email': 'jane@example.com',
      'phone': '9876543210',
      'createdAt': '2026-12-01T10:00:00Z',
      'roles': ['TELE_CALLER'],
      'callTarget': 50,
      'callTimeTarget': '02:00:00',
    });

    final repo = _StubSettingsRepository(loadedStaff);
    sl.registerFactory<StaffBloc>(() => _buildStaffBloc(repo));

    await tester.pumpWidget(const MaterialApp(home: StaffDetailScreen(staff: initialStaff)));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(find.text('Call Target & Time'), 150, scrollable: find.byType(Scrollable));
    expect(find.text('Call Target & Time'), findsOneWidget);
    expect(find.text('Call Target'), findsOneWidget);
    expect(find.text('50'), findsOneWidget);
    expect(find.text('Call Time Target'), findsOneWidget);
    expect(find.text('02:00:00'), findsOneWidget);
  });
}
