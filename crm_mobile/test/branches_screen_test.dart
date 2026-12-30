import 'package:crm_mobile/core/network/api_client.dart';
import 'package:crm_mobile/models/branch.dart';
import 'package:crm_mobile/repositories/branch_repository.dart';
import 'package:crm_mobile/screens/settings/branches_screen.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _RecordingBranchApiClient extends Fake implements ApiClient {
  final List<Map<String, dynamic>> requests = [];
  final List<Map<String, dynamic>> _store = [
    {
      'id': 'a9b3997f-44d4-4c8c-a7b7-545affcbc94f',
      'branchName': 'Vilupuram branch',
      'address': '',
      'isActive': true,
      'createdAt': '2026-12-12T15:21:16.503044',
      'updatedAt': '2026-12-12T15:21:16.503044',
    },
    {
      'id': '218cf4ff-ea6b-4e0c-9360-7ea1f0b8f52b',
      'branchName': 'Coimbatore branch',
      'address': 'Coimbatore',
      'isActive': false,
      'createdAt': '2026-12-12T11:30:26.542029',
      'updatedAt': '2026-12-12T11:30:26.542029',
    },
  ];

  @override
  Future<Response<dynamic>> get(
    String url, {
    Map<String, dynamic>? queryParameters,
    Options? options,
    CancelToken? cancelToken,
    ProgressCallback? onReceiveProgress,
  }) async {
    requests.add({'method': 'GET', 'url': url});
    return Response(
      requestOptions: RequestOptions(path: url),
      statusCode: 200,
      data: {
        'statusCode': 200,
        'success': true,
        'message': 'Branches retrieved successfully',
        'data': List<Map<String, dynamic>>.from(_store),
      },
    );
  }

  @override
  Future<Response<dynamic>> post(
    String url, {
    dynamic data,
    Map<String, dynamic>? queryParameters,
    Options? options,
    CancelToken? cancelToken,
    ProgressCallback? onSendProgress,
    ProgressCallback? onReceiveProgress,
  }) async {
    requests.add({'method': 'POST', 'url': url, 'data': data});
    final created = {
      'id': '4d5f63c6-2dde-4188-b33f-96edf38ed5a4',
      'branchName': data['branchName'],
      'address': data['address'],
      'isActive': true,
      'createdAt': '2026-12-14T10:50:50.9249439',
      'updatedAt': '2026-12-14T10:50:50.9249439',
    };
    _store.insert(0, created);
    return Response(
      requestOptions: RequestOptions(path: url),
      statusCode: 201,
      data: {
        'statusCode': 201,
        'success': true,
        'message': 'Branch created successfully',
        'data': created,
      },
    );
  }

  @override
  Future<Response<dynamic>> put(
    String url, {
    dynamic data,
    Map<String, dynamic>? queryParameters,
    Options? options,
    CancelToken? cancelToken,
    ProgressCallback? onSendProgress,
    ProgressCallback? onReceiveProgress,
  }) async {
    requests.add({'method': 'PUT', 'url': url, 'data': data});
    final id = url.split('/').last;
    final idx = _store.indexWhere((e) => e['id'] == id);
    if (idx != -1) {
      _store[idx] = {
        ..._store[idx],
        'branchName': data['branchName'],
        'address': data['address'],
      };
    }
    return Response(
      requestOptions: RequestOptions(path: url),
      statusCode: 200,
      data: {
        'statusCode': 200,
        'success': true,
        'message': 'Branch updated successfully',
        'data': idx != -1 ? _store[idx] : {'id': id, ...data, 'isActive': true},
      },
    );
  }
}

void main() {
  test('Branch.fromJson & BranchRepository handle GET, POST, and PUT /settings/branches', () async {
    final api = _RecordingBranchApiClient();
    final repo = BranchRepository(apiClient: api);

    final listRes = await repo.getBranches();
    expect(listRes.isRight(), isTrue);
    final items = listRes.getOrElse(() => const <Branch>[]);
    expect(items.length, 2);
    expect(items[0].branchName, 'Vilupuram branch');
    expect(items[1].isActive, isFalse);

    final createRes = await repo.createBranch(
      branchName: 'Chengalpattu branch',
      address: 'Chengalpattu',
    );
    expect(createRes.isRight(), isTrue);
    expect(api.requests[1]['method'], 'POST');
    expect(api.requests[1]['url'], endsWith('/settings/branches'));
    expect(api.requests[1]['data'], {
      'branchName': 'Chengalpattu branch',
      'address': 'Chengalpattu',
    });

    final updateRes = await repo.updateBranch(
      id: 'a9b3997f-44d4-4c8c-a7b7-545affcbc94f',
      branchName: 'Vilupuram Main',
      address: 'Vilupuram',
    );
    expect(updateRes.isRight(), isTrue);
    expect(api.requests[2]['method'], 'PUT');
    expect(
      api.requests[2]['url'],
      endsWith('/settings/branches/a9b3997f-44d4-4c8c-a7b7-545affcbc94f'),
    );
  });

  testWidgets('BranchesScreen lists, creates, and edits branches cleanly', (tester) async {
    final api = _RecordingBranchApiClient();
    final repo = BranchRepository(apiClient: api);

    await tester.pumpWidget(MaterialApp(home: BranchesScreen(repository: repo)));
    await tester.pumpAndSettle();

    expect(find.text('Vilupuram branch'), findsOneWidget);
    expect(find.text('Coimbatore branch'), findsOneWidget);
    expect(find.text('Active'), findsOneWidget);
    expect(find.text('Inactive'), findsOneWidget);

    // Create branch
    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).first, 'Chengalpattu branch');
    await tester.enterText(find.byType(TextFormField).last, 'Chengalpattu');
    await tester.tap(find.text('Create Branch'));
    await tester.pumpAndSettle();

    expect(find.text('Chengalpattu branch'), findsOneWidget);

    // Edit first branch
    await tester.tap(find.byIcon(Icons.edit_outlined).first);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).first, 'Chengalpattu Hub');
    await tester.tap(find.text('Update Branch'));
    await tester.pumpAndSettle();

    expect(find.text('Chengalpattu Hub'), findsOneWidget);
  });
}
