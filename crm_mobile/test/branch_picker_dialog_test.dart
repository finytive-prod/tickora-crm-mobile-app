import 'package:crm_mobile/core/network/api_client.dart';
import 'package:crm_mobile/models/branch.dart';
import 'package:crm_mobile/repositories/branch_repository.dart';
import 'package:crm_mobile/widgets/branch_picker_dialog.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _ActiveBranchApiClient extends Fake implements ApiClient {
  String? lastGetUrl;

  @override
  Future<Response<dynamic>> get(
    String url, {
    Map<String, dynamic>? queryParameters,
    Options? options,
    CancelToken? cancelToken,
    ProgressCallback? onReceiveProgress,
  }) async {
    lastGetUrl = url;
    return Response(
      requestOptions: RequestOptions(path: url),
      statusCode: 200,
      data: const {
        'statusCode': 200,
        'success': true,
        'message': 'Active branches retrieved successfully',
        'data': [
          {
            'id': '4d5f63c6-2dde-4188-b33f-96edf38ed5a4',
            'branchName': 'Chengalpattu branch',
            'address': 'Chengalpattu',
            'isActive': true,
          },
          {
            'id': '8fdf4936-88e5-43be-8f02-6b333f26e4b6',
            'branchName': 'Trichy Branch',
            'address': 'Trichy',
            'isActive': true,
          },
        ],
      },
    );
  }
}

void main() {
  test('BranchRepository.getActiveBranches calls GET /settings/branches/active', () async {
    final api = _ActiveBranchApiClient();
    final repo = BranchRepository(apiClient: api);

    final res = await repo.getActiveBranches();
    expect(res.isRight(), isTrue);
    expect(api.lastGetUrl, endsWith('/settings/branches/active'));
    final branches = res.getOrElse(() => const <Branch>[]);
    expect(branches.length, 2);
    expect(branches.first.branchName, 'Chengalpattu branch');
  });

  test('isMetAtOfficeStatus matches Met at Office case-insensitively', () {
    expect(BranchPickerDialog.isMetAtOfficeStatus('Met at Office'), isTrue);
    expect(BranchPickerDialog.isMetAtOfficeStatus('  met  at office '), isTrue);
    expect(BranchPickerDialog.isMetAtOfficeStatus('Fresh'), isFalse);
  });

  testWidgets('BranchPickerDialog requires branch selection before confirming', (tester) async {
    final api = _ActiveBranchApiClient();
    final repo = BranchRepository(apiClient: api);
    Branch? picked;

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: ElevatedButton(
              onPressed: () async {
                picked = await BranchPickerDialog.show(context, repository: repo);
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    // Confirm button is disabled until a branch is chosen
    final confirmBtnBefore = tester.widget<ElevatedButton>(
      find.widgetWithText(ElevatedButton, 'Confirm'),
    );
    expect(confirmBtnBefore.onPressed, isNull);

    // Select a branch from dropdown
    await tester.tap(find.byType(DropdownButtonFormField<Branch>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Chengalpattu branch (Chengalpattu)').last);
    await tester.pumpAndSettle();

    final confirmBtnAfter = tester.widget<ElevatedButton>(
      find.widgetWithText(ElevatedButton, 'Confirm'),
    );
    expect(confirmBtnAfter.onPressed, isNotNull);

    await tester.tap(find.text('Confirm'));
    await tester.pumpAndSettle();

    expect(picked?.id, '4d5f63c6-2dde-4188-b33f-96edf38ed5a4');
    expect(picked?.branchName, 'Chengalpattu branch');
  });
}
