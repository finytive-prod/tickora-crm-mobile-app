import 'package:dartz/dartz.dart';
import 'package:dio/dio.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:crm_mobile/core/network/api_client.dart';
import 'package:crm_mobile/models/lead.dart';
import 'package:crm_mobile/models/lead_filter_params.dart';
import 'package:crm_mobile/repositories/leads_repository.dart';

class _FakeApiClient extends Fake implements ApiClient {
  String? lastPostUrl;
  Map<String, dynamic>? lastPostQuery;
  dynamic lastPostData;
  int getCalls = 0;
  dynamic nextPostResponse;

  @override
  Future<Response> get(
    String url, {
    Map<String, dynamic>? queryParameters,
    Options? options,
    CancelToken? cancelToken,
    ProgressCallback? onReceiveProgress,
  }) async {
    getCalls++;
    return Response(
      requestOptions: RequestOptions(path: url),
      statusCode: 200,
      data: {'statusCode': 200, 'success': true, 'data': {'content': []}},
    );
  }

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
    lastPostQuery = queryParameters;
    lastPostData = data;
    return Response(
      requestOptions: RequestOptions(path: url),
      statusCode: 200,
      data: nextPostResponse,
    );
  }
}

void main() {
  setUp(() {
    dotenv.loadFromString(envString: 'BASE_URL=https://qa.69-46-84-35.sslip.io\n');
  });

  test('getLeads with active filters calls POST /leads/filter and parses data.leads.content', () async {
    final client = _FakeApiClient()
      ..nextPostResponse = {
        'statusCode': 200,
        'success': true,
        'message': 'Leads retrieved',
        'data': {
          'columns': [
            {'fieldName': 'leadname', 'label': 'Lead Name', 'visible': true, 'order': 1},
          ],
          'leads': {
            'content': [
              {
                'id': 'a0efa477-5a19-446e-a75d-1367e998ac1f',
                'leadNumber': 'LD000037',
                'firstName': 'Cam',
                'lastName': 'A',
                'companyName': 'Camp',
                'email': 'cama@gmail.com',
                'phone': '7887878756',
                'alternatePhone': '9098877665',
                'source': {
                  'id': '2bc67af0-da58-4868-b331-f34d0df88c43',
                  'name': 'Google',
                  'category': 'SEARCH_ENGINE',
                  'description': 'Google PPC campaign inbound leads',
                  'active': true,
                },
                'status': {
                  'id': '1f14d396-f9fe-4a19-9a3d-0b4ca3fd9935',
                  'statusName': 'Fresh',
                  'displayOrder': 1,
                  'color': '#3B82F6',
                  'isDefault': true,
                  'isClosed': false,
                  'isActive': null,
                  'level': null,
                },
                'priority': 'LOW',
                'ownerUserId': '9e06a777-aebf-52d2-8c97-80158d9d99f4',
                'ownerUserName': 'Test Account',
                'createdBy': '9e06a777-aebf-52d2-8c97-80158d9d99f4',
                'createdByName': 'Test Account',
                'createdAt': '2026-12-03T16:45:49.778135',
                'customFields': [],
              },
            ],
            'totalElements': 14,
          },
        },
      };

    final repo = LeadsRepositoryImpl(apiClient: client);
    final result = await repo.getLeads(
      0,
      10,
      isActive: true,
      filterParams: const LeadFilterParams(
        statusIds: ['1f14d396-f9fe-4a19-9a3d-0b4ca3fd9935'],
        assignedToIds: ['9e06a777-aebf-52d2-8c97-80158d9d99f4'],
        startDate: '2026-11-03',
        endDate: '2026-12-31',
      ),
    );

    expect(client.getCalls, 0);
    expect(
      client.lastPostUrl,
      'https://qa.69-46-84-35.sslip.io/api/crm/lead-service/leads/filter',
    );
    expect(client.lastPostQuery, {'page': 0, 'size': 10});
    expect(client.lastPostData, {
      'sourceIds': <String>[],
      'statusIds': ['1f14d396-f9fe-4a19-9a3d-0b4ca3fd9935'],
      'priorities': <String>[],
      'createdByIds': <String>[],
      'assignedToIds': ['9e06a777-aebf-52d2-8c97-80158d9d99f4'],
      'startDate': '2026-11-03',
      'endDate': '2026-12-31',
      'isActive': true,
      'search': '',
    });

    expect(result, isA<Right<dynamic, List<Lead>>>());
    final leads = result.getOrElse(() => []);
    expect(leads, hasLength(1));
    expect(leads.first.leadNumber, 'LD000037');
    expect(leads.first.firstName, 'Cam');
    expect(leads.first.status?.statusName, 'Fresh');
    expect(leads.first.source?.name, 'Google');
    expect(leads.first.ownerUserName, 'Test Account');
  });
}
