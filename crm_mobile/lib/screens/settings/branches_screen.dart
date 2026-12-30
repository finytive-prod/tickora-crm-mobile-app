import 'package:flutter/material.dart';
import 'package:crm_mobile/core/network/api_client.dart';
import 'package:crm_mobile/core/network/error_handler.dart';
import 'package:crm_mobile/core/theme/app_colors.dart';
import 'package:crm_mobile/injection/injection.dart';
import 'package:crm_mobile/models/branch.dart';
import 'package:crm_mobile/repositories/branch_repository.dart';
import 'package:crm_mobile/widgets/custom_text_field.dart';
import 'package:crm_mobile/widgets/empty_state_widget.dart';
import 'package:crm_mobile/widgets/poor_internet_widget.dart';
import 'package:crm_mobile/widgets/server_error_503_widget.dart';
import 'package:crm_mobile/widgets/spinning_logo.dart';

class BranchesScreen extends StatefulWidget {
  final BranchRepository? repository;

  const BranchesScreen({super.key, this.repository});

  @override
  State<BranchesScreen> createState() => _BranchesScreenState();
}

class _BranchesScreenState extends State<BranchesScreen> {
  late final BranchRepository _repo =
      widget.repository ?? BranchRepository(apiClient: sl<ApiClient>());

  List<Branch> _branches = [];
  bool _isLoading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadBranches();
  }

  Future<void> _loadBranches() async {
    if (!mounted) return;
    setState(() {
      _isLoading = true;
      _error = null;
    });

    final result = await _repo.getBranches();
    if (!mounted) return;
    result.fold(
      (failure) => setState(() {
        _isLoading = false;
        _error = failure.message;
      }),
      (list) => setState(() {
        _isLoading = false;
        _branches = list;
      }),
    );
  }

  Future<void> _openBranchSheet({Branch? branch}) async {
    final isEdit = branch != null;
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _BranchFormSheet(
        branch: branch,
        onSave: (name, address) => isEdit
            ? _repo.updateBranch(id: branch.id, branchName: name, address: address)
            : _repo.createBranch(branchName: name, address: address),
      ),
    );

    if (saved == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isEdit ? 'Branch updated successfully' : 'Branch created successfully',
          ),
          backgroundColor: const Color(0xFF10B981),
        ),
      );
      await _loadBranches();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.secondary,
      appBar: AppBar(
        backgroundColor: AppColors.secondary,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios, color: AppColors.textPrimary, size: 20),
          onPressed: () => Navigator.pop(context),
        ),
        title: const Text(
          'Branches',
          style: TextStyle(
            color: AppColors.textPrimary,
            fontWeight: FontWeight.bold,
            fontSize: 18,
          ),
        ),
        centerTitle: true,
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh_rounded, color: AppColors.textPrimary),
            tooltip: 'Refresh Branches',
            onPressed: _isLoading ? null : _loadBranches,
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        backgroundColor: AppColors.buttonPrimary,
        onPressed: () => _openBranchSheet(),
        child: const Icon(Icons.add, color: Colors.white),
      ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_isLoading && _branches.isEmpty) {
      return const Center(child: SpinningLogo(size: 60));
    }

    if (_error != null && _branches.isEmpty) {
      if (ErrorHandler.isServerDownMessage(_error)) {
        return ServerError503Widget(onRetry: _loadBranches);
      }
      if (ErrorHandler.isNetworkMessage(_error)) {
        return PoorInternetWidget(onRetry: _loadBranches);
      }
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _error!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: AppColors.textSecondary),
              ),
              const SizedBox(height: 12),
              ElevatedButton(onPressed: _loadBranches, child: const Text('Retry')),
            ],
          ),
        ),
      );
    }

    if (_branches.isEmpty) {
      return RefreshIndicator(
        onRefresh: _loadBranches,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: const [
            SizedBox(height: 120),
            EmptyStateWidget(
              title: 'No Branches Found',
              message: 'Tap + to create your first branch.',
            ),
          ],
        ),
      );
    }

    return RefreshIndicator(
      color: AppColors.primary,
      onRefresh: _loadBranches,
      child: ListView.separated(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 88),
        itemCount: _branches.length,
        separatorBuilder: (_, __) => const SizedBox(height: 10),
        itemBuilder: (_, index) => _buildBranchCard(_branches[index]),
      ),
    );
  }

  Widget _buildBranchCard(Branch branch) {
    final activeBg = branch.isActive ? const Color(0xFFECFDF5) : AppColors.secondary;
    final activeBorder = branch.isActive ? const Color(0xFFA7F3D0) : AppColors.borderEnabled;
    final activeText = branch.isActive ? const Color(0xFF047857) : AppColors.primary;
    final activeDot = branch.isActive ? const Color(0xFF059669) : AppColors.primary;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.borderEnabled),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: AppColors.secondary,
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(Icons.location_city_outlined, color: AppColors.primary, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  branch.branchName,
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 15,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  branch.address.isNotEmpty ? branch.address : 'No address provided',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: branch.address.isNotEmpty
                        ? AppColors.textSecondary
                        : AppColors.textHint,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: activeBg,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: activeBorder),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CircleAvatar(radius: 3, backgroundColor: activeDot),
                    const SizedBox(width: 4),
                    Text(
                      branch.isActive ? 'Active' : 'Inactive',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        color: activeText,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 6),
              InkWell(
                borderRadius: BorderRadius.circular(6),
                onTap: () => _openBranchSheet(branch: branch),
                child: const Padding(
                  padding: EdgeInsets.all(4),
                  child: Icon(Icons.edit_outlined, size: 18, color: AppColors.primary),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _BranchFormSheet extends StatefulWidget {
  final Branch? branch;
  final Future<dynamic> Function(String name, String address) onSave;

  const _BranchFormSheet({this.branch, required this.onSave});

  @override
  State<_BranchFormSheet> createState() => _BranchFormSheetState();
}

class _BranchFormSheetState extends State<_BranchFormSheet> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameCtrl =
      TextEditingController(text: widget.branch?.branchName ?? '');
  late final TextEditingController _addressCtrl =
      TextEditingController(text: widget.branch?.address ?? '');
  bool _isSaving = false;
  String? _inlineError;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _addressCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() {
      _isSaving = true;
      _inlineError = null;
    });
    final res = await widget.onSave(_nameCtrl.text, _addressCtrl.text);
    if (!mounted) return;
    res.fold(
      (failure) => setState(() {
        _isSaving = false;
        _inlineError = failure.message;
      }),
      (_) => Navigator.pop(context, true),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isEdit = widget.branch != null;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        16,
        20,
        MediaQuery.of(context).viewInsets.bottom + 20,
      ),
      child: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  isEdit ? 'Edit Branch' : 'Add Branch',
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: AppColors.textPrimary,
                  ),
                ),
                const Spacer(),
                IconButton(
                  icon: const Icon(Icons.close, color: AppColors.textHint),
                  onPressed: _isSaving ? null : () => Navigator.pop(context),
                ),
              ],
            ),
            const SizedBox(height: 12),
            CustomTextField(
              label: 'Branch Name',
              isRequired: true,
              controller: _nameCtrl,
              hintText: 'e.g. Chengalpattu branch',
              validator: (v) =>
                  (v == null || v.trim().isEmpty) ? 'Branch name is required' : null,
            ),
            const SizedBox(height: 12),
            CustomTextField(
              label: 'Address',
              controller: _addressCtrl,
              hintText: 'e.g. Chengalpattu',
              maxLines: 2,
            ),
            if (_inlineError != null) ...[
              const SizedBox(height: 10),
              Text(
                _inlineError!,
                style: const TextStyle(color: AppColors.primary, fontSize: 12),
              ),
            ],
            const SizedBox(height: 18),
            SizedBox(
              width: double.infinity,
              height: 46,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.buttonPrimary,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                onPressed: _isSaving ? null : _submit,
                child: _isSaving
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : Text(
                        isEdit ? 'Update Branch' : 'Create Branch',
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
