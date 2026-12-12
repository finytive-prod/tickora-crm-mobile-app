import 'dart:async';
import 'package:dartz/dartz.dart' show Either, Left;
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';
import 'package:crm_mobile/blocs/leads_bloc.dart';
import 'package:crm_mobile/blocs/leads_event.dart';
import 'package:crm_mobile/blocs/leads_state.dart';
import 'package:crm_mobile/core/theme/app_colors.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:crm_mobile/injection/injection.dart';
import 'package:crm_mobile/widgets/custom_text_field.dart';
import 'package:crm_mobile/widgets/custom_dropdown_field.dart';
import 'package:crm_mobile/core/utils/validators.dart';
import 'package:crm_mobile/core/utils/form_validator_utils.dart';
import 'package:crm_mobile/models/lead.dart';
import 'package:crm_mobile/models/staff_user.dart';
import 'package:crm_mobile/usecases/get_lead_sources_usecase.dart';
import 'package:crm_mobile/usecases/get_staff_users_usecase.dart';
import 'package:crm_mobile/repositories/leads_repository.dart';
import 'package:crm_mobile/screens/leads/lead_details_screen.dart';
import 'package:crm_mobile/core/services/privilege_service.dart';
import 'package:crm_mobile/core/error/failure.dart';
import 'package:crm_mobile/core/network/error_handler.dart';
import 'package:crm_mobile/core/utils/dropdown_cache_helper.dart';

class QuickInviteScreen extends StatefulWidget {
  final String? initialPhoneNumber;

  const QuickInviteScreen({super.key, this.initialPhoneNumber});

  @override
  State<QuickInviteScreen> createState() => _QuickInviteScreenState();
}

class _QuickInviteScreenState extends State<QuickInviteScreen> {
  final _formKey = GlobalKey<FormState>();

  final _nameController = TextEditingController(text: 'quick call user');
  final _phoneController = TextEditingController();
  

  String? _selectedAssignedUser;
  String? _selectedSource;
  String? _selectedStatus;
  final String _selectedPriority = 'MEDIUM';
  bool _submitted = false;

  String? _currentUserId;
  List<StaffUser> _directOwners = [];
  List<LeadStatus> _cachedStatuses = [];
  List<LeadSource> _cachedSources = [];
  bool _isLoadingSources = false;
  bool _hasFreshDirectSources = false;
  bool _isLoadingOwners = false;
  bool _ownersFetchFailed = false;
  bool _isRefreshingDropdowns = false;

  Timer? _searchDebounce;
  bool _isCheckingPhone = false;
  bool _isExistingLead = false;
  bool _canViewExistingLead = false;
  String? _existingLeadId;
  String? _existingLeadName;
  String? _existingAssignedTo;
  String? _existingLeadCreatedAt;

  @override
  void initState() {
    super.initState();
    _phoneController.addListener(_onPhoneChanged);
    if (widget.initialPhoneNumber != null && widget.initialPhoneNumber!.isNotEmpty) {
      _phoneController.text = widget.initialPhoneNumber!;
      _checkPhoneNumber(widget.initialPhoneNumber!);
    }
    _loadCurrentUser();
    final cachedSources = LeadsBloc.cachedSources;
    final persistedSources = (cachedSources != null && cachedSources.isNotEmpty)
        ? cachedSources
        : DropdownCacheHelper.loadCachedSources();
    if (persistedSources.isNotEmpty) {
      _cachedSources = List<LeadSource>.from(persistedSources);
      _selectedSource ??= _cachedSources.first.id;
    }
    _fetchSourcesDirectly();
    context.read<LeadsBloc>().add(FetchLeadStatuses());
    context.read<LeadsBloc>().add(const FetchLeadSources(forceRefresh: true));
  }

  String? _formatDateTimeString(String dateStr) {
    if (dateStr.trim().isEmpty) return null;
    try {
      final dt = DateTime.parse(dateStr).toLocal();
      return DateFormat('MMM dd, yyyy, hh:mm a').format(dt);
    } catch (_) {
      return dateStr;
    }
  }

  void _onPhoneChanged() {
    final text = _phoneController.text.trim();
    _searchDebounce?.cancel();
    if (text.length < 5) {
      if (_isExistingLead ||
          _canViewExistingLead ||
          _existingLeadId != null ||
          _isCheckingPhone) {
        setState(() {
          _isExistingLead = false;
          _canViewExistingLead = false;
          _existingLeadId = null;
          _existingLeadName = null;
          _existingAssignedTo = null;
          _existingLeadCreatedAt = null;
          _isCheckingPhone = false;
        });
      }
      return;
    }

    _searchDebounce = Timer(const Duration(milliseconds: 300), () {
      _checkPhoneNumber(text);
    });
  }

  Future<void> _checkPhoneNumber(String phone) async {
    final cleanPhone = phone.trim();
    if (cleanPhone.isEmpty) return;

    if (mounted) {
      setState(() {
        _isCheckingPhone = true;
      });
    }

    try {
      final repo = sl<LeadsRepository>();
      final response = await repo.searchLeadByNumber(cleanPhone);

      if (!mounted || _phoneController.text.trim() != cleanPhone) return;

      response.fold(
        (failure) {
          setState(() {
            _isCheckingPhone = false;
            _isExistingLead = false;
            _canViewExistingLead = false;
            _existingLeadId = null;
            _existingLeadName = null;
            _existingAssignedTo = null;
            _existingLeadCreatedAt = null;
          });
        },
        (result) {
          if (mounted) {
            String? parsedDate;
            if (result.createdAt != null && result.createdAt!.isNotEmpty) {
              parsedDate = _formatDateTimeString(result.createdAt!);
            }

            final leadId = result.leadId?.trim();
            final hasLeadId = leadId != null && leadId.isNotEmpty;
            setState(() {
              _isCheckingPhone = false;
              if (result.alreadyMapped || hasLeadId) {
                _isExistingLead = true;
                _canViewExistingLead = result.canView && hasLeadId;
                _existingLeadId = hasLeadId ? leadId : null;
                _existingLeadName = result.name;
                _existingAssignedTo = result.assignedToName ?? result.assignedToInfo;
                _existingLeadCreatedAt = parsedDate;
                if (_nameController.text.trim().isEmpty && result.name != null && result.name!.isNotEmpty) {
                  _nameController.text = result.name!;
                }
              } else {
                _isExistingLead = false;
                _canViewExistingLead = false;
                _existingLeadId = null;
                _existingLeadName = null;
                _existingAssignedTo = null;
                _existingLeadCreatedAt = null;
              }
            });

            if (result.canView &&
                hasLeadId &&
                (_existingLeadCreatedAt == null || _existingLeadCreatedAt!.isEmpty)) {
              repo.getLeadDetails(leadId).then((detailRes) {
                detailRes.fold(
                  (_) {},
                  (leadDetail) {
                    if (mounted && _existingLeadId == leadId && leadDetail.createdAt != null) {
                      setState(() {
                        _existingLeadCreatedAt = DateFormat('MMM dd, yyyy, hh:mm a').format(leadDetail.createdAt!.toLocal());
                      });
                    }
                  },
                );
              });
            }
          }
        },
      );
    } catch (_) {
      if (mounted) {
        setState(() {
          _isCheckingPhone = false;
          _isExistingLead = false;
          _canViewExistingLead = false;
          _existingLeadId = null;
          _existingLeadName = null;
          _existingAssignedTo = null;
          _existingLeadCreatedAt = null;
        });
      }
    }
  }

  void _loadCurrentUser() {
    if (sl.isRegistered<SharedPreferences>()) {
      _currentUserId = sl<SharedPreferences>().getString('userId');
    }
    final cachedOwners = DropdownCacheHelper.loadCachedOwners();
    if (cachedOwners.isNotEmpty) {
      _directOwners = cachedOwners;
      if (_selectedAssignedUser == null) {
        final currentUserList = cachedOwners
            .where((s) => _currentUserId != null && s.userId == _currentUserId)
            .toList();
        _selectedAssignedUser = currentUserList.isNotEmpty
            ? currentUserList.first.userId
            : cachedOwners.first.userId;
      }
    }
    _fetchStaffDirectly();
  }

  Future<void> _fetchStaffDirectly({bool forceRefresh = false}) async {
    final canFetch =
        sl.isRegistered<GetStaffUsersUseCase>() ||
        sl.isRegistered<LeadsRepository>();
    if (!canFetch) return;
    if (forceRefresh && mounted) {
      setState(() {
        _isLoadingOwners = true;
        _ownersFetchFailed = false;
      });
    } else if (_directOwners.isEmpty) {
      _isLoadingOwners = true;
      _ownersFetchFailed = false;
    }
    try {
      final Future<Either<Failure, List<StaffUser>>>? requestFuture =
          sl.isRegistered<GetStaffUsersUseCase>()
              ? sl<GetStaffUsersUseCase>()()
              : (sl.isRegistered<LeadsRepository>()
                  ? sl<LeadsRepository>().getStaffUsers()
                  : null);
      if (requestFuture == null) {
        if (mounted) setState(() => _isLoadingOwners = false);
        return;
      }
      final result = await requestFuture.timeout(
        const Duration(seconds: 28),
        onTimeout: () => const Left(ServerFailure('Connection timed out')),
      );
      if (!mounted) return;
      result.fold(
        (_) {
          setState(() {
            _isLoadingOwners = false;
            if (_directOwners.isEmpty) {
              _ownersFetchFailed = true;
            }
          });
        },
        (users) {
          if (users.isNotEmpty) {
            DropdownCacheHelper.saveCachedOwners(users);
          }
          setState(() {
            _isLoadingOwners = false;
            _ownersFetchFailed = false;
            _directOwners = users;
            if (users.isNotEmpty &&
                (_selectedAssignedUser == null ||
                    !users.any((u) => u.userId == _selectedAssignedUser))) {
              final currentUserList = users
                  .where((s) => _currentUserId != null && s.userId == _currentUserId)
                  .toList();
              _selectedAssignedUser = currentUserList.isNotEmpty
                  ? currentUserList.first.userId
                  : users.first.userId;
            } else if (users.isEmpty) {
              _selectedAssignedUser = null;
            }
          });
        },
      );
    } catch (_) {
      if (mounted) {
        setState(() {
          _isLoadingOwners = false;
          if (_directOwners.isEmpty) {
            _ownersFetchFailed = true;
          }
        });
      }
    }
  }

  Future<void> _fetchSourcesDirectly({
    int attempt = 0,
    bool forceRefresh = false,
  }) async {
    if (!sl.isRegistered<GetLeadSourcesUseCase>()) {
      if (mounted && _isLoadingSources) {
        setState(() => _isLoadingSources = false);
      }
      return;
    }
    if (forceRefresh && mounted) {
      setState(() => _isLoadingSources = true);
    } else if (attempt == 0 && _cachedSources.isEmpty) {
      _isLoadingSources = true;
    }
    try {
      final result = await sl<GetLeadSourcesUseCase>()().timeout(
        const Duration(seconds: 42),
        onTimeout: () => const Left(ServerFailure('Connection timed out')),
      );
      if (!mounted) return;
      bool loaded = false;
      bool isNetworkErr = false;
      result.fold(
        (failure) {
          isNetworkErr =
              ErrorHandler.isNetworkMessage(failure.message) ||
              ErrorHandler.isServerDownMessage(failure.message);
        },
        (sources) {
          if (sources.isNotEmpty) {
            loaded = true;
            DropdownCacheHelper.saveCachedSources(sources);
            setState(() {
              _hasFreshDirectSources = true;
              _cachedSources = sources;
              if (_selectedSource == null ||
                  !sources.any((s) => s.id == _selectedSource)) {
                _selectedSource = sources.first.id;
              }
              _isLoadingSources = false;
            });
          }
        },
      );
      if (!loaded &&
          !isNetworkErr &&
          attempt < 1 &&
          _cachedSources.isEmpty) {
        await Future.delayed(const Duration(seconds: 1));
        if (mounted && _cachedSources.isEmpty) {
          await _fetchSourcesDirectly(attempt: attempt + 1);
          return;
        }
      }
    } catch (_) {}
    if (mounted && _isLoadingSources) {
      setState(() => _isLoadingSources = false);
    }
  }

  Future<void> _refreshDropdowns() async {
    if (_isRefreshingDropdowns) return;
    setState(() => _isRefreshingDropdowns = true);
    try {
      context
          .read<LeadsBloc>()
          .add(const FetchLeadSources(forceRefresh: true));
      context
          .read<LeadsBloc>()
          .add(const FetchStaffUsers(forceRefresh: true));
      await Future.wait([
        _fetchSourcesDirectly(forceRefresh: true),
        _fetchStaffDirectly(forceRefresh: true),
      ]);
    } finally {
      if (mounted) {
        setState(() => _isRefreshingDropdowns = false);
      }
    }
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _phoneController.removeListener(_onPhoneChanged);
    _nameController.dispose();
    _phoneController.dispose();
    super.dispose();
  }

  void _onCreate() {
    FocusScope.of(context).unfocus();
    setState(() {
      _submitted = true;
    });

    if (validateAndScrollToError(_formKey)) {
      final name = _nameController.text.trim();
      final phone = _phoneController.text.trim();

      final Map<String, dynamic> payload = {
        'phone': phone,
        'mobile': phone,
        'mobileNumber': phone,
      };

      if (name.isNotEmpty) {
        payload['firstName'] = name;
        payload['name'] = name;
      }

      if (_selectedAssignedUser != null && _selectedAssignedUser!.isNotEmpty) {
        payload['assignedTo'] = _selectedAssignedUser;
        payload['ownerUserId'] = _selectedAssignedUser;
      }

      if (_selectedSource != null && _selectedSource!.isNotEmpty) {
        payload['leadSourceId'] = _selectedSource;
        payload['sourceId'] = _selectedSource;
      }

      if (_selectedStatus != null && _selectedStatus!.isNotEmpty) {
        payload['leadStatusId'] = _selectedStatus;
        payload['statusId'] = _selectedStatus;
      }

      if (_selectedPriority.isNotEmpty) {
        payload['priority'] = _selectedPriority;
      }

      context.read<LeadsBloc>().add(QuickInviteLead(payload));
    }
  }

  Widget _buildDropdownStatusField({
    required String label,
    required Widget child,
    VoidCallback? onTap,
  }) {
    final box = InputDecorator(
      decoration: InputDecoration(
        filled: true,
        fillColor: Colors.white,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: AppColors.borderEnabled),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: AppColors.borderEnabled),
        ),
      ),
      child: child,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 8.0, left: 4.0),
          child: Text(
            label,
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: AppColors.textLabel,
            ),
          ),
        ),
        if (onTap != null)
          InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(8),
            child: box,
          )
        else
          box,
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return BlocListener<LeadsBloc, LeadsState>(
      listener: (context, state) {
        if (state is LeadActionSuccess) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Lead invited successfully.'), backgroundColor: Colors.green),
          );
          Navigator.of(context).pop(true);
        } else if (state is LeadActionError) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(state.message), backgroundColor: AppColors.primary),
          );
        }
      },
      child: Scaffold(
        backgroundColor: AppColors.secondary,
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 24.0),
              child: Container(
                constraints: const BoxConstraints(maxWidth: 480),
                padding: const EdgeInsets.all(24.0),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.05),
                      blurRadius: 16,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: BlocBuilder<LeadsBloc, LeadsState>(
                  builder: (context, state) {
                    if (state is LeadsLoaded) {
                      if (state.statuses.isNotEmpty) _cachedStatuses = state.statuses;
                      if (state.sources.isNotEmpty && !_hasFreshDirectSources) {
                        _cachedSources = state.sources;
                      }
                    }

                    final canFetchDirectly =
                        sl.isRegistered<GetStaffUsersUseCase>() ||
                        sl.isRegistered<LeadsRepository>();
                    final ownersToUse = canFetchDirectly
                        ? _directOwners
                        : (state is LeadsLoaded
                            ? state.owners
                            : const <StaffUser>[]);

                    final seenIds = <String>{};
                    final orderedOwners = ownersToUse
                        .where((s) =>
                            s.userId.trim().isNotEmpty && seenIds.add(s.userId))
                        .toList();

                    final canAssign = orderedOwners.length > 1 ||
                        (orderedOwners.isNotEmpty &&
                            sl<PrivilegeService>().canAssignLeads());

                    final assignedItems = orderedOwners
                        .map((s) => DropdownMenuItem(
                              value: s.userId,
                              child: Text(s.name, overflow: TextOverflow.ellipsis),
                            ))
                        .toList();

                    if (_selectedAssignedUser != null &&
                        !orderedOwners.any((s) => s.userId == _selectedAssignedUser)) {
                      _selectedAssignedUser = null;
                    }

                    if (_selectedAssignedUser == null && orderedOwners.isNotEmpty) {
                      final currentStaff = orderedOwners
                          .where((s) => _currentUserId != null && s.userId == _currentUserId)
                          .toList();
                      final defaultUserId = currentStaff.isNotEmpty
                          ? currentStaff.first.userId
                          : orderedOwners.first.userId;
                      Future.microtask(() {
                        if (mounted && _selectedAssignedUser != defaultUserId) {
                          setState(() {
                            _selectedAssignedUser = defaultUserId;
                          });
                        }
                      });
                      _selectedAssignedUser = defaultUserId;
                    }

                    final statusesToUse = (state is LeadsLoaded && state.statuses.isNotEmpty)
                        ? state.statuses
                        : _cachedStatuses;
                    if (_selectedStatus == null && statusesToUse.isNotEmpty) {
                      try {
                        _selectedStatus = statusesToUse.firstWhere((s) => s.isDefault == true).id;
                      } catch (_) {
                        _selectedStatus = statusesToUse.first.id;
                      }
                    }

                    final rawSources = _hasFreshDirectSources
                        ? _cachedSources
                        : ((state is LeadsLoaded && state.sources.isNotEmpty)
                            ? state.sources
                            : (_cachedSources.isNotEmpty
                                ? _cachedSources
                                : (LeadsBloc.cachedSources ??
                                    (state is LeadsLoaded
                                        ? LeadsBloc.extractSourcesFromLeads(state.leads)
                                        : const <LeadSource>[]))));
                    final seenSourceIds = <String>{};
                    final sourcesToUse = rawSources
                        .where((s) =>
                            s.id.trim().isNotEmpty &&
                            s.name.trim().isNotEmpty &&
                            seenSourceIds.add(s.id.trim()))
                        .toList();
                    if (sourcesToUse.isNotEmpty &&
                        (_selectedSource == null ||
                            !sourcesToUse.any((s) => s.id == _selectedSource))) {
                      _selectedSource = sourcesToUse.first.id;
                    }
                    final isSourcesLoading = _isLoadingSources && sourcesToUse.isEmpty;

                    return Form(
                      key: _formKey,
                      autovalidateMode: _submitted
                          ? AutovalidateMode.onUserInteraction
                          : AutovalidateMode.disabled,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // Header: Title, Subtitle, Refresh & Close Buttons
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Quick Invite',
                                      style: TextStyle(
                                        fontSize: 20,
                                        fontWeight: FontWeight.bold,
                                        color: Color(0xFF1E293B),
                                      ),
                                    ),
                                    SizedBox(height: 4),
                                    Text(
                                      'Invite a new lead',
                                      style: TextStyle(
                                        fontSize: 13,
                                        color: Color(0xFF64748B),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    tooltip: 'Refresh dropdowns',
                                    icon: _isRefreshingDropdowns
                                        ? const SizedBox(
                                            width: 18,
                                            height: 18,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                              color: AppColors.primary,
                                            ),
                                          )
                                        : const Icon(
                                            Icons.refresh_rounded,
                                            color: AppColors.primary,
                                            size: 20,
                                          ),
                                    onPressed: _isRefreshingDropdowns
                                        ? null
                                        : _refreshDropdowns,
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints(),
                                  ),
                                  const SizedBox(width: 12),
                                  IconButton(
                                    icon: const Icon(
                                      Icons.close,
                                      color: Color(0xFF64748B),
                                      size: 20,
                                    ),
                                    onPressed: () => Navigator.pop(context),
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints(),
                                  ),
                                ],
                              ),
                            ],
                          ),
                          const SizedBox(height: 20),

                          // 1. Name Field
                          CustomTextField(
                            label: 'Name',
                            hintText: 'Name',
                            controller: _nameController,
                            inputFormatters: AppInputFormatters.nameFormatters,
                          ),
                          const SizedBox(height: 16),

                          // 2. Phone Number Field (Required)
                          CustomTextField(
                            label: 'Phone Number',
                            hintText: 'Phone Number',
                            isRequired: true,
                            keyboardType: TextInputType.phone,
                            controller: _phoneController,
                            inputFormatters: AppInputFormatters.phoneFormatters,
                            validator: (val) => AppValidators.validateMobile(val, isRequired: true),
                          ),
                          if (_isCheckingPhone) ...[
                            const SizedBox(height: 6),
                            Row(
                              children: const [
                                SizedBox(
                                  width: 12,
                                  height: 12,
                                  child: CircularProgressIndicator(strokeWidth: 1.5, color: AppColors.primary),
                                ),
                                SizedBox(width: 8),
                                Text(
                                  'Checking phone number...',
                                  style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
                                ),
                              ],
                            ),
                          ],
                          if (_isExistingLead) ...[
                            const SizedBox(height: 8),
                            Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: const Color(0xFFFFFBEB),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: const Color(0xFFFCD34D)),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: const [
                                      Icon(Icons.info_outline, color: Color(0xFFD97706), size: 18),
                                      SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          'Lead Already Exists',
                                          style: TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.bold,
                                            color: Color(0xFF92400E),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 6),
                                  if (_existingLeadName != null && _existingLeadName!.trim().isNotEmpty) ...[
                                    Row(
                                      children: [
                                        const Text(
                                          'Lead Name: ',
                                          style: TextStyle(fontSize: 12, color: Color(0xFFB45309), fontWeight: FontWeight.w500),
                                        ),
                                        Expanded(
                                          child: Text(
                                            _existingLeadName!.trim(),
                                            style: const TextStyle(fontSize: 12, color: Color(0xFF78350F), fontWeight: FontWeight.bold),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 4),
                                  ],
                                  Row(
                                    children: [
                                      const Text(
                                        'Assigned To: ',
                                        style: TextStyle(fontSize: 12, color: Color(0xFFB45309), fontWeight: FontWeight.w500),
                                      ),
                                      Expanded(
                                        child: Text(
                                          (_existingAssignedTo != null && _existingAssignedTo!.trim().isNotEmpty)
                                              ? _existingAssignedTo!.trim()
                                              : 'Unassigned',
                                          style: const TextStyle(fontSize: 12, color: Color(0xFF78350F), fontWeight: FontWeight.bold),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  Row(
                                    children: [
                                      const Text(
                                        'Created At: ',
                                        style: TextStyle(fontSize: 12, color: Color(0xFFB45309), fontWeight: FontWeight.w500),
                                      ),
                                      Expanded(
                                        child: Text(
                                          (_existingLeadCreatedAt != null && _existingLeadCreatedAt!.trim().isNotEmpty)
                                              ? _existingLeadCreatedAt!.trim()
                                              : '—',
                                          style: const TextStyle(fontSize: 12, color: Color(0xFF78350F), fontWeight: FontWeight.bold),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                    ],
                                  ),
                                  if (_canViewExistingLead && _existingLeadId != null) ...[
                                    const SizedBox(height: 10),
                                    Align(
                                      alignment: Alignment.centerRight,
                                      child: ElevatedButton.icon(
                                        onPressed: () {
                                          final leadIdToOpen = _existingLeadId!;
                                          Navigator.pop(context);
                                          Navigator.push(
                                            context,
                                            MaterialPageRoute(
                                              builder: (context) => LeadDetailsScreen(
                                                leadId: leadIdToOpen,
                                              ),
                                            ),
                                          );
                                        },
                                        icon: const Icon(Icons.visibility_outlined, color: Colors.white, size: 16),
                                        label: const Text(
                                          'View Lead',
                                          style: TextStyle(
                                            color: Colors.white,
                                            fontWeight: FontWeight.bold,
                                            fontSize: 13,
                                          ),
                                        ),
                                        style: ElevatedButton.styleFrom(
                                          backgroundColor: AppColors.buttonPrimary,
                                          elevation: 0,
                                          shape: RoundedRectangleBorder(
                                            borderRadius: BorderRadius.circular(8),
                                          ),
                                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                                          minimumSize: Size.zero,
                                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ],
                          const SizedBox(height: 16),

                          // 3. Lead Source Dropdown
                          if (isSourcesLoading)
                            _buildDropdownStatusField(
                              label: 'Lead Source',
                              child: const Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    'Loading lead sources...',
                                    style: TextStyle(
                                      color: AppColors.textHint,
                                      fontSize: 14,
                                    ),
                                  ),
                                  SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: AppColors.primary,
                                    ),
                                  ),
                                ],
                              ),
                            )
                          else if (sourcesToUse.isEmpty)
                            _buildDropdownStatusField(
                              label: 'Lead Source',
                              onTap: () {
                                context
                                    .read<LeadsBloc>()
                                    .add(const FetchLeadSources(forceRefresh: true));
                                _fetchSourcesDirectly(forceRefresh: true);
                              },
                              child: const Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    'Tap to load lead sources',
                                    style: TextStyle(
                                      color: AppColors.textPrimary,
                                      fontSize: 14,
                                    ),
                                  ),
                                  Icon(
                                    Icons.refresh,
                                    size: 18,
                                    color: AppColors.primary,
                                  ),
                                ],
                              ),
                            )
                          else
                            CustomDropdownField<String>(
                              label: 'Lead Source',
                              hintText: 'Select Lead Source',
                              items: sourcesToUse
                                  .map((s) => DropdownMenuItem(
                                        value: s.id,
                                        child: Text(s.name, overflow: TextOverflow.ellipsis),
                                      ))
                                  .toList(),
                              value: _selectedSource,
                              onChanged: (val) => setState(() => _selectedSource = val),
                            ),
                          const SizedBox(height: 16),

                          // 4. Assigned To Dropdown
                          if (_isLoadingOwners && orderedOwners.isEmpty)
                            _buildDropdownStatusField(
                              label: 'Assigned To',
                              child: const Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    'Loading staff...',
                                    style: TextStyle(
                                      color: AppColors.textHint,
                                      fontSize: 14,
                                    ),
                                  ),
                                  SizedBox(height: 6),
                                  LinearProgressIndicator(
                                    minHeight: 2,
                                    color: AppColors.primary,
                                    backgroundColor: Color(0xFFE2E8F0),
                                  ),
                                ],
                              ),
                            )
                          else if (_ownersFetchFailed && orderedOwners.isEmpty)
                            _buildDropdownStatusField(
                              label: 'Assigned To',
                              onTap: () {
                                context
                                    .read<LeadsBloc>()
                                    .add(const FetchStaffUsers());
                                _fetchStaffDirectly(forceRefresh: true);
                              },
                              child: const Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    'Tap to load staff',
                                    style: TextStyle(
                                      color: AppColors.textPrimary,
                                      fontSize: 14,
                                    ),
                                  ),
                                  Icon(
                                    Icons.refresh,
                                    size: 18,
                                    color: AppColors.primary,
                                  ),
                                ],
                              ),
                            )
                          else
                            CustomDropdownField<String>(
                              label: 'Assigned To',
                              hintText: 'Select Staff Member',
                              enabled: canAssign,
                              items: assignedItems,
                              value: _selectedAssignedUser,
                              onChanged: canAssign ? (val) => setState(() => _selectedAssignedUser = val) : null,
                            ),

                          const SizedBox(height: 28),

                          // Action Buttons: Cancel & Invite
                          Row(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              OutlinedButton(
                                onPressed: () => Navigator.pop(context),
                                style: OutlinedButton.styleFrom(
                                  side: const BorderSide(color: Color(0xFFD32F2F), width: 1.5),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                                ),
                                child: const Text(
                                  'Cancel',
                                  style: TextStyle(
                                    color: Color(0xFFD32F2F),
                                    fontWeight: FontWeight.bold,
                                    fontSize: 14,
                                  ),
                                ),
                              ),
                              if (!_isExistingLead) ...[
                                const SizedBox(width: 12),
                                BlocBuilder<LeadsBloc, LeadsState>(
                                  builder: (context, state) {
                                    final isLoading = state is LeadActionLoading;
                                    return ElevatedButton(
                                      onPressed: isLoading ? null : _onCreate,
                                      style: ElevatedButton.styleFrom(
                                        backgroundColor: AppColors.buttonPrimary,
                                        elevation: 0,
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(8),
                                        ),
                                        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                                      ),
                                      child: isLoading
                                          ? const SizedBox(
                                              width: 18,
                                              height: 18,
                                              child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                                            )
                                          : const Text(
                                              'Invite',
                                              style: TextStyle(
                                                color: Colors.white,
                                                fontWeight: FontWeight.bold,
                                                fontSize: 14,
                                              ),
                                            ),
                                    );
                                  },
                                ),
                              ],
                            ],
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
