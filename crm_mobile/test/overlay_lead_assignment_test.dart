import 'dart:convert';
import 'package:crm_mobile/core/error/failure.dart';
import 'package:crm_mobile/core/network/api_client.dart';
import 'package:crm_mobile/core/services/auto_call_recording_uploader.dart';
import 'package:crm_mobile/core/services/call_recording_service.dart';
import 'package:crm_mobile/injection/injection.dart';
import 'package:crm_mobile/models/dialpad_lead_search_result.dart';
import 'package:crm_mobile/repositories/leads_repository.dart';
import 'package:dartz/dartz.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockQuickInviteApiClient extends Fake implements ApiClient {
  dynamic responseData;
  String? lastPostUrl;
  Options? lastOptions;

  _MockQuickInviteApiClient(this.responseData);

  @override
  Future<Response> post(
    String url, {
    dynamic data,
    Map<String, dynamic>? queryParameters,
    Options? options,
    CancelToken? cancelToken,
    ProgressCallback? onSendProgress,
    ProgressCallback? onReceiveProgress,
  }) async {
    lastPostUrl = url;
    lastOptions = options;
    return Response(
      requestOptions: RequestOptions(path: url),
      statusCode: 201,
      data: responseData,
    );
  }
}

class _StubOverlayLeadsRepo extends Fake implements LeadsRepository {
  DialpadLeadSearchResult nextResult = DialpadLeadSearchResult(
    alreadyMapped: false,
  );
  Future<Either<Failure, void>> Function(Map<String, dynamic> data)? onQuickInvite;
  int calls = 0;
  int quickInviteCalls = 0;

  @override
  Future<Either<Failure, DialpadLeadSearchResult>> searchLeadByNumber(
    String phoneNumber,
  ) async {
    calls++;
    return Right(nextResult);
  }

  @override
  Future<Either<Failure, void>> quickInviteLead(
    Map<String, dynamic> data,
  ) async {
    quickInviteCalls++;
    if (onQuickInvite != null) return onQuickInvite!(data);
    return const Right(null);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('com.example.crm_mobile/call_recording');
  final List<MethodCall> outgoingCalls = [];

  setUp(() async {
    outgoingCalls.clear();
    CallRecordingService.resetOverlayQueueStateForTesting();
    AutoCallRecordingUploader.resetCallDedupStateForTesting();
    dotenv.loadFromString(
      envString: 'BASE_URL=https://qa.69-46-84-35.sslip.io\n',
    );
    SharedPreferences.setMockInitialValues({
      'userId': 'user-me',
      'userName': 'Current Staff',
    });
    await sl.reset();
    final prefs = await SharedPreferences.getInstance();
    sl.registerSingleton<SharedPreferences>(prefs);

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      outgoingCalls.add(call);
      if (call.method == 'isCallOngoing') return false;
      return true;
    });
  });

  tearDown(() async {
    CallRecordingService.resetOverlayQueueStateForTesting();
    AutoCallRecordingUploader.resetCallDedupStateForTesting();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await sl.reset();
  });

  group('Overlay lead assignment detection', () {
    test('marks other staff lead with canView=false as isAssignedToOther with owner name',
        () async {
      final repo = _StubOverlayLeadsRepo()
        ..nextResult = DialpadLeadSearchResult(
          alreadyMapped: true,
          leadId: 'lead-other-1',
          name: 'Raj Patel',
          assignedToId: 'staff-other-2',
          assignedToName: 'Owner One',
          assignedToInfo: 'Owner One - TELE_CALLER',
          canView: false,
        );
      sl.registerSingleton<LeadsRepository>(repo);

      CallRecordingService.initializeOverlayListener();
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(
          const MethodCall('onCallDetected', {'phoneNumber': '9876501215'}),
        ),
        (_) {},
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));

      final update = outgoingCalls
          .where((c) => c.method == 'updateFloatingCardLeadInfo')
          .toList();
      expect(update, isNotEmpty);
      final args = Map<String, dynamic>.from(update.last.arguments as Map);
      expect(args['isExisting'], isTrue);
      expect(args['isAssignedToOther'], isTrue);
      expect(args['isAssignedToMe'], isFalse);
      expect(args['assignedToName'], 'Owner One');
      expect(args['badgeMessage'], 'ASSIGNED TO OWNER ONE');
      expect(args['leadId'], '');
    });

    test('falls back to assignedToInfo when assignedToName is empty string', () {
      final payload = CallRecordingService.resolveOverlayLeadPayload(
        phone: '9876501216',
        found: true,
        leadName: 'Priya',
        leadId: 'lead-2',
        assignedToName: '',
        assignedToId: '',
        canView: false,
        currentUserId: 'user-me',
        currentUserName: 'Current Staff',
      );

      expect(payload['isExisting'], isTrue);
      expect(payload['isAssignedToOther'], isTrue);
      expect(payload['isAssignedToMe'], isFalse);
      expect(payload['assignedToName'], 'Another Staff');
      expect(payload['badgeMessage'], 'ASSIGNED TO ANOTHER STAFF');
    });

    test('assigns to other when other staff has canView=true and different assignedToId',
        () {
      final payload = CallRecordingService.resolveOverlayLeadPayload(
        phone: '9876501217',
        found: true,
        leadName: 'Kiran',
        leadId: 'lead-3',
        assignedToName: 'Ramesh',
        assignedToId: 'staff-99',
        canView: true,
        currentUserId: 'user-me',
        currentUserName: 'Current Staff',
      );

      expect(payload['isExisting'], isTrue);
      expect(payload['isAssignedToOther'], isTrue);
      expect(payload['isAssignedToMe'], isFalse);
      expect(payload['assignedToName'], 'Ramesh');
      expect(payload['badgeMessage'], 'ASSIGNED TO RAMESH');
    });

    test('treats own lead cleanly as isAssignedToMe', () {
      final payload = CallRecordingService.resolveOverlayLeadPayload(
        phone: '9876501218',
        found: true,
        leadName: 'Sita',
        leadId: 'lead-4',
        assignedToName: 'Current Staff',
        assignedToId: 'user-me',
        canView: true,
        currentUserId: 'user-me',
        currentUserName: 'Current Staff',
      );

      expect(payload['isExisting'], isTrue);
      expect(payload['isAssignedToMe'], isTrue);
      expect(payload['isAssignedToOther'], isFalse);
      expect(payload['badgeMessage'], 'LEAD ALREADY EXISTS');
    });
  });

  group('Overlay slow-network resilience & queue sync', () {
    test('quickInviteLeadReturningId extracts leadId and uses extended timeouts', () async {
      final api = _MockQuickInviteApiClient({
        'success': true,
        'data': {'id': 'lead-created-99'},
      });
      final repo = LeadsRepositoryImpl(apiClient: api);

      final res = await repo.quickInviteLeadReturningId({'phone': '9876501299'});

      expect(api.lastPostUrl, endsWith('/leads/quick-invite'));
      expect(api.lastOptions?.sendTimeout, const Duration(seconds: 25));
      expect(api.lastOptions?.receiveTimeout, const Duration(seconds: 30));
      expect(res.getOrElse(() => null), 'lead-created-99');
    });

    test('queues overlay quick-add on slow network timeout and flushes lead + call cache when network recovers', () async {
      final repo = _StubOverlayLeadsRepo()
        ..onQuickInvite = (_) async => const Left(ServerFailure('Connection timed out'));
      sl.registerSingleton<LeadsRepository>(repo);

      CallRecordingService.initializeOverlayListener();
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(
          const MethodCall('onQuickAddLeadFromOverlay', {'phoneNumber': '+91 9876501299'}),
        ),
        (_) {},
      );
      await Future<void>.delayed(const Duration(milliseconds: 30));

      final update = outgoingCalls
          .where((c) => c.method == 'updateFloatingCardLeadInfo')
          .toList();
      expect(update, isNotEmpty);
      final args = Map<String, dynamic>.from(update.last.arguments as Map);
      expect(args['badgeMessage'], 'QUEUED - WILL SYNC');

      final prefs = sl<SharedPreferences>();
      final queuedRaw = prefs.getString('pending_overlay_quick_invites');
      expect(queuedRaw, isNotNull);
      final queuedList = jsonDecode(queuedRaw!) as List;
      expect(queuedList, hasLength(1));
      expect((queuedList.first as Map)['phoneNumber'], '9876501299');

      // Now simulate network recovering: quick-invite succeeds and lookup returns new leadId
      var searchAttempt = 0;
      await sl.unregister<LeadsRepository>();
      // First search returns not yet mapped, invite succeeds, second search returns mapped leadId
      final dualRepo = _DualSearchStubRepo(onSearch: () {
        searchAttempt++;
        if (searchAttempt == 1) {
          return DialpadLeadSearchResult(alreadyMapped: false);
        }
        return DialpadLeadSearchResult(
          alreadyMapped: true,
          leadId: 'lead-queued-1',
          name: 'quick call user',
        );
      });
      sl.registerSingleton<LeadsRepository>(dualRepo);

      final flushRes = await CallRecordingService.flushPendingOverlayQuickInvites();
      expect(flushRes.flushedAny, isTrue);
      expect(flushRes.hasPending, isFalse);
      expect(dualRepo.quickInviteCalls, 1);
      expect(prefs.getString('pending_overlay_quick_invites'), isNull);
      expect(
        AutoCallRecordingUploader.getCachedLeadPhones('lead-queued-1'),
        contains('9876501299'),
      );
    });

    test('flushPendingOverlayQuickInvites resolves leadCreated queue entry without duplicate quick-invite POST', () async {
      final prefs = sl<SharedPreferences>();
      await prefs.setString(
        'pending_overlay_quick_invites',
        jsonEncode([
          {
            'phoneNumber': '9876501288',
            'assignedTo': 'user-me',
            'callStartTimestamp': DateTime.now().millisecondsSinceEpoch,
            'leadCreated': true,
          },
        ]),
      );

      final repo = _StubOverlayLeadsRepo()
        ..nextResult = DialpadLeadSearchResult(
          alreadyMapped: true,
          leadId: 'lead-existing-88',
          name: 'quick call user',
        );
      sl.registerSingleton<LeadsRepository>(repo);

      final flushRes = await CallRecordingService.flushPendingOverlayQuickInvites();

      expect(flushRes.flushedAny, isTrue);
      expect(flushRes.hasPending, isFalse);
      expect(repo.quickInviteCalls, 0);
      expect(prefs.getString('pending_overlay_quick_invites'), isNull);
      expect(
        AutoCallRecordingUploader.getCachedLeadPhones('lead-existing-88'),
        contains('9876501288'),
      );
    });
  });
}

class _DualSearchStubRepo extends _StubOverlayLeadsRepo {
  final DialpadLeadSearchResult Function() onSearch;
  _DualSearchStubRepo({required this.onSearch});

  @override
  Future<Either<Failure, DialpadLeadSearchResult>> searchLeadByNumber(
    String phoneNumber,
  ) async {
    calls++;
    return Right(onSearch());
  }
}
