import 'package:flutter/material.dart';
import 'package:crm_mobile/core/network/api_client.dart';
import 'package:crm_mobile/core/theme/app_colors.dart';
import 'package:crm_mobile/injection/injection.dart';
import 'package:crm_mobile/models/branch.dart';
import 'package:crm_mobile/repositories/branch_repository.dart';
import 'package:crm_mobile/widgets/spinning_logo.dart';

class BranchPickerDialog extends StatefulWidget {
  final BranchRepository? repository;

  const BranchPickerDialog({super.key, this.repository});

  static bool isMetAtOfficeStatus(String? statusName) {
    final normalized = (statusName ?? '')
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'\s+'), ' ');
    return normalized == 'met at office' || normalized.contains('met at office');
  }

  static Future<Branch?> show(
    BuildContext context, {
    BranchRepository? repository,
  }) {
    return showDialog<Branch>(
      context: context,
      barrierDismissible: false,
      builder: (_) => BranchPickerDialog(repository: repository),
    );
  }

  @override
  State<BranchPickerDialog> createState() => _BranchPickerDialogState();
}

class _BranchPickerDialogState extends State<BranchPickerDialog> {
  late final BranchRepository _repo =
      widget.repository ?? BranchRepository(apiClient: sl<ApiClient>());

  List<Branch> _branches = [];
  Branch? _selectedBranch;
  bool _isLoading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadActiveBranches();
  }

  Future<void> _loadActiveBranches() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });

    final res = await _repo.getActiveBranches();
    if (!mounted) return;
    res.fold(
      (failure) => setState(() {
        _isLoading = false;
        _error = failure.message;
      }),
      (list) => setState(() {
        _isLoading = false;
        _branches = list;
        if (_selectedBranch != null &&
            !_branches.any((b) => b.id == _selectedBranch!.id)) {
          _selectedBranch = null;
        }
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: const Row(
        children: [
          Icon(Icons.location_city_outlined, color: AppColors.primary, size: 22),
          SizedBox(width: 10),
          Expanded(
            child: Text(
              'Select Branch',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.bold,
                color: AppColors.textPrimary,
              ),
            ),
          ),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Branch selection is required for "Met at Office".',
            style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
          ),
          const SizedBox(height: 14),
          if (_isLoading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: Center(child: SpinningLogo(size: 44)),
            )
          else if (_error != null)
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _error!,
                  style: const TextStyle(color: AppColors.primary, fontSize: 12.5),
                ),
                const SizedBox(height: 8),
                TextButton.icon(
                  onPressed: _loadActiveBranches,
                  icon: const Icon(Icons.refresh, size: 16),
                  label: const Text('Retry'),
                ),
              ],
            )
          else if (_branches.isEmpty)
            const Text(
              'No active branches available. Please add an active branch in Settings.',
              style: TextStyle(color: AppColors.primary, fontSize: 13),
            )
          else
            DropdownButtonFormField<Branch>(
              initialValue: _selectedBranch,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: 'Branch *',
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 12,
                ),
              ),
              hint: const Text('Choose a branch'),
              items: _branches
                  .map(
                    (b) => DropdownMenuItem<Branch>(
                      value: b,
                      child: Text(
                        b.address.isNotEmpty
                            ? '${b.branchName} (${b.address})'
                            : b.branchName,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  )
                  .toList(),
              onChanged: (val) => setState(() => _selectedBranch = val),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(null),
          child: const Text(
            'Cancel',
            style: TextStyle(color: AppColors.textSecondary),
          ),
        ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.buttonPrimary,
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          ),
          onPressed: _selectedBranch == null
              ? null
              : () => Navigator.of(context).pop(_selectedBranch),
          child: const Text(
            'Confirm',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
        ),
      ],
    );
  }
}
