import 'dart:async';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:crm_mobile/injection/injection.dart';
import 'package:crm_mobile/core/services/oauth_service.dart';
import 'package:crm_mobile/core/services/privilege_service.dart';
import 'package:crm_mobile/core/services/secure_token_storage.dart';
import 'package:crm_mobile/core/theme/app_colors.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:crm_mobile/blocs/leads_bloc.dart';
import 'package:crm_mobile/models/staff_member.dart';
import 'package:crm_mobile/screens/auth/login_screen.dart';
import 'package:crm_mobile/screens/leads/lead_details_screen.dart';
import 'package:crm_mobile/screens/leads/quick_invite_screen.dart';
import 'package:crm_mobile/screens/followups/followups_screen.dart';
import 'package:crm_mobile/screens/followups/lead_followup_details_screen.dart';
import 'package:crm_mobile/screens/notifications/notifications_screen.dart';
import 'package:crm_mobile/screens/staff/staff_detail_screen.dart';
import 'package:crm_mobile/screens/staff/staff_list_screen.dart';

class NavigationService {
  static final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();
  static bool isAppReady = false;
  static bool isLoginScreenActive = false;
  static bool _isHandlingSessionExpired = false;
  static String? _pendingQuickInvitePhone;
  static String? _pendingLeadDetailId;
  static String? _pendingFollowUpLeadId;
  static bool _pendingFollowUpsList = false;
  static String? _pendingStaffDetailId;
  static String? _pendingStaffName;
  static bool _pendingStaffList = false;
  static DateTime? _lastNavigationTime;
  static String? _lastNavigatedTarget;
  static bool Function(String label)? _homeTabSwitcher;
  static OverlayEntry? _inAppBannerEntry;
  static Timer? _inAppBannerTimer;

  static void registerHomeTabSwitcher(bool Function(String label) switcher) {
    _homeTabSwitcher = switcher;
  }

  static void unregisterHomeTabSwitcher(bool Function(String label) switcher) {
    if (_homeTabSwitcher == switcher) {
      _homeTabSwitcher = null;
    }
  }

  static void markAppReady() {
    isAppReady = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (isAppReady) {
        processPendingNavigation();
      }
    });
  }

  static void processPendingNavigation() {
    if (!isAppReady) return;
    if (_pendingFollowUpLeadId != null) {
      final id = _pendingFollowUpLeadId!;
      _clearPendingNavigation();
      navigateToLeadFollowUpDetails(id);
    } else if (_pendingFollowUpsList) {
      _clearPendingNavigation();
      navigateToFollowUps();
    } else if (_pendingStaffDetailId != null) {
      final id = _pendingStaffDetailId!;
      final name = _pendingStaffName;
      _clearPendingNavigation();
      navigateToStaffDetails(id, staffName: name);
    } else if (_pendingStaffList) {
      _clearPendingNavigation();
      navigateToStaffList();
    } else if (_pendingLeadDetailId != null) {
      final id = _pendingLeadDetailId!;
      _clearPendingNavigation();
      navigateToLeadDetails(id);
    } else if (_pendingQuickInvitePhone != null) {
      final phone = _pendingQuickInvitePhone!;
      _clearPendingNavigation();
      navigateToQuickInvite(phone);
    }
  }

  static void _clearPendingNavigation() {
    _pendingFollowUpLeadId = null;
    _pendingFollowUpsList = false;
    _pendingStaffDetailId = null;
    _pendingStaffName = null;
    _pendingStaffList = false;
    _pendingLeadDetailId = null;
    _pendingQuickInvitePhone = null;
  }

  static void _navigateToExpiredLogin({int attempt = 0}) {
    final nav = navigatorKey.currentState;
    if (nav != null) {
      isAppReady = false;
      isLoginScreenActive = true;
      nav.pushAndRemoveUntil(
        MaterialPageRoute(
          builder: (_) => const LoginScreen(sessionExpired: true),
        ),
        (route) => false,
      );
      return;
    }

    if (attempt < 5) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _navigateToExpiredLogin(attempt: attempt + 1);
      });
    } else {
      isLoginScreenActive = false;
    }
  }

  static Future<void> handleSessionExpired() async {
    if (isLoginScreenActive || _isHandlingSessionExpired) {
      return;
    }
    _isHandlingSessionExpired = true;

    try {
      if (sl.isRegistered<OAuthService>()) {
        sl<OAuthService>().invalidateSessionForExpiry();
      }
      if (sl.isRegistered<SecureTokenStorage>()) {
        await sl<SecureTokenStorage>().clearTokens();
      }
      if (sl.isRegistered<SharedPreferences>()) {
        final prefs = sl<SharedPreferences>();
        await prefs.remove('token');
        await prefs.remove('cached_privileges');
      }
      if (sl.isRegistered<PrivilegeService>()) {
        sl<PrivilegeService>().clearPrivileges();
      }

      dismissInAppNotificationBanner();
      isAppReady = false;
      _navigateToExpiredLogin();
    } finally {
      Future.delayed(const Duration(seconds: 2), () {
        _isHandlingSessionExpired = false;
      });
    }
  }

  static void _ensureAppReadyIfMounted() {
    if (!isAppReady && !isLoginScreenActive && navigatorKey.currentState != null) {
      isAppReady = true;
    }
  }

  static void navigateToLeadDetails(String leadId) {
    final cleanId = leadId.trim();
    if (cleanId.isEmpty) return;

    _ensureAppReadyIfMounted();
    if (!isAppReady) {
      _pendingLeadDetailId = cleanId;
      return;
    }

    final now = DateTime.now();
    if (_lastNavigatedTarget == 'lead_$cleanId' &&
        _lastNavigationTime != null &&
        now.difference(_lastNavigationTime!).inMilliseconds < 1500) {
      return;
    }
    _lastNavigatedTarget = 'lead_$cleanId';
    _lastNavigationTime = now;

    void doNavigate() {
      navigatorKey.currentState?.push(
        MaterialPageRoute(
          builder: (_) => LeadDetailsScreen(leadId: cleanId),
        ),
      );
    }

    if (navigatorKey.currentState != null) {
      doNavigate();
    } else {
      Future.delayed(const Duration(milliseconds: 300), doNavigate);
    }
  }

  static void navigateToQuickInvite(String phoneNumber) {
    final cleanPhone = phoneNumber.trim();
    if (cleanPhone.isEmpty) return;

    if (!isAppReady) {
      _pendingQuickInvitePhone = cleanPhone;
      return;
    }

    final now = DateTime.now();
    if (_lastNavigatedTarget == 'quick_$cleanPhone' &&
        _lastNavigationTime != null &&
        now.difference(_lastNavigationTime!).inMilliseconds < 1500) {
      return;
    }
    _lastNavigatedTarget = 'quick_$cleanPhone';
    _lastNavigationTime = now;

    void doNavigate() {
      navigatorKey.currentState?.push(
        MaterialPageRoute(
          builder: (_) => BlocProvider<LeadsBloc>(
            create: (_) => sl<LeadsBloc>(),
            child: QuickInviteScreen(initialPhoneNumber: cleanPhone),
          ),
        ),
      );
    }

    if (navigatorKey.currentState != null) {
      doNavigate();
    } else {
      Future.delayed(const Duration(milliseconds: 300), doNavigate);
    }
  }

  static void navigateToLeadFollowUpDetails(String leadId) {
    final cleanId = leadId.trim();
    if (cleanId.isEmpty) return;

    _ensureAppReadyIfMounted();
    if (!isAppReady) {
      _pendingFollowUpLeadId = cleanId;
      return;
    }

    final now = DateTime.now();
    if (_lastNavigatedTarget == 'followup_$cleanId' &&
        _lastNavigationTime != null &&
        now.difference(_lastNavigationTime!).inMilliseconds < 1500) {
      return;
    }
    _lastNavigatedTarget = 'followup_$cleanId';
    _lastNavigationTime = now;

    void doNavigate() {
      navigatorKey.currentState?.push(
        MaterialPageRoute(
          builder: (_) => LeadFollowUpDetailsScreen(leadId: cleanId),
        ),
      );
    }

    if (navigatorKey.currentState != null) {
      doNavigate();
    } else {
      Future.delayed(const Duration(milliseconds: 300), doNavigate);
    }
  }

  static bool _isDebounced(String key) {
    final now = DateTime.now();
    if (_lastNavigatedTarget == key &&
        _lastNavigationTime != null &&
        now.difference(_lastNavigationTime!).inMilliseconds < 1500) {
      return true;
    }
    _lastNavigatedTarget = key;
    _lastNavigationTime = now;
    return false;
  }

  static void _pushRoute(WidgetBuilder builder) {
    void doNavigate() {
      navigatorKey.currentState?.push(MaterialPageRoute(builder: builder));
    }

    if (navigatorKey.currentState != null) {
      doNavigate();
    } else {
      Future.delayed(const Duration(milliseconds: 300), doNavigate);
    }
  }

  static void navigateToFollowUps() {
    _ensureAppReadyIfMounted();
    if (!isAppReady) {
      _pendingFollowUpsList = true;
      return;
    }
    if (_isDebounced('followups_list')) return;

    void doNavigate() {
      final nav = navigatorKey.currentState;
      if (nav == null) return;
      if (_homeTabSwitcher != null) {
        nav.popUntil((route) => route.isFirst);
        if (_homeTabSwitcher!.call('Follow ups')) return;
      }
      nav.push(
        MaterialPageRoute(
          builder: (_) => const FollowUpsScreen(showBackButton: true),
        ),
      );
    }

    if (navigatorKey.currentState != null) {
      doNavigate();
    } else {
      Future.delayed(const Duration(milliseconds: 300), doNavigate);
    }
  }

  static void navigateToStaffDetails(String staffId, {String? staffName}) {
    final cleanId = staffId.trim();
    if (cleanId.isEmpty) {
      navigateToStaffList();
      return;
    }
    _ensureAppReadyIfMounted();
    if (!isAppReady) {
      _pendingStaffDetailId = cleanId;
      _pendingStaffName = staffName;
      return;
    }
    if (_isDebounced('staff_$cleanId')) return;

    final displayName =
        (staffName != null && staffName.trim().isNotEmpty) ? staffName.trim() : 'Staff Member';
    final placeholder = StaffMember(
      id: cleanId,
      userCode: '',
      username: '',
      email: '',
      phone: '',
      accountStatus: 'ACTIVE',
      createdAt: '',
      fullName: displayName,
      roles: const [],
    );
    _pushRoute((_) => StaffDetailScreen(staff: placeholder));
  }

  static void navigateToStaffList() {
    _ensureAppReadyIfMounted();
    if (!isAppReady) {
      _pendingStaffList = true;
      return;
    }
    if (sl.isRegistered<PrivilegeService>()) {
      final priv = sl<PrivilegeService>();
      if (!priv.hasPrivilege('STAFF_READ') && !priv.hasPrivilege('USER_READ')) {
        navigateToNotifications();
        return;
      }
    }
    if (_isDebounced('staff_list')) return;
    _pushRoute((_) => const StaffListScreen());
  }

  static void navigateToNotifications() {
    if (!isAppReady) return;
    if (_isDebounced('notifications_list')) return;
    _pushRoute((_) => const NotificationsScreen());
  }

  static void dismissInAppNotificationBanner() {
    _inAppBannerTimer?.cancel();
    _inAppBannerTimer = null;
    _inAppBannerEntry?.remove();
    _inAppBannerEntry = null;
  }

  static void showInAppNotificationBanner({
    required String title,
    required String body,
    String? type,
    Map<String, dynamic>? data,
    VoidCallback? onTap,
    Duration duration = const Duration(seconds: 5),
  }) {
    if (!isAppReady || isLoginScreenActive) return;
    final overlay = navigatorKey.currentState?.overlay;
    if (overlay == null) return;

    dismissInAppNotificationBanner();

    final upperType = (type ??
            data?['notificationType']?.toString() ??
            data?['referenceType']?.toString() ??
            '')
        .toUpperCase();
    final combined = '$title $body'.toLowerCase();

    final IconData icon;
    final Color accent;
    if (upperType.contains('FOLLOW') ||
        combined.contains('follow-up') ||
        combined.contains('followup') ||
        combined.contains('follow up')) {
      icon = Icons.event_repeat_rounded;
      accent = const Color(0xFF0EA5E9);
    } else if (upperType.contains('STAFF') ||
        upperType == 'USER' ||
        combined.contains('staff')) {
      icon = Icons.badge_outlined;
      accent = const Color(0xFF8B5CF6);
    } else if (upperType.contains('LEAD') || combined.contains('lead')) {
      icon = Icons.person_add_alt_1_rounded;
      accent = AppColors.primary;
    } else {
      icon = Icons.notifications_active_outlined;
      accent = const Color(0xFF10B981);
    }

    final safeContext = navigatorKey.currentContext;
    final topPadding =
        (safeContext != null ? MediaQuery.of(safeContext).padding.top : 0.0) + 10.0;

    _inAppBannerEntry = OverlayEntry(
      builder: (_) => Positioned(
        top: topPadding,
        left: 14,
        right: 14,
        child: Material(
          color: Colors.transparent,
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: -32, end: 0),
            duration: const Duration(milliseconds: 240),
            curve: Curves.easeOutCubic,
            builder: (context, dy, child) =>
                Transform.translate(offset: Offset(0, dy), child: child),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                dismissInAppNotificationBanner();
                onTap?.call();
              },
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: accent.withValues(alpha: 0.28)),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x26000000),
                      blurRadius: 14,
                      offset: Offset(0, 6),
                    ),
                  ],
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: accent.withValues(alpha: 0.12),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(icon, color: accent, size: 20),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title.isNotEmpty ? title : 'New Notification',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          if (body.isNotEmpty) ...[
                            const SizedBox(height: 2),
                            Text(
                              body,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12.5,
                                color: AppColors.textSecondary,
                                height: 1.3,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    IconButton(
                      icon: const Icon(Icons.close, size: 18, color: AppColors.textHint),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                      visualDensity: VisualDensity.compact,
                      onPressed: dismissInAppNotificationBanner,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    overlay.insert(_inAppBannerEntry!);
    _inAppBannerTimer = Timer(duration, dismissInAppNotificationBanner);
  }
}
