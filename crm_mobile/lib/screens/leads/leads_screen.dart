import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:crm_mobile/core/network/error_handler.dart';
import 'package:crm_mobile/core/theme/app_colors.dart';
import 'package:crm_mobile/widgets/lead_card.dart';
import 'package:crm_mobile/widgets/empty_state_widget.dart';
import 'package:crm_mobile/widgets/poor_internet_widget.dart';
import 'package:crm_mobile/widgets/server_error_503_widget.dart';
import 'package:crm_mobile/injection/injection.dart';
import 'package:crm_mobile/blocs/leads_bloc.dart';
import 'package:crm_mobile/blocs/leads_event.dart';
import 'package:crm_mobile/blocs/leads_state.dart';
import 'package:crm_mobile/screens/leads/lead_details_screen.dart';
import 'package:crm_mobile/screens/leads/widgets/lead_filter_side_sheet.dart';
import 'package:crm_mobile/widgets/expandable_fab.dart';
import 'package:crm_mobile/widgets/spinning_logo.dart';
import 'package:crm_mobile/models/lead.dart';
import 'package:crm_mobile/models/staff_user.dart';
import 'package:crm_mobile/models/lead_filter_params.dart';
import 'package:crm_mobile/models/dialpad_lead_search_result.dart';
import 'package:crm_mobile/repositories/leads_repository.dart';
import 'package:crm_mobile/core/utils/text_selection_utils.dart';
import 'package:crm_mobile/core/utils/phone_number_utils.dart';
import 'package:crm_mobile/core/services/auto_call_recording_uploader.dart';
import 'package:crm_mobile/core/services/notification_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:crm_mobile/core/services/privilege_service.dart';
import 'package:crm_mobile/screens/notifications/notifications_screen.dart';
import 'package:crm_mobile/widgets/animated_bell_icon.dart';

class LeadsScreen extends StatelessWidget {
  const LeadsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return BlocProvider(
      create: (_) => sl<LeadsBloc>()
        ..add(FetchLeadStatuses())
        ..add(FetchLeadSources())
        ..add(FetchLeadPriorities())
        ..add(const FetchStaffUsers())
        ..add(
          const FetchLeads(
            page: 0,
            size: 15,
            isActive: true,
            ownershipFilter: LeadOwnershipFilter.assignedToMe,
          ),
        ),
      child: const LeadsScreenView(),
    );
  }
}

class LeadsScreenView extends StatefulWidget {
  const LeadsScreenView({super.key});

  @override
  State<LeadsScreenView> createState() => _LeadsScreenViewState();
}

class _LeadsScreenViewState extends State<LeadsScreenView>
    with WidgetsBindingObserver {
  final TextEditingController _searchController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  Timer? _searchDebounce;
  LeadOwnershipFilter _ownershipFilter = LeadOwnershipFilter.assignedToMe;
  DialpadLeadSearchResult? _phoneMatchedLead;
  OverlayEntry? _topNoticeEntry;
  Timer? _topNoticeTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scrollController.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _triggerAutoSync();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _triggerAutoSync();
    }
  }

  void _triggerAutoSync() {
    if (!mounted) return;
    final state = context.read<LeadsBloc>().state;
    final currentLeads = state is LeadsLoaded ? state.leads : null;
    AutoCallRecordingUploader.syncRecentCallsIfAvailable(
      knownLeads: currentLeads,
      onUploadSuccess: () {
        _refreshLeadsList();
      },
    );
  }

  void _refreshLeadsList() {
    if (!mounted) return;
    final bloc = context.read<LeadsBloc>();
    final state = bloc.state;
    if (state is LeadsLoaded) {
      bloc.add(
        FetchLeads(
          page: 0,
          size: _pageSizeFor(state.filterParams),
          statusId: state.selectedStatusId,
          isActive: state.selectedIsActive ?? true,
          filterParams: state.filterParams,
          searchQuery: _searchController.text.isNotEmpty
              ? sanitizeLeadSearchQuery(_searchController.text)
              : null,
          ownershipFilter: _ownershipFilter,
        ),
      );
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _searchDebounce?.cancel();
    _dismissTopNotice();
    _scrollController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _dismissTopNotice() {
    _topNoticeTimer?.cancel();
    _topNoticeTimer = null;
    _topNoticeEntry?.remove();
    _topNoticeEntry = null;
  }

  void _showTopNotice(String message) {
    _dismissTopNotice();
    final overlay = Overlay.of(context, rootOverlay: true);
    final topPadding = MediaQuery.of(context).padding.top + 8;
    _topNoticeEntry = OverlayEntry(
      builder: (_) => Positioned(
        top: topPadding,
        left: 16,
        right: 16,
        child: Material(
          color: Colors.transparent,
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: -24, end: 0),
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            builder: (context, dy, child) =>
                Transform.translate(offset: Offset(0, dy), child: child),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: Colors.orange.shade700,
                borderRadius: BorderRadius.circular(12),
                boxShadow: const [
                  BoxShadow(
                    color: Colors.black26,
                    blurRadius: 8,
                    offset: Offset(0, 3),
                  ),
                ],
              ),
              child: Row(
                children: [
                  const Icon(Icons.info_outline, color: Colors.white, size: 20),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      message,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: _dismissTopNotice,
                    style: TextButton.styleFrom(
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: const Text(
                      'Skip',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    overlay.insert(_topNoticeEntry!);
    _topNoticeTimer = Timer(const Duration(seconds: 4), _dismissTopNotice);
  }

  int _pageSizeFor(LeadFilterParams? filter) =>
      (filter != null && filter.hasActiveFilters) ? 10 : 15;

  void _ensureFilterMetadataLoaded(LeadsBloc bloc) {
    if (LeadsBloc.cachedStatuses == null || LeadsBloc.cachedStatuses!.isEmpty) {
      bloc.add(FetchLeadStatuses());
    }
    if (LeadsBloc.cachedSources == null || LeadsBloc.cachedSources!.isEmpty) {
      bloc.add(FetchLeadSources());
    }
    if (LeadsBloc.cachedPriorities == null ||
        LeadsBloc.cachedPriorities!.isEmpty) {
      bloc.add(FetchLeadPriorities());
    }
    if (LeadsBloc.cachedOwners == null || LeadsBloc.cachedOwners!.isEmpty) {
      bloc.add(const FetchStaffUsers());
    }
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final maxScroll = _scrollController.position.maxScrollExtent;
    final currentScroll = _scrollController.position.pixels;
    if (maxScroll > 0 &&
        currentScroll > 0 &&
        (maxScroll - currentScroll <= 200)) {
      final bloc = context.read<LeadsBloc>();
      final state = bloc.state;
      if (state is LeadsLoaded && state.hasMoreLeads && !state.isLoadingMore) {
        final searchQuery = state.searchQuery;
        final filterParams = state.filterParams;
        bloc.add(
          FetchLeads(
            page: state.currentPage + 1,
            size: _pageSizeFor(filterParams),
            statusId: state.selectedStatusId,
            isActive: state.selectedIsActive,
            isLoadMore: true,
            filterParams: filterParams,
            searchQuery: searchQuery,
            ownershipFilter: _ownershipFilter,
          ),
        );
      }
    }
  }

  void _onSearchChanged(
    String input,
    String? selectedStatusId,
    bool? selectedIsActive,
    LeadFilterParams? filterParams,
  ) {
    final trimmedInput = input.trim();
    final sanitized = sanitizeLeadSearchQuery(input);
    final rawDigits = trimmedInput.replaceAll(RegExp(r'[^\d]'), '');
    final shouldNormalizePhone =
        trimmedInput.isNotEmpty &&
        sanitized.length >= 10 &&
        sanitized != trimmedInput &&
        RegExp(r'^[\+\d\s\-\(\)]+$').hasMatch(trimmedInput) &&
        (trimmedInput.startsWith('+') || rawDigits.length > 10);
    if (shouldNormalizePhone) {
      _searchController.value = TextEditingValue(
        text: sanitized,
        selection: TextSelection.collapsed(offset: sanitized.length),
      );
    }

    final query = sanitized.trim();
    final digits = query.replaceAll(RegExp(r'[^\d]'), '');
    final isPhoneQuery =
        RegExp(r'^[\+\d\s\-\(\)]+$').hasMatch(query) && digits.length >= 3;
    if (!isPhoneQuery && _phoneMatchedLead != null) {
      setState(() => _phoneMatchedLead = null);
    }

    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 450), () {
      if (!mounted) return;
      context.read<LeadsBloc>().add(
        FetchLeads(
          page: 0,
          size: _pageSizeFor(filterParams),
          statusId: selectedStatusId,
          isActive: selectedIsActive ?? true,
          filterParams: filterParams,
          searchQuery: query.isNotEmpty ? query : null,
          ownershipFilter: _ownershipFilter,
        ),
      );
      if (isPhoneQuery) {
        _lookupPhoneLead(digits, query);
      }
    });
  }

  Future<void> _lookupPhoneLead(String digits, String expectedQuery) async {
    if (!sl.isRegistered<LeadsRepository>()) return;
    try {
      final res = await sl<LeadsRepository>().searchLeadByNumber(digits);
      if (!mounted ||
          sanitizeLeadSearchQuery(_searchController.text).trim() !=
              expectedQuery) {
        return;
      }
      res.fold(
        (_) {
          if (_phoneMatchedLead != null)
            setState(() => _phoneMatchedLead = null);
        },
        (match) {
          setState(
            () => _phoneMatchedLead = match.alreadyMapped ? match : null,
          );
        },
      );
    } catch (_) {
      if (mounted && _phoneMatchedLead != null) {
        setState(() => _phoneMatchedLead = null);
      }
    }
  }

  DialpadLeadSearchResult? _extraPhoneMatchFor(List<Lead> leads) {
    final match = _phoneMatchedLead;
    if (match == null || !match.alreadyMapped) return null;
    final matchedId = match.leadId?.trim() ?? '';
    final matchedPhone = sanitizeLeadSearchQuery(match.phone ?? '');
    final alreadyInList = leads.any(
      (l) =>
          (matchedId.isNotEmpty && l.id == matchedId) ||
          (matchedPhone.isNotEmpty &&
              sanitizeLeadSearchQuery(l.phone) == matchedPhone),
    );
    return alreadyInList ? null : match;
  }

  Widget _buildPhoneMatchCard(
    BuildContext context,
    DialpadLeadSearchResult match,
    bool? selectedIsActive,
  ) {
    final displayName = (match.name != null && match.name!.trim().isNotEmpty)
        ? match.name!.trim()
        : 'Unnamed Lead';
    final initials = (match.initial != null && match.initial!.trim().isNotEmpty)
        ? match.initial!.trim().toUpperCase()
        : (displayName.isNotEmpty ? displayName[0].toUpperCase() : 'L');
    final rawAssignee =
        (match.assignedToName != null &&
            match.assignedToName!.trim().isNotEmpty)
        ? match.assignedToName!.trim()
        : (match.assignedToInfo?.trim() ?? 'Unassigned');
    final assigneeName = rawAssignee.contains(' - ')
        ? rawAssignee.split(' - ').first.trim()
        : rawAssignee;
    Color statusColor = Colors.grey;
    if (match.statusColor != null && match.statusColor!.isNotEmpty) {
      try {
        statusColor = _hexToColor(match.statusColor!);
      } catch (_) {}
    }
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        final id = match.leadId?.trim() ?? '';
        if (match.canView && id.isNotEmpty) {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => LeadDetailsScreen(
                leadId: id,
                isActive: selectedIsActive ?? true,
              ),
            ),
          );
        } else {
          _showTopNotice(
            'Lead is assigned to $assigneeName. View access restricted.',
          );
        }
      },
      child: LeadCard(
        leadId: match.leadId,
        leadNumber: match.leadNumber,
        initials: initials,
        name: displayName,
        company: '',
        source: match.sourceName,
        status:
            (match.statusName != null && match.statusName!.trim().isNotEmpty)
            ? match.statusName!.trim()
            : 'Lead',
        statusBgColor: statusColor.withValues(alpha: 0.15),
        statusTextColor: statusColor,
        priority: '',
        priorityColor: Colors.grey,
        assignee: assigneeName,
        phone: (match.phone != null && match.phone!.trim().isNotEmpty)
            ? match.phone!.trim()
            : _searchController.text.trim(),
        createdAt: match.createdAt != null
            ? DateTime.tryParse(match.createdAt!)
            : null,
      ),
    );
  }

  bool _canOpenLead(Lead lead) {
    final matched = _phoneMatchedLead;
    if (matched != null && matched.alreadyMapped) {
      final matchedId = matched.leadId?.trim() ?? '';
      final matchedPhone = sanitizeLeadSearchQuery(matched.phone ?? '');
      final leadPhone = sanitizeLeadSearchQuery(lead.phone);
      final sameLead =
          (matchedId.isNotEmpty && matchedId == lead.id) ||
          (matchedPhone.isNotEmpty && matchedPhone == leadPhone);
      if (sameLead && !matched.canView) {
        return false;
      }
    }

    if (sl.isRegistered<PrivilegeService>() &&
        sl<PrivilegeService>().isAdminOrSuperAdmin()) {
      return true;
    }

    final ownerId = lead.ownerUserId?.trim().toLowerCase() ?? '';
    final ownerName = lead.ownerUserName?.trim().toLowerCase() ?? '';
    if (ownerId.isEmpty && ownerName.isEmpty) {
      return true;
    }

    if (!sl.isRegistered<SharedPreferences>()) return false;
    final prefs = sl<SharedPreferences>();
    final myId = prefs.getString('userId')?.trim().toLowerCase() ?? '';
    final myEmail = prefs.getString('userEmail')?.trim().toLowerCase() ?? '';
    final myName = prefs.getString('userName')?.trim().toLowerCase() ?? '';

    if (ownerId.isNotEmpty) {
      return myId.isNotEmpty && ownerId == myId;
    }
    return (myEmail.isNotEmpty && ownerName == myEmail) ||
        (myName.isNotEmpty && ownerName == myName);
  }

  void _onOwnershipTabChanged(
    LeadOwnershipFilter tab, {
    String? selectedStatusId,
    bool? selectedIsActive,
    LeadFilterParams? filterParams,
  }) {
    if (_ownershipFilter == tab) return;
    setState(() => _ownershipFilter = tab);
    if (_scrollController.hasClients) _scrollController.jumpTo(0);
    context.read<LeadsBloc>().add(
      FetchLeads(
        page: 0,
        size: _pageSizeFor(filterParams),
        statusId: selectedStatusId,
        isActive: selectedIsActive ?? true,
        filterParams: filterParams,
        searchQuery: _searchController.text.isNotEmpty
            ? sanitizeLeadSearchQuery(_searchController.text)
            : null,
        ownershipFilter: tab,
      ),
    );
  }

  String _resolveAssigneeName(Lead lead, List<dynamic> owners) {
    var candidate =
        (lead.ownerUserName != null && lead.ownerUserName!.trim().isNotEmpty)
        ? lead.ownerUserName!.trim()
        : (lead.ownerUserId != null ? lead.ownerUserId!.trim() : '');

    // Fallback: If owner is empty, try creator
    if (candidate.isEmpty) {
      if (lead.createdByName != null && lead.createdByName!.trim().isNotEmpty) {
        candidate = lead.createdByName!.trim();
      } else if (lead.createdBy != null && lead.createdBy!.trim().isNotEmpty) {
        candidate = lead.createdBy!.trim();
      }
    }

    if (candidate.isEmpty) return 'Unassigned';

    // 1. Try matching against owners
    for (final staff in owners) {
      if (staff is StaffUser) {
        if (staff.userId.toLowerCase() == candidate.toLowerCase() ||
            (staff.email != null &&
                staff.email!.toLowerCase() == candidate.toLowerCase()) ||
            staff.name.toLowerCase() == candidate.toLowerCase()) {
          return staff.name;
        }
      }
    }

    // 2. If candidate is an email, format username to clean capitalized name
    if (candidate.contains('@')) {
      final username = candidate.split('@').first;
      final parts = username.split(RegExp(r'[._\-]'));
      final formatted = parts
          .where((p) => p.trim().isNotEmpty)
          .map(
            (p) =>
                p[0].toUpperCase() +
                (p.length > 1 ? p.substring(1).toLowerCase() : ''),
          )
          .join(' ');
      if (formatted.isNotEmpty) return formatted;
    }

    // 3. If raw UUID without owner match, return 'Unassigned'
    if (RegExp(
      r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
    ).hasMatch(candidate)) {
      return 'Unassigned';
    }

    return candidate;
  }

  String _resolveCreatorName(Lead lead, List<dynamic> owners) {
    var candidate =
        (lead.createdByName != null && lead.createdByName!.trim().isNotEmpty)
        ? lead.createdByName!.trim()
        : (lead.createdBy != null ? lead.createdBy!.trim() : '');

    // Fallback: If creator is empty, try owner
    if (candidate.isEmpty) {
      if (lead.ownerUserName != null && lead.ownerUserName!.trim().isNotEmpty) {
        candidate = lead.ownerUserName!.trim();
      } else if (lead.ownerUserId != null &&
          lead.ownerUserId!.trim().isNotEmpty) {
        candidate = lead.ownerUserId!.trim();
      }
    }

    if (candidate.isEmpty) return '';

    // 1. Try matching against owners
    for (final staff in owners) {
      if (staff is StaffUser) {
        if (staff.userId.toLowerCase() == candidate.toLowerCase() ||
            (staff.email != null &&
                staff.email!.toLowerCase() == candidate.toLowerCase()) ||
            staff.name.toLowerCase() == candidate.toLowerCase()) {
          return staff.name;
        }
      }
    }

    // 2. If candidate is an email, format username to clean capitalized name
    if (candidate.contains('@')) {
      final username = candidate.split('@').first;
      final parts = username.split(RegExp(r'[._\-]'));
      final formatted = parts
          .where((p) => p.trim().isNotEmpty)
          .map(
            (p) =>
                p[0].toUpperCase() +
                (p.length > 1 ? p.substring(1).toLowerCase() : ''),
          )
          .join(' ');
      if (formatted.isNotEmpty) return formatted;
    }

    // 3. If raw UUID without match, return empty string
    if (RegExp(
      r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
    ).hasMatch(candidate)) {
      return '';
    }

    return candidate;
  }

  LeadStatus? _resolveLeadStatus(
    Lead lead,
    List<dynamic> statuses, {
    String? selectedStatusId,
    LeadFilterParams? filterParams,
  }) {
    final rawStatus = lead.status;
    final isRawStatusInvalid =
        rawStatus == null ||
        rawStatus.statusName.trim().isEmpty ||
        rawStatus.statusName.trim().toLowerCase() == 'unknown' ||
        RegExp(
          r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
        ).hasMatch(rawStatus.statusName.trim());

    if (!isRawStatusInvalid && rawStatus.color != '#6B7280') {
      return rawStatus;
    }

    final candidateId = rawStatus?.id ?? '';
    final candidateName = rawStatus?.statusName.trim().toLowerCase() ?? '';

    for (final s in statuses) {
      if (s is LeadStatus) {
        if ((candidateId.isNotEmpty && s.id == candidateId) ||
            (candidateName.isNotEmpty &&
                s.statusName.trim().toLowerCase() == candidateName) ||
            (candidateName.isNotEmpty && s.id == candidateName)) {
          return s;
        }
      }
    }

    if (selectedStatusId != null && selectedStatusId.isNotEmpty) {
      for (final s in statuses) {
        if (s is LeadStatus && s.id == selectedStatusId) {
          return s;
        }
      }
    }

    if (filterParams != null && filterParams.statusIds.length == 1) {
      final filteredId = filterParams.statusIds.first;
      for (final s in statuses) {
        if (s is LeadStatus && s.id == filteredId) {
          return s;
        }
      }
    }

    return rawStatus;
  }

  Color _hexToColor(String hexString) {
    final buffer = StringBuffer();
    if (hexString.length == 6 || hexString.length == 7) {
      buffer.write('ff');
      buffer.write(hexString.replaceFirst('#', ''));
      return Color(int.parse(buffer.toString(), radix: 16));
    }
    return Colors.grey;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.secondary,
      body: SafeArea(
        child: BlocBuilder<LeadsBloc, LeadsState>(
          buildWhen: (previous, current) =>
              current is LeadsLoaded ||
              current is LeadsLoading ||
              current is LeadsError,
          builder: (context, state) {
            final statuses = state is LeadsLoaded ? state.statuses : [];
            final selectedStatusId = state is LeadsLoaded
                ? state.selectedStatusId
                : null;
            final selectedIsActive = state is LeadsLoaded
                ? state.selectedIsActive
                : null;
            final activeFilter = state is LeadsLoaded
                ? state.filterParams
                : null;

            return Column(
              children: [
                // Header
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16.0,
                    vertical: 12.0,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          selectedIsActive == false
                              ? 'Inactive Leads'
                              : 'Leads',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 28,
                            fontWeight: FontWeight.bold,
                            color: AppColors.textPrimary,
                          ),
                        ),
                      ),
                      ValueListenableBuilder<List<AppNotification>>(
                        valueListenable: NotificationService.instance,
                        builder: (context, notifications, _) {
                          final unreadCount = notifications
                              .where((n) => !n.isRead)
                              .length;
                          return AnimatedBellIcon(
                            unreadCount: unreadCount,
                            onTap: () {
                              Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (context) =>
                                      const NotificationsScreen(),
                                ),
                              );
                            },
                          );
                        },
                      ),
                      IconButton(
                        icon: const Icon(
                          Icons.refresh,
                          color: AppColors.textPrimary,
                        ),
                        tooltip: 'Refresh Leads',
                        onPressed: () {
                          final bloc = context.read<LeadsBloc>();
                          _ensureFilterMetadataLoaded(bloc);
                          bloc.add(
                            FetchLeads(
                              page: 0,
                              size: _pageSizeFor(activeFilter),
                              statusId: selectedStatusId,
                              isActive: selectedIsActive ?? true,
                              filterParams: activeFilter,
                              searchQuery: _searchController.text.isNotEmpty
                                  ? sanitizeLeadSearchQuery(
                                      _searchController.text,
                                    )
                                  : null,
                              ownershipFilter: _ownershipFilter,
                            ),
                          );
                        },
                      ),
                      IconButton(
                        icon: Stack(
                          clipBehavior: Clip.none,
                          children: [
                            Icon(
                              Icons.tune_rounded,
                              color:
                                  (activeFilter != null &&
                                      activeFilter.hasActiveFilters)
                                  ? AppColors.primary
                                  : AppColors.textPrimary,
                            ),
                            if (activeFilter != null &&
                                activeFilter.hasActiveFilters)
                              Positioned(
                                right: -2,
                                top: -2,
                                child: Container(
                                  padding: const EdgeInsets.all(3),
                                  decoration: const BoxDecoration(
                                    color: AppColors.primary,
                                    shape: BoxShape.circle,
                                  ),
                                  constraints: const BoxConstraints(
                                    minWidth: 8,
                                    minHeight: 8,
                                  ),
                                ),
                              ),
                          ],
                        ),
                        tooltip: 'Filter Leads',
                        onPressed: () async {
                          final bloc = context.read<LeadsBloc>();
                          _ensureFilterMetadataLoaded(bloc);
                          final currentFilter =
                              activeFilter ?? const LeadFilterParams();
                          var currentStatuses =
                              (state is LeadsLoaded &&
                                  state.statuses.isNotEmpty)
                              ? state.statuses
                              : (LeadsBloc.cachedStatuses?.cast<LeadStatus>() ??
                                    <LeadStatus>[]);
                          var currentSources =
                              (state is LeadsLoaded && state.sources.isNotEmpty)
                              ? state.sources
                              : (LeadsBloc.cachedSources ?? <LeadSource>[]);
                          var currentPriorities =
                              (state is LeadsLoaded &&
                                  state.priorities.isNotEmpty)
                              ? state.priorities
                              : (LeadsBloc.cachedPriorities ??
                                    const <String>['HIGH', 'MEDIUM', 'LOW']);
                          var currentOwners =
                              (state is LeadsLoaded && state.owners.isNotEmpty)
                              ? state.owners
                              : (LeadsBloc.cachedOwners?.cast<StaffUser>() ??
                                    <StaffUser>[]);

                          if (currentStatuses.isEmpty ||
                              currentSources.isEmpty ||
                              currentOwners.isEmpty) {
                            await bloc.stream
                                .firstWhere(
                                  (s) =>
                                      s is LeadsLoaded &&
                                      s.statuses.isNotEmpty &&
                                      s.sources.isNotEmpty &&
                                      s.owners.isNotEmpty,
                                )
                                .timeout(
                                  const Duration(seconds: 2),
                                  onTimeout: () => bloc.state,
                                );
                            if (!context.mounted) return;
                            final latest = bloc.state;
                            if (currentStatuses.isEmpty) {
                              currentStatuses =
                                  (latest is LeadsLoaded &&
                                      latest.statuses.isNotEmpty)
                                  ? latest.statuses
                                  : (LeadsBloc.cachedStatuses
                                            ?.cast<LeadStatus>() ??
                                        <LeadStatus>[]);
                            }
                            if (currentSources.isEmpty) {
                              currentSources =
                                  (latest is LeadsLoaded &&
                                      latest.sources.isNotEmpty)
                                  ? latest.sources
                                  : (LeadsBloc.cachedSources ?? <LeadSource>[]);
                            }
                            if (currentOwners.isEmpty) {
                              currentOwners =
                                  (latest is LeadsLoaded &&
                                      latest.owners.isNotEmpty)
                                  ? latest.owners
                                  : (LeadsBloc.cachedOwners
                                            ?.cast<StaffUser>() ??
                                        <StaffUser>[]);
                            }
                          }

                          if (!context.mounted) return;
                          final newFilter = await LeadFilterSideSheet.show(
                            context,
                            currentFilter: currentFilter,
                            statuses: currentStatuses,
                            sources: currentSources,
                            priorities: currentPriorities,
                            owners: currentOwners,
                          );

                          if (newFilter != null && context.mounted) {
                            context.read<LeadsBloc>().add(
                              FetchLeads(
                                page: 0,
                                size: _pageSizeFor(newFilter),
                                statusId: selectedStatusId,
                                isActive: selectedIsActive ?? true,
                                filterParams: newFilter,
                                searchQuery: _searchController.text.isNotEmpty
                                    ? sanitizeLeadSearchQuery(
                                        _searchController.text,
                                      )
                                    : null,
                                ownershipFilter: _ownershipFilter,
                              ),
                            );
                          }
                        },
                      ),
                      PopupMenuButton<bool>(
                        icon: const Icon(
                          Icons.more_vert,
                          color: AppColors.textPrimary,
                        ),
                        onSelected: (bool showActive) {
                          context.read<LeadsBloc>().add(
                            FetchLeads(
                              page: 0,
                              size: _pageSizeFor(activeFilter),
                              statusId: selectedStatusId,
                              isActive: showActive,
                              filterParams: activeFilter,
                              searchQuery: _searchController.text.isNotEmpty
                                  ? sanitizeLeadSearchQuery(
                                      _searchController.text,
                                    )
                                  : null,
                              ownershipFilter: _ownershipFilter,
                            ),
                          );
                        },
                        itemBuilder: (BuildContext context) =>
                            <PopupMenuEntry<bool>>[
                              PopupMenuItem<bool>(
                                value: selectedIsActive == false ? true : false,
                                child: Row(
                                  children: [
                                    Icon(
                                      selectedIsActive == false
                                          ? Icons.check_circle_outline
                                          : Icons.pause_circle_outline,
                                      size: 20,
                                      color: AppColors.primary,
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      selectedIsActive == false
                                          ? 'Active Leads'
                                          : 'Inactive Leads',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 14,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                      ),
                    ],
                  ),
                ),
                // Search Bar
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16.0),
                  child: Container(
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: AppColors.borderEnabled),
                    ),
                    child: TextField(
                      controller: _searchController,
                      enableInteractiveSelection: true,
                      selectionControls: MaterialTextSelectionControls(),
                      contextMenuBuilder: buildAdaptiveContextMenu,
                      onChanged: (query) => _onSearchChanged(
                        query,
                        selectedStatusId,
                        selectedIsActive,
                        activeFilter,
                      ),
                      decoration: InputDecoration(
                        hintText: 'Search Leads',
                        hintStyle: const TextStyle(
                          color: AppColors.textHint,
                          fontSize: 14,
                        ),
                        prefixIcon: const Icon(
                          Icons.search,
                          color: AppColors.textHint,
                        ),
                        suffixIcon: _searchController.text.isNotEmpty
                            ? IconButton(
                                icon: const Icon(
                                  Icons.clear,
                                  color: AppColors.textHint,
                                  size: 18,
                                ),
                                onPressed: () {
                                  _searchController.clear();
                                  _onSearchChanged(
                                    '',
                                    selectedStatusId,
                                    selectedIsActive,
                                    activeFilter,
                                  );
                                },
                              )
                            : null,
                        border: InputBorder.none,
                        contentPadding: const EdgeInsets.symmetric(
                          vertical: 14,
                        ),
                      ),
                    ),
                  ),
                ),

                const SizedBox(height: 12),
                // Ownership Filter Tabs (Assigned to Me / Managed by Me)
                _buildOwnershipTabs(
                  selectedStatusId: selectedStatusId,
                  selectedIsActive: selectedIsActive,
                  activeFilter: activeFilter,
                ),
                const SizedBox(height: 12),
                // Filter Chips
                if (statuses.isNotEmpty)
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 16.0),
                    child: Row(
                      children: [
                        _buildFilterChip(
                          'All Leads',
                          isSelected: selectedStatusId == null,
                          onTap: () {
                            context.read<LeadsBloc>().add(
                              FetchLeads(
                                page: 0,
                                size: 15,
                                isActive: selectedIsActive ?? true,
                                ownershipFilter: _ownershipFilter,
                              ),
                            );
                          },
                        ),
                        ...statuses.map(
                          (status) => _buildFilterChip(
                            status.statusName,
                            isSelected: selectedStatusId == status.id,
                            onTap: () {
                              context.read<LeadsBloc>().add(
                                FetchLeads(
                                  page: 0,
                                  size: 15,
                                  statusId: status.id,
                                  isActive: selectedIsActive ?? true,
                                  ownershipFilter: _ownershipFilter,
                                ),
                              );
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 16),
                // Leads List
                Expanded(child: _buildLeadsContent(context, state)),
              ],
            );
          },
        ),
      ),
      floatingActionButton: const ExpandableFab(),
    );
  }

  Widget _buildLeadsContent(BuildContext context, LeadsState state) {
    if (state is LeadsLoading) {
      return const Center(child: SpinningLogo(size: 60));
    } else if (state is LeadsError) {
      void retryAll() {
        final bloc = context.read<LeadsBloc>();
        _ensureFilterMetadataLoaded(bloc);
        bloc.add(
          FetchLeads(page: 0, size: 15, ownershipFilter: _ownershipFilter),
        );
      }

      if (ErrorHandler.isServerDownMessage(state.message)) {
        return ServerError503Widget(onRetry: retryAll);
      } else if (ErrorHandler.isNetworkMessage(state.message)) {
        return PoorInternetWidget(onRetry: retryAll);
      }
      return Center(
        child: Text(
          state.message,
          style: const TextStyle(color: AppColors.primary),
        ),
      );
    } else if (state is LeadsLoaded) {
      if (!state.isLeadsLoaded) {
        return const Center(child: SpinningLogo(size: 60));
      }
      final extraMatch = _extraPhoneMatchFor(state.leads);
      if (state.leads.isEmpty && extraMatch == null) {
        return EmptyStateWidget(
          title: 'No Leads Found',
          message: state.searchQuery != null && state.searchQuery!.isNotEmpty
              ? 'No leads match "${state.searchQuery}"'
              : 'There are no leads matching your filter.',
        );
      }
      final selectedIsActive = state.selectedIsActive;
      final selectedStatusId = state.selectedStatusId;
      final activeFilter = state.filterParams;
      final hasExtra = extraMatch != null;
      final extraCount = hasExtra ? 1 : 0;
      final bool showLoader = state.hasMoreLeads || state.isLoadingMore;
      final totalItemCount =
          extraCount +
          state.leads.length +
          (showLoader ? 1 : 0) +
          1; // +1 for loader, +1 for FAB

      return ListView.separated(
        controller: _scrollController,
        padding: const EdgeInsets.symmetric(horizontal: 16.0),
        itemCount: totalItemCount,
        separatorBuilder: (context, index) => const SizedBox(height: 8),
        itemBuilder: (context, index) {
          if (hasExtra && index == 0) {
            return _buildPhoneMatchCard(context, extraMatch, selectedIsActive);
          }
          final leadIndex = index - extraCount;
          if (leadIndex < state.leads.length) {
            final lead = state.leads[leadIndex];
            final fullName = '${lead.firstName} ${lead.lastName}'.trim();
            final displayName = fullName.isNotEmpty
                ? fullName
                : (lead.companyName.trim().isNotEmpty
                      ? lead.companyName.trim()
                      : (lead.phone.isNotEmpty ? lead.phone : 'Unnamed Lead'));
            final String initials =
                (lead.firstName.isNotEmpty
                    ? lead.firstName[0]
                    : (displayName.isNotEmpty ? displayName[0] : 'L')) +
                (lead.lastName.isNotEmpty ? lead.lastName[0] : '');
            final resolvedStatus = _resolveLeadStatus(
              lead,
              state.statuses,
              selectedStatusId: selectedStatusId,
              filterParams: activeFilter,
            );
            final statusColor =
                (resolvedStatus?.color != null &&
                    resolvedStatus!.color.isNotEmpty)
                ? _hexToColor(resolvedStatus.color)
                : (lead.status?.color != null
                      ? _hexToColor(lead.status!.color)
                      : Colors.grey);
            final resolvedStatusName =
                (resolvedStatus?.statusName.trim().isNotEmpty == true &&
                    resolvedStatus!.statusName.toLowerCase() != 'unknown')
                ? resolvedStatus.statusName.trim()
                : (lead.status?.statusName.trim().isNotEmpty == true &&
                          lead.status!.statusName.toLowerCase() != 'unknown'
                      ? lead.status!.statusName.trim()
                      : 'Lead');

            Color priorityColor = Colors.grey;
            if (lead.priority == 'HIGH') priorityColor = AppColors.primary;
            if (lead.priority == 'MEDIUM') priorityColor = Colors.orange;
            if (lead.priority == 'LOW') priorityColor = Colors.green;

            final assigneeName = _resolveAssigneeName(lead, state.owners);

            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () async {
                if (!_canOpenLead(lead)) {
                  _showTopNotice(
                    'Lead is assigned to $assigneeName. View access restricted.',
                  );
                  return;
                }
                final wasEdited = await Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (context) => LeadDetailsScreen(
                      leadId: lead.id,
                      isActive: selectedIsActive ?? true,
                    ),
                  ),
                );
                if (wasEdited == true && context.mounted) {
                  final currentState = context.read<LeadsBloc>().state;
                  final currentStatusId = currentState is LeadsLoaded
                      ? currentState.selectedStatusId
                      : null;
                  final currentIsActive = currentState is LeadsLoaded
                      ? currentState.selectedIsActive
                      : null;
                  final searchQuery = currentState is LeadsLoaded
                      ? currentState.searchQuery
                      : null;
                  final currentFilter = currentState is LeadsLoaded
                      ? currentState.filterParams
                      : null;

                  context.read<LeadsBloc>().add(
                    FetchLeads(
                      page: 0,
                      size: 15,
                      statusId: currentStatusId,
                      isActive: currentIsActive,
                      filterParams: currentFilter,
                      searchQuery: searchQuery,
                      ownershipFilter: _ownershipFilter,
                    ),
                  );
                }
              },
              child: LeadCard(
                leadId: lead.id,
                leadNumber: lead.leadNumber,
                initials: initials.toUpperCase(),
                avatarColor: const Color(0xFFFDE8E1),
                avatarTextColor: const Color(0xFFD97706),
                name: displayName,
                company: lead.companyName,
                email: lead.email,
                source: lead.source?.name,
                status: resolvedStatusName,
                statusBgColor: statusColor.withValues(alpha: 0.15),
                statusTextColor: statusColor,
                priority: lead.priority != null
                    ? '${lead.priority} Priority'
                    : 'No Priority',
                priorityColor: priorityColor,
                createdByName: _resolveCreatorName(lead, state.owners),
                createdAt: lead.createdAt,
                callStatus: lead.callStatus,
                assignee: _resolveAssigneeName(lead, state.owners),
                phone: lead.phone,
                alternatePhone: lead.alternatePhone,
              ),
            );
          }

          if (showLoader && leadIndex == state.leads.length) {
            return const Padding(
              padding: EdgeInsets.symmetric(vertical: 16.0),
              child: Center(child: SpinningLogo(size: 36)),
            );
          }

          return const SizedBox(height: 80); // Padding for FAB
        },
      );
    }
    return const SizedBox();
  }

  Widget _buildFilterChip(
    String label, {
    bool isSelected = false,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.only(right: 8),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          color: isSelected ? AppColors.primary : Colors.white,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: isSelected ? AppColors.primary : AppColors.borderEnabled,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: isSelected ? Colors.white : AppColors.textLabel,
            fontWeight: isSelected ? FontWeight.w600 : FontWeight.normal,
            fontSize: 13,
          ),
        ),
      ),
    );
  }

  Widget _buildOwnershipTabs({
    String? selectedStatusId,
    bool? selectedIsActive,
    LeadFilterParams? activeFilter,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16.0),
      child: Container(
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: AppColors.borderEnabled),
        ),
        child: Row(
          children: [
            _buildOwnershipTabItem(
              label: 'Assigned to Me',
              tab: LeadOwnershipFilter.assignedToMe,
              selectedStatusId: selectedStatusId,
              selectedIsActive: selectedIsActive,
              activeFilter: activeFilter,
            ),
            _buildOwnershipTabItem(
              label: 'Managed by Me',
              tab: LeadOwnershipFilter.managedByMe,
              selectedStatusId: selectedStatusId,
              selectedIsActive: selectedIsActive,
              activeFilter: activeFilter,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildOwnershipTabItem({
    required String label,
    required LeadOwnershipFilter tab,
    String? selectedStatusId,
    bool? selectedIsActive,
    LeadFilterParams? activeFilter,
  }) {
    final isSelected = _ownershipFilter == tab;
    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _onOwnershipTabChanged(
          tab,
          selectedStatusId: selectedStatusId,
          selectedIsActive: selectedIsActive,
          filterParams: activeFilter,
        ),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 9),
          decoration: BoxDecoration(
            color: isSelected ? AppColors.primary : Colors.transparent,
            borderRadius: BorderRadius.circular(7),
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
              color: isSelected ? Colors.white : AppColors.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}
