import 'package:crm_mobile/blocs/leads_bloc.dart';
import 'package:crm_mobile/blocs/leads_event.dart';
import 'package:crm_mobile/core/error/failure.dart';
import 'package:crm_mobile/core/network/api_client.dart';
import 'package:crm_mobile/core/network/api_exception.dart';
import 'package:crm_mobile/core/services/privilege_service.dart';
import 'package:crm_mobile/core/utils/dropdown_cache_helper.dart';
import 'package:crm_mobile/injection/injection.dart';
import 'package:crm_mobile/models/lead.dart';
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
import 'package:crm_mobile/widgets/custom_dropdown_field.dart';
import 'package:dartz/dartz.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logger/logger.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockSourceApiClient extends Fake implements ApiClient {
  final List<String> requestedUrls = [];
  final Future<Response> Function(String url, Map<String, dynamic>? query)
      handler;

  _MockSourceApiClient(this.handler);

  @override
  Future<Response> get(
    String url, {
    Map<String, dynamic>? queryParameters,
    Options? options,
    CancelToken? cancelToken,
    ProgressCallback? onReceiveProgress,
  }) async {
    requestedUrls.add(url);
    return handler(url, queryParameters);
  }

  @override
  Future<Response> post(
    String url, {
    data,
    Map<String, dynamic>? queryParameters,
    Options? options,
    CancelToken? cancelToken,
    ProgressCallback? onSendProgress,
    ProgressCallback? onReceiveProgress,
  }) async {
    requestedUrls.add('POST:$url');
    return handler('POST:$url', queryParameters);
  }
}

class _StubLeadsRepo extends Fake implements LeadsRepository {
  List<Lead> leadsResult;

  _StubLeadsRepo({this.leadsResult = const []});

  @override
  Future<Either<Failure, List<Lead>>> getLeads(
    int page,
    int size, {
    String? statusId,
    bool? isActive,
    LeadFilterParams? filterParams,
    String? searchQuery,
  }) async =>
      Right(leadsResult);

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
      const Left(ServerFailure('Access denied'));
}

class _SwitchableGetLeadSourcesUseCase extends GetLeadSourcesUseCase {
  Either<Failure, List<LeadSource>> response;

  _SwitchableGetLeadSourcesUseCase(super.repository, this.response);

  @override
  Future<Either<Failure, List<LeadSource>>> call() async => response;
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

DioException _httpError(String url, int statusCode) {
  final req = RequestOptions(path: url);
  return DioException(
    requestOptions: req,
    type: DioExceptionType.badResponse,
    response: Response(requestOptions: req, statusCode: statusCode),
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

  group('SettingsRepositoryImpl.getLeadSources fallbacks', () {
    test('falls back to /leads/sources when /lead-settings/sources returns 403',
        () async {
      final client = _MockSourceApiClient((url, _) async {
        if (url.endsWith('/lead-settings/sources') ||
            url.endsWith('/lead-settings/sources?isActive=true')) {
          throw _httpError(url, 403);
        }
        if (url.endsWith('/leads/sources')) {
          return Response(
            requestOptions: RequestOptions(path: url),
            statusCode: 200,
            data: {
              'statusCode': 200,
              'success': true,
              'data': {
                'content': [
                  {'id': 's1', 'name': 'Google', 'category': 'DIGITAL'},
                  {'id': 2, 'sourceName': 'Website', 'active': true},
                ],
              },
            },
          );
        }
        throw _httpError(url, 404);
      });

      final repo = SettingsRepositoryImpl(apiClient: client);
      final result = await repo.getLeadSources();

      expect(result.isRight(), isTrue);
      final sources = result.getOrElse(() => []);
      expect(sources.map((s) => '${s.id}:${s.name}').toList(), [
        's1:Google',
        '2:Website',
      ]);
    });

    test('derives unique sources from /leads when all source endpoints return 403',
        () async {
      final client = _MockSourceApiClient((url, _) async {
        if (url.endsWith('/leads')) {
          return Response(
            requestOptions: RequestOptions(path: url),
            statusCode: 200,
            data: {
              'statusCode': 200,
              'success': true,
              'data': {
                'content': [
                  {
                    'id': 'l1',
                    'source': {'id': 's-fb', 'name': 'Facebook'},
                  },
                  {
                    'id': 'l2',
                    'source': {'id': 's-gg', 'name': 'Google'},
                  },
                  {
                    'id': 'l3',
                    'source': {'id': 's-fb', 'name': 'Facebook'},
                  },
                ],
              },
            },
          );
        }
        throw _httpError(url, 403);
      });

      final repo = SettingsRepositoryImpl(apiClient: client);
      final result = await repo.getLeadSources();

      expect(result.isRight(), isTrue);
      final sources = result.getOrElse(() => []);
      expect(sources.map((s) => s.name).toList(), ['Facebook', 'Google']);
    });

    test('stops immediately on 401 or timeout without cascading fallback calls',
        () async {
      final client401 = _MockSourceApiClient(
        (url, _) async => throw _httpError(url, 401),
      );
      final repo401 = SettingsRepositoryImpl(apiClient: client401);
      final res401 = await repo401.getLeadSources();
      expect(res401.isLeft(), isTrue);
      expect(client401.requestedUrls.length, 1);

      final clientTimeout = _MockSourceApiClient((url, _) async {
        throw DioException(
          requestOptions: RequestOptions(path: url),
          type: DioExceptionType.connectionTimeout,
        );
      });
      final repoTimeout = SettingsRepositoryImpl(apiClient: clientTimeout);
      final resTimeout = await repoTimeout.getLeadSources();
      expect(resTimeout.isLeft(), isTrue);
      expect(clientTimeout.requestedUrls.length, 1);

      final clientApiTimeout = _MockSourceApiClient((url, _) async {
        throw ApiException(message: 'Connection timed out');
      });
      final repoApiTimeout = SettingsRepositoryImpl(apiClient: clientApiTimeout);
      final resApiTimeout = await repoApiTimeout.getLeadSources();
      expect(resApiTimeout.isLeft(), isTrue);
      expect(clientApiTimeout.requestedUrls.length, 1);
    });
  });

  group('QuickInviteScreen Lead Source availability', () {
    Future<void> registerQuickInviteDeps({
      required LeadsRepository leadsRepo,
      required SettingsRepository settingsRepo,
      required GetLeadSourcesUseCase sourcesUseCase,
    }) async {
      final prefs = await SharedPreferences.getInstance();
      final client = _MockSourceApiClient(
        (url, _) async => Response(
          requestOptions: RequestOptions(path: url),
          statusCode: 200,
          data: const {'data': []},
        ),
      );
      sl.registerSingleton<SharedPreferences>(prefs);
      sl.registerSingleton<PrivilegeService>(
        PrivilegeService(apiClient: client, logger: Logger()),
      );
      sl.registerSingleton<LeadsRepository>(leadsRepo);
      sl.registerSingleton<SettingsRepository>(settingsRepo);
      sl.registerSingleton<GetLeadSourcesUseCase>(sourcesUseCase);
    }

    testWidgets(
      'populates enabled Lead Source dropdown from leads when source endpoint fails',
      (tester) async {
        final leadsRepo = _StubLeadsRepo(
          leadsResult: const [
            Lead(
              id: 'l1',
              leadNumber: 'LD-1',
              firstName: 'A',
              lastName: 'B',
              companyName: '',
              email: '',
              phone: '1234567890',
              source: LeadSource(
                id: 'src-gg',
                name: 'Google',
                category: '',
                description: '',
              ),
            ),
          ],
        );
        final settingsRepo = _StubSettingsRepo();
        final useCase = _SwitchableGetLeadSourcesUseCase(
          settingsRepo,
          const Left(ServerFailure('403 Forbidden')),
        );
        await registerQuickInviteDeps(
          leadsRepo: leadsRepo,
          settingsRepo: settingsRepo,
          sourcesUseCase: useCase,
        );

        final bloc = _createBloc(leadsRepo, settingsRepo)..add(const FetchLeads());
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

        expect(find.text('Google'), findsOneWidget);
        expect(find.byType(CustomDropdownField<String>), findsWidgets);
        expect(find.text('Tap to load lead sources'), findsNothing);
      },
    );

    testWidgets(
      'shows interactive reload selector when zero sources exist and loads on tap',
      (tester) async {
        final leadsRepo = _StubLeadsRepo();
        final settingsRepo = _StubSettingsRepo();
        final useCase = _SwitchableGetLeadSourcesUseCase(
          settingsRepo,
          const Left(ServerFailure('Temporary failure')),
        );
        await registerQuickInviteDeps(
          leadsRepo: leadsRepo,
          settingsRepo: settingsRepo,
          sourcesUseCase: useCase,
        );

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
        // Let the 1s automatic retry inside _fetchSourcesDirectly finish.
        await tester.pump();
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();

        expect(find.text('Tap to load lead sources'), findsOneWidget);

        useCase.response = const Right([
          LeadSource(
            id: 'src-web',
            name: 'Website',
            category: 'ONLINE',
            description: '',
          ),
        ]);
        await tester.tap(find.text('Tap to load lead sources'));
        await tester.pumpAndSettle();

        expect(find.text('Website'), findsOneWidget);
        expect(find.text('Tap to load lead sources'), findsNothing);
      },
    );

    testWidgets(
      'pre-populates cached lead sources on slow network timeout without blocking',
      (tester) async {
        final leadsRepo = _StubLeadsRepo();
        final settingsRepo = _StubSettingsRepo();
        final useCase = _SwitchableGetLeadSourcesUseCase(
          settingsRepo,
          const Left(ServerFailure('Connection timed out')),
        );
        await registerQuickInviteDeps(
          leadsRepo: leadsRepo,
          settingsRepo: settingsRepo,
          sourcesUseCase: useCase,
        );
        await sl<SharedPreferences>().setString('organizationId', 'org-slow');
        await DropdownCacheHelper.saveCachedSources(const [
          LeadSource(
            id: 'src-cached',
            name: 'Instagram',
            category: 'SOCIAL',
            description: '',
          ),
        ]);
        addTearDown(() async => DropdownCacheHelper.clear());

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

        expect(find.text('Instagram'), findsOneWidget);
        expect(find.text('Loading lead sources...'), findsNothing);
        expect(find.text('Tap to load lead sources'), findsNothing);
      },
    );

    testWidgets(
      'refreshes newly added backend lead sources in same session even when in-memory cache exists',
      (tester) async {
        final leadsRepo = _StubLeadsRepo();
        final settingsRepo = _SwitchableSettingsRepo(const Right([
          LeadSource(
            id: 'src-old',
            name: 'Website',
            category: 'ONLINE',
            description: '',
          ),
        ]));
        final useCase = _SwitchableGetLeadSourcesUseCase(
          settingsRepo,
          const Right([
            LeadSource(
              id: 'src-old',
              name: 'Website',
              category: 'ONLINE',
              description: '',
            ),
          ]),
        );
        await registerQuickInviteDeps(
          leadsRepo: leadsRepo,
          settingsRepo: settingsRepo,
          sourcesUseCase: useCase,
        );
        await sl<SharedPreferences>().setString('organizationId', 'org-refresh');
        addTearDown(() async => DropdownCacheHelper.clear());

        final bloc = _createBloc(leadsRepo, settingsRepo);
        addTearDown(bloc.close);

        // Prime in-memory LeadsBloc.cachedSources with the initial source.
        bloc.add(const FetchLeadSources());
        await tester.pumpAndSettle();
        expect(LeadsBloc.cachedSources?.map((s) => s.name), ['Website']);

        // Simulate a new Lead Source added on backend while app stays open.
        const updatedSources = [
          LeadSource(
            id: 'src-old',
            name: 'Website',
            category: 'ONLINE',
            description: '',
          ),
          LeadSource(
            id: 'src-new',
            name: 'WhatsApp Campaign',
            category: 'SOCIAL',
            description: '',
          ),
        ];
        settingsRepo.sourcesResponse = const Right(updatedSources);
        useCase.response = const Right(updatedSources);

        await tester.pumpWidget(
          MaterialApp(
            home: BlocProvider<LeadsBloc>.value(
              value: bloc,
              child: const QuickInviteScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Newly added source appears in dropdown items and updates persisted + bloc cache.
        await tester.tap(find.byType(DropdownButtonFormField<String>).first);
        await tester.pumpAndSettle();
        expect(find.text('WhatsApp Campaign'), findsWidgets);
        expect(
          LeadsBloc.cachedSources?.map((s) => s.name).toList(),
          ['Website', 'WhatsApp Campaign'],
        );
        expect(
          DropdownCacheHelper.loadCachedSources().map((s) => s.name).toList(),
          ['Website', 'WhatsApp Campaign'],
        );
      },
    );
  });
}

class _SwitchableSettingsRepo extends _StubSettingsRepo {
  Either<Failure, List<LeadSource>> sourcesResponse;

  _SwitchableSettingsRepo(this.sourcesResponse);

  @override
  Future<Either<Failure, List<LeadSource>>> getLeadSources() async =>
      sourcesResponse;
}
