import 'dart:async';
import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:crm_mobile/widgets/in_app_audio_player_modal.dart';
import 'package:crm_mobile/core/utils/navigation_service.dart';
import 'package:crm_mobile/injection/injection.dart';
import 'package:crm_mobile/repositories/leads_repository.dart';
import 'package:dartz/dartz.dart';
import 'package:crm_mobile/core/error/failure.dart';
import 'package:crm_mobile/blocs/leads_bloc.dart';
import 'package:crm_mobile/blocs/leads_state.dart';
import 'package:crm_mobile/core/network/api_constants.dart';
import 'package:crm_mobile/core/services/auto_call_recording_uploader.dart';
import 'package:crm_mobile/models/dialpad_lead_search_result.dart';

class CallRecordingService {
  static const MethodChannel _channel = MethodChannel('com.example.crm_mobile/call_recording');
  static const String _pendingOverlayInvitesKey = 'pending_overlay_quick_invites';
  static const int _pendingInviteMaxAgeMs = 48 * 60 * 60 * 1000;
  static bool _isOverlayListenerInitialized = false;
  static String? _lastOverlayLookupPhone;
  static DateTime? _lastOverlayLookupTime;
  static Timer? _postCallRetryTimer;
  static Timer? _pendingQueueRetryTimer;
  static int _pendingQueueRetryCount = 0;
  static final Set<String> _inFlightOverlayQuickAddPhones = {};
  static Future<({bool hasPending, bool flushedAny})>? _inFlightQueueFlush;

  static void initializeOverlayListener() {
    if (_isOverlayListenerInitialized) return;
    _isOverlayListenerInitialized = true;
    if (sl.isRegistered<SharedPreferences>()) {
      sl<SharedPreferences>().setString('overlay_leads_base_url', ApiUrl.leadService);
    }

    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onCallDetected') {
        final Map<dynamic, dynamic>? args = call.arguments as Map<dynamic, dynamic>?;
        final String? phone = args?['phoneNumber'] as String?;
        if (phone != null && phone.trim().isNotEmpty) {
          _checkLeadAndNotifyOverlay(phone.trim());
        }
      } else if (call.method == 'onQuickAddLeadFromOverlay') {
        final Map<dynamic, dynamic>? args = call.arguments as Map<dynamic, dynamic>?;
        final String? phone = args?['phoneNumber'] as String?;
        if (phone != null && phone.trim().isNotEmpty) {
          _performQuickAddLeadFromOverlay(phone.trim());
        }
      } else if (call.method == 'onFloatingCardAction') {
        final Map<dynamic, dynamic>? args = call.arguments as Map<dynamic, dynamic>?;
        final String? phone = args?['phoneNumber'] as String?;
        final String? leadId = args?['leadId'] as String?;
        final String? action = args?['action'] as String?;

        if (action == 'ACTION_VIEW_DETAILS' && leadId != null && leadId.trim().isNotEmpty) {
          NavigationService.navigateToLeadDetails(leadId.trim());
        } else if (phone != null && phone.trim().isNotEmpty) {
          NavigationService.navigateToQuickInvite(phone.trim());
        }
      } else if (call.method == 'onCallEnded') {
        final Map<dynamic, dynamic>? args = call.arguments as Map<dynamic, dynamic>?;
        final String? phone = args?['phoneNumber'] as String?;
        final bool isMissed = args?['isMissed'] as bool? ?? false;
        final bool wasOffhook = args?['wasOffhook'] as bool? ?? false;
        final int offhookDurationMs = (args?['offhookDurationMs'] as num?)?.toInt() ?? 0;
        final int endedAtMs = (args?['endedAtMs'] as num?)?.toInt() ??
            DateTime.now().millisecondsSinceEpoch;
        AutoCallRecordingUploader.recordNativeCallEnded(
          phone: phone,
          endedAtMs: endedAtMs,
          wasOffhook: wasOffhook,
        );
        debugPrint(
          'Call ended detected via channel: phone=$phone, isMissed=$isMissed, wasOffhook=$wasOffhook, offhookDurationMs=$offhookDurationMs',
        );
        AutoCallRecordingUploader.syncRecentCallsIfAvailable(force: true);
        _schedulePostCallRetries();
      }
    });

    _channel.invokeMethod<Map<dynamic, dynamic>>('getInitialOverlayAction').then((data) {
      if (data != null) {
        final phone = data['phoneNumber'] as String?;
        final leadId = data['leadId'] as String?;
        final action = data['action'] as String?;
        if (action == 'ACTION_VIEW_DETAILS' && leadId != null && leadId.trim().isNotEmpty) {
          NavigationService.navigateToLeadDetails(leadId.trim());
        } else if (phone != null && phone.trim().isNotEmpty) {
          NavigationService.navigateToQuickInvite(phone.trim());
        }
      }
    }).catchError((_) {});
  }

  @visibleForTesting
  static Map<String, dynamic> resolveOverlayLeadPayload({
    required String phone,
    required bool found,
    required String leadName,
    required String leadId,
    required String assignedToName,
    required String assignedToId,
    required bool canView,
    required String currentUserId,
    required String currentUserName,
  }) {
    String cleanVal(String? v) {
      final t = v?.trim() ?? '';
      return t.toLowerCase() == 'null' ? '' : t;
    }

    var displayAssigned = cleanVal(assignedToName);
    final cleanLeadName = cleanVal(leadName);
    final cleanLeadId = cleanVal(leadId);
    final cleanAssignedId = cleanVal(assignedToId);
    bool isAssignedToMe = false;
    bool isAssignedToOther = false;

    if (found) {
      final lowerAssigned = displayAssigned.toLowerCase();
      final isUnassigned = displayAssigned.isEmpty ||
          lowerAssigned == 'unassigned' ||
          lowerAssigned == 'n/a' ||
          lowerAssigned == 'none';
      final normalizedOwnerName = lowerAssigned.split(' - ').first.trim();
      final normalizedCurrentName = currentUserName.trim().toLowerCase();
      final normalizedAssignedId = cleanAssignedId;
      final normalizedCurrentId = currentUserId.trim();

      if (normalizedAssignedId.isNotEmpty && normalizedCurrentId.isNotEmpty) {
        if (normalizedAssignedId == normalizedCurrentId) {
          isAssignedToMe = true;
        } else {
          isAssignedToOther = true;
        }
      } else if (!isUnassigned || normalizedAssignedId.isNotEmpty) {
        if (normalizedCurrentName.isNotEmpty &&
            normalizedOwnerName.isNotEmpty &&
            normalizedOwnerName == normalizedCurrentName &&
            canView) {
          isAssignedToMe = true;
        } else {
          isAssignedToOther = true;
        }
      } else if (!canView) {
        isAssignedToOther = true;
      } else {
        isAssignedToMe = true;
      }

      if (!canView && !isAssignedToMe) {
        isAssignedToOther = true;
      }
      if (isAssignedToOther && displayAssigned.isEmpty) {
        displayAssigned = 'Another Staff';
      }
    }

    return {
      'phoneNumber': phone,
      'isExisting': found,
      'leadName': cleanLeadName.isNotEmpty
          ? cleanLeadName
          : (found ? 'Existing Lead' : 'Unknown Caller'),
      'leadId': isAssignedToOther && !canView ? '' : cleanLeadId,
      'badgeMessage': isAssignedToOther
          ? 'ASSIGNED TO ${displayAssigned.toUpperCase()}'
          : (found ? 'LEAD ALREADY EXISTS' : 'NEW NUMBER'),
      'assignedToName': displayAssigned,
      'isAssignedToOther': isAssignedToOther,
      'isAssignedToMe': isAssignedToMe,
    };
  }

  static Future<void> _checkLeadAndNotifyOverlay(String phone) async {
    try {
      final cleanDigits = phone.replaceAll(RegExp(r'[^\d]'), '');
      if (cleanDigits.length < 7) return;

      final last10 = cleanDigits.length >= 10 ? cleanDigits.substring(cleanDigits.length - 10) : cleanDigits;
      final now = DateTime.now();
      if (_lastOverlayLookupPhone == last10 &&
          _lastOverlayLookupTime != null &&
          now.difference(_lastOverlayLookupTime!).inSeconds < 5) {
        return;
      }
      if (!sl.isRegistered<LeadsRepository>() || !sl.isRegistered<SharedPreferences>()) {
        return;
      }

      final repo = sl<LeadsRepository>();

      bool found = false;
      String leadName = '';
      String leadId = '';
      String assignedToName = '';
      String assignedToId = '';
      bool canView = true;
      bool hadApiFailure = false;

      final queries = <String>[
        if (last10.isNotEmpty) last10,
        if (phone.trim().isNotEmpty && phone.trim() != last10) phone.trim(),
      ];

      String firstNonEmpty(List<String?> values) => values
          .map((v) => v?.trim() ?? '')
          .firstWhere(
            (v) => v.isNotEmpty && v.toLowerCase() != 'null',
            orElse: () => '',
          );

      // 1. Check via searchLeadByNumber (/leads/search/number?phone=...) with deduplicated queries
      for (final q in queries) {
        if (found) break;
        try {
          final result = await repo.searchLeadByNumber(q);
          result.fold((_) {
            hadApiFailure = true;
          }, (DialpadLeadSearchResult data) {
            if (data.alreadyMapped || (data.leadId != null && data.leadId!.trim().isNotEmpty)) {
              found = true;
              leadName = firstNonEmpty([data.name, data.leadNumber, 'Existing Lead']);
              leadId = data.leadId?.trim() ?? '';
              assignedToName = firstNonEmpty([
                data.assignedToName,
                data.assignedToInfo,
                data.assignedToRole,
              ]);
              assignedToId = data.assignedToId?.trim() ?? '';
              canView = data.canView;
            }
          });
        } catch (_) {
          hadApiFailure = true;
        }
      }

      // 2. Fallback: only if searchLeadByNumber failed, query getLeads once with last10
      if (!found && hadApiFailure && last10.isNotEmpty) {
        try {
          final allLeadsRes = await repo.getLeads(0, 20, searchQuery: last10);
          allLeadsRes.fold((_) {}, (leads) {
            for (final l in leads) {
              final leadDigits = l.phone.replaceAll(RegExp(r'[^\d]'), '');
              if (leadDigits.endsWith(last10) || (leadDigits.isNotEmpty && last10.endsWith(leadDigits))) {
                found = true;
                final fullName = '${l.firstName} ${l.lastName}'.trim();
                leadName = fullName.isNotEmpty ? fullName : (l.companyName.isNotEmpty ? l.companyName : 'Existing Lead');
                leadId = l.id;
                assignedToName = l.ownerUserName?.trim() ?? '';
                assignedToId = l.ownerUserId?.trim() ?? '';
                canView = true;
                break;
              }
            }
          });
        } catch (_) {}
      }

      final prefs = sl<SharedPreferences>();
      final payload = resolveOverlayLeadPayload(
        phone: phone,
        found: found,
        leadName: leadName,
        leadId: leadId,
        assignedToName: assignedToName,
        assignedToId: assignedToId,
        canView: canView,
        currentUserId: prefs.getString('userId')?.trim() ?? '',
        currentUserName: prefs.getString('userName')?.trim() ?? '',
      );

      if (found || !hadApiFailure) {
        _lastOverlayLookupPhone = last10;
        _lastOverlayLookupTime = DateTime.now();
      }

      debugPrint('[OverlayLeadCheck] $payload');
      await _channel.invokeMethod('updateFloatingCardLeadInfo', payload);
    } catch (e) {
      debugPrint('Error checking lead in overlay: $e');
    }
  }

  static String _normalizeLast10(String phone) {
    final digits = phone.replaceAll(RegExp(r'[^\d]'), '');
    if (digits.length >= 10) return digits.substring(digits.length - 10);
    return digits;
  }

  static Future<SharedPreferences?> _getPrefs() async {
    try {
      return sl.isRegistered<SharedPreferences>()
          ? sl<SharedPreferences>()
          : await SharedPreferences.getInstance();
    } catch (_) {
      return null;
    }
  }

  static Future<List<Map<String, dynamic>>> _readPendingOverlayInvites(
    SharedPreferences prefs, {
    bool reload = false,
  }) async {
    if (reload) {
      try {
        await prefs.reload();
      } catch (_) {}
    }
    final raw = prefs.getString(_pendingOverlayInvitesKey);
    if (raw == null || raw.trim().isEmpty) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      final now = DateTime.now().millisecondsSinceEpoch;
      return decoded
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .where((item) {
            final phone = item['phoneNumber']?.toString() ?? '';
            final ts = (item['callStartTimestamp'] as num?)?.toInt() ?? 0;
            return _normalizeLast10(phone).length >= 5 &&
                (ts <= 0 || (now - ts) <= _pendingInviteMaxAgeMs);
          })
          .toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> _writePendingOverlayInvites(
    SharedPreferences prefs,
    List<Map<String, dynamic>> items,
  ) async {
    if (items.isEmpty) {
      await prefs.remove(_pendingOverlayInvitesKey);
    } else {
      await prefs.setString(_pendingOverlayInvitesKey, jsonEncode(items));
    }
  }

  static Future<void> _upsertPendingOverlayInvite(
    SharedPreferences prefs,
    Map<String, dynamic> entry,
  ) async {
    final key = _normalizeLast10(entry['phoneNumber']?.toString() ?? '');
    if (key.length < 5) return;
    final items = await _readPendingOverlayInvites(prefs);
    items.removeWhere(
      (item) => _normalizeLast10(item['phoneNumber']?.toString() ?? '') == key,
    );
    items.add(entry);
    await _writePendingOverlayInvites(prefs, items);
  }

  static Future<void> _removePendingOverlayInvite(
    SharedPreferences prefs,
    String phone,
  ) async {
    final key = _normalizeLast10(phone);
    if (key.isEmpty) return;
    final items = await _readPendingOverlayInvites(prefs);
    final before = items.length;
    items.removeWhere(
      (item) => _normalizeLast10(item['phoneNumber']?.toString() ?? '') == key,
    );
    if (items.length != before) {
      await _writePendingOverlayInvites(prefs, items);
    }
  }

  static bool _isAlreadyExistsFailure(String message) {
    final lower = message.toLowerCase();
    return lower.contains('already') ||
        lower.contains('exist') ||
        lower.contains('duplicate') ||
        lower.contains('unique') ||
        lower.contains('409');
  }

  static bool _isNonRetryableClientError(String message) {
    final lower = message.toLowerCase();
    // Treat 401/unauthorized as retryable so queued invites sync after token refresh.
    return lower.contains('400') ||
        lower.contains('403') ||
        lower.contains('404') ||
        lower.contains('422') ||
        lower.contains('forbidden') ||
        lower.contains('validation') ||
        lower.contains('invalid phone') ||
        lower.contains('invalid number');
  }

  static Future<({
    bool succeeded,
    bool retryable,
    String? leadId,
    DialpadLeadSearchResult? existingMatch,
    String? errorMessage,
  })> _submitOrResolveQuickAdd({
    required LeadsRepository repo,
    required Map<String, dynamic> payload,
    required String phoneToSave,
    Duration inviteTimeout = const Duration(seconds: 30),
    Duration lookupTimeout = const Duration(seconds: 10),
  }) async {
    final inviteFuture = repo is LeadsRepositoryImpl
        ? repo.quickInviteLeadReturningId(
            payload,
            sendTimeout: inviteTimeout,
            receiveTimeout: inviteTimeout,
          )
        : repo
            .quickInviteLead(payload)
            .then((r) => r.map((_) => null as String?));

    final result = await inviteFuture.timeout(
      inviteTimeout,
      onTimeout: () => Left(ServerFailure('Quick add timed out')),
    );

    String? resolvedId;
    bool inviteSucceeded = false;
    bool retryable = true;
    String? errMsg;
    DialpadLeadSearchResult? existingMatch;

    result.fold(
      (failure) {
        errMsg = failure.message;
        if (_isAlreadyExistsFailure(failure.message)) {
          inviteSucceeded = true;
          retryable = false;
        } else {
          retryable = !_isNonRetryableClientError(failure.message);
        }
      },
      (createdId) {
        inviteSucceeded = true;
        retryable = false;
        if (createdId != null && createdId.trim().isNotEmpty) {
          resolvedId = createdId.trim();
        }
      },
    );

    if (!inviteSucceeded) {
      return (
        succeeded: false,
        retryable: retryable,
        leadId: null,
        existingMatch: null,
        errorMessage: errMsg,
      );
    }

    AutoCallRecordingUploader.invalidatePhoneLookupCache(phoneToSave);

    if (resolvedId == null || resolvedId!.isEmpty) {
      try {
        final searchRes = await repo.searchLeadByNumber(phoneToSave).timeout(
          lookupTimeout,
          onTimeout: () => Left(ServerFailure('Search timed out')),
        );
        searchRes.fold((_) {}, (r) {
          if (r.alreadyMapped ||
              (r.leadId != null && r.leadId!.trim().isNotEmpty)) {
            resolvedId = r.leadId?.trim();
            existingMatch = r;
          }
        });
      } catch (_) {}
    }

    return (
      succeeded: true,
      retryable: false,
      leadId: resolvedId,
      existingMatch: existingMatch,
      errorMessage: null,
    );
  }

  static void _schedulePostCallRetries([int index = 0]) {
    const delays = [5, 15, 30];
    if (index >= delays.length) return;
    _postCallRetryTimer?.cancel();
    _postCallRetryTimer = Timer(Duration(seconds: delays[index]), () {
      AutoCallRecordingUploader.syncRecentCallsIfAvailable(force: true);
      _schedulePostCallRetries(index + 1);
    });
  }

  static void _schedulePendingQuickAddRetry() {
    if (_pendingQueueRetryTimer?.isActive ?? false) return;
    if (_pendingQueueRetryCount >= 6) return;
    final delaySec = 15 * (_pendingQueueRetryCount + 1);
    _pendingQueueRetryCount++;
    _pendingQueueRetryTimer = Timer(Duration(seconds: delaySec), () {
      AutoCallRecordingUploader.syncRecentCallsIfAvailable(force: true);
    });
  }

  static Future<({bool hasPending, bool flushedAny})>
      flushPendingOverlayQuickInvites() {
    final inFlight = _inFlightQueueFlush;
    if (inFlight != null) return inFlight;
    final future = _flushPendingOverlayQuickInvitesInternal()
        .whenComplete(() => _inFlightQueueFlush = null);
    _inFlightQueueFlush = future;
    return future;
  }

  static Future<({bool hasPending, bool flushedAny})>
      _flushPendingOverlayQuickInvitesInternal() async {
    if (!sl.isRegistered<LeadsRepository>()) {
      return (hasPending: false, flushedAny: false);
    }
    final prefs = await _getPrefs();
    if (prefs == null) return (hasPending: false, flushedAny: false);

    final pending = await _readPendingOverlayInvites(prefs, reload: true);
    if (pending.isEmpty) {
      _pendingQueueRetryCount = 0;
      return (hasPending: false, flushedAny: false);
    }

    final repo = sl<LeadsRepository>();
    var flushedAny = false;
    var stillHasPending = false;

    for (final item in pending) {
      final phone = item['phoneNumber']?.toString() ?? '';
      final phoneToSave = _normalizeLast10(phone);
      if (phoneToSave.length < 5) {
        await _removePendingOverlayInvite(prefs, phone);
        continue;
      }
      if (_inFlightOverlayQuickAddPhones.contains(phoneToSave)) {
        stillHasPending = true;
        continue;
      }

      String? leadId;
      var resolvedFromServer = false;
      try {
        final searchRes = await repo.searchLeadByNumber(phoneToSave).timeout(
          const Duration(seconds: 10),
          onTimeout: () => Left(ServerFailure('Search timed out')),
        );
        searchRes.fold((_) {}, (r) {
          if (r.alreadyMapped && r.leadId != null && r.leadId!.trim().isNotEmpty) {
            leadId = r.leadId!.trim();
            resolvedFromServer = true;
          }
        });
      } catch (_) {}

      var failedRetryable = false;
      var failedFatal = false;

      if (!resolvedFromServer && item['leadCreated'] != true) {
        final payload = <String, dynamic>{
          'phone': phoneToSave,
          'mobile': phoneToSave,
          'mobileNumber': phoneToSave,
          'firstName': 'quick call user',
          'name': 'quick call user',
        };
        final assignedTo = item['assignedTo']?.toString().trim();
        if (assignedTo != null && assignedTo.isNotEmpty) {
          payload['assignedTo'] = assignedTo;
          payload['ownerUserId'] = assignedTo;
        }
        final statusId = item['leadStatusId']?.toString().trim();
        if (statusId != null && statusId.isNotEmpty) {
          payload['leadStatusId'] = statusId;
          payload['statusId'] = statusId;
        }

        final res = await _submitOrResolveQuickAdd(
          repo: repo,
          payload: payload,
          phoneToSave: phoneToSave,
        );
        if (res.succeeded) {
          leadId = res.leadId;
          if (leadId == null || leadId!.isEmpty) {
            await _upsertPendingOverlayInvite(prefs, {
              ...item,
              'leadCreated': true,
            });
            failedRetryable = true;
          }
        } else if (res.retryable) {
          failedRetryable = true;
        } else {
          failedFatal = true;
        }
      } else if (!resolvedFromServer && item['leadCreated'] == true) {
        failedRetryable = true;
      }

      if (leadId != null && leadId!.isNotEmpty) {
        AutoCallRecordingUploader.invalidatePhoneLookupCache(phoneToSave);
        AutoCallRecordingUploader.registerLeadPhones(
          leadId: leadId!,
          primaryPhone: phoneToSave,
        );
        await _removePendingOverlayInvite(prefs, phoneToSave);
        flushedAny = true;
        debugPrint('[QuickAddQueue] Flushed $phoneToSave -> leadId=$leadId');
      } else if (failedFatal) {
        await _removePendingOverlayInvite(prefs, phoneToSave);
      } else if (failedRetryable) {
        stillHasPending = true;
      }
    }

    if (stillHasPending) {
      _schedulePendingQuickAddRetry();
    } else {
      _pendingQueueRetryCount = 0;
      _pendingQueueRetryTimer?.cancel();
      _pendingQueueRetryTimer = null;
    }

    return (hasPending: stillHasPending, flushedAny: flushedAny);
  }

  @visibleForTesting
  static void resetOverlayQueueStateForTesting() {
    _inFlightOverlayQuickAddPhones.clear();
    _inFlightQueueFlush = null;
    _pendingQueueRetryTimer?.cancel();
    _pendingQueueRetryTimer = null;
    _postCallRetryTimer?.cancel();
    _postCallRetryTimer = null;
    _pendingQueueRetryCount = 0;
    _lastOverlayLookupPhone = null;
    _lastOverlayLookupTime = null;
  }

  static Future<void> _performQuickAddLeadFromOverlay(String phone) async {
    final cleanDigits = phone.replaceAll(RegExp(r'[^\d]'), '');
    if (cleanDigits.length < 5) {
      debugPrint('[QuickAdd] Phone number invalid: $phone');
      await _channel.invokeMethod('updateFloatingCardLeadInfo', {
        'phoneNumber': phone,
        'isExisting': false,
        'leadName': 'Unknown Caller',
        'leadId': '',
        'badgeMessage': 'INVALID NUMBER',
      });
      return;
    }

    final phoneToSave = _normalizeLast10(phone);
    _inFlightOverlayQuickAddPhones.add(phoneToSave);

    try {
      final prefs = await _getPrefs();
      final currentUserId = prefs?.getString('userId')?.trim();
      final currentUserName = prefs?.getString('userName')?.trim() ?? '';

      final Map<String, dynamic> payload = {
        'phone': phoneToSave,
        'mobile': phoneToSave,
        'mobileNumber': phoneToSave,
        'firstName': 'quick call user',
        'name': 'quick call user',
      };

      if (currentUserId != null && currentUserId.isNotEmpty) {
        payload['assignedTo'] = currentUserId;
        payload['ownerUserId'] = currentUserId;
      }

      String? defaultStatusId;
      // Check if LeadsBloc has default status already cached
      if (sl.isRegistered<LeadsBloc>()) {
        final state = sl<LeadsBloc>().state;
        if (state is LeadsLoaded && state.statuses.isNotEmpty) {
          final def = state.statuses.firstWhere(
            (s) => s.isDefault == true,
            orElse: () => state.statuses.first,
          );
          defaultStatusId = def.id;
          payload['leadStatusId'] = def.id;
          payload['statusId'] = def.id;
          if (prefs != null && def.id.isNotEmpty) {
            await prefs.setString('default_lead_status_id', def.id);
          }
        }
      }

      final queueEntry = <String, dynamic>{
        'phoneNumber': phoneToSave,
        'assignedTo': currentUserId ?? '',
        'leadStatusId': defaultStatusId ?? '',
        'callStartTimestamp': DateTime.now().millisecondsSinceEpoch,
        'leadCreated': false,
      };
      if (prefs != null) {
        await _upsertPendingOverlayInvite(prefs, queueEntry);
      }

      final repo = sl<LeadsRepository>();
      final res = await _submitOrResolveQuickAdd(
        repo: repo,
        payload: payload,
        phoneToSave: phoneToSave,
      );

      if (res.succeeded) {
        final newLeadId = res.leadId ?? '';
        debugPrint('[QuickAdd] Success for $phoneToSave (leadId=$newLeadId)');

        if (newLeadId.isNotEmpty) {
          if (prefs != null) {
            await _removePendingOverlayInvite(prefs, phoneToSave);
          }
          AutoCallRecordingUploader.registerLeadPhones(
            leadId: newLeadId,
            primaryPhone: phoneToSave,
          );
        } else if (prefs != null) {
          await _upsertPendingOverlayInvite(prefs, {
            ...queueEntry,
            'leadCreated': true,
          });
          _schedulePendingQuickAddRetry();
        }

        if (res.existingMatch != null) {
          final m = res.existingMatch!;
          final cardPayload = resolveOverlayLeadPayload(
            phone: phone,
            found: true,
            leadName: (m.name?.trim().isNotEmpty ?? false)
                ? m.name!.trim()
                : 'quick call user',
            leadId: newLeadId,
            assignedToName: m.assignedToName ?? m.assignedToInfo ?? '',
            assignedToId: m.assignedToId ?? '',
            canView: m.canView,
            currentUserId: currentUserId ?? '',
            currentUserName: currentUserName,
          );
          await _channel.invokeMethod('updateFloatingCardLeadInfo', cardPayload);
        } else {
          await _channel.invokeMethod('updateFloatingCardLeadInfo', {
            'phoneNumber': phone,
            'isExisting': true,
            'leadName': 'quick call user',
            'leadId': newLeadId,
            'badgeMessage': 'LEAD ALREADY EXISTS',
            'assignedToName': 'You',
            'isAssignedToOther': false,
            'isAssignedToMe': true,
          });
        }

        if (newLeadId.isNotEmpty) {
          await AutoCallRecordingUploader.trackCurrentCallForLead(
            leadId: newLeadId,
            phoneNumber: phoneToSave,
            leadName: 'quick call user',
          );
        }
      } else if (res.retryable) {
        debugPrint('[QuickAdd] Slow/offline (${res.errorMessage}); queued $phoneToSave');
        _schedulePendingQuickAddRetry();
        await _channel.invokeMethod('updateFloatingCardLeadInfo', {
          'phoneNumber': phone,
          'isExisting': false,
          'leadName': 'Unknown Caller',
          'leadId': '',
          'badgeMessage': 'QUEUED - WILL SYNC',
        });
      } else {
        debugPrint('[QuickAdd] Rejected: ${res.errorMessage}');
        if (prefs != null) {
          await _removePendingOverlayInvite(prefs, phoneToSave);
        }
        await _channel.invokeMethod('updateFloatingCardLeadInfo', {
          'phoneNumber': phone,
          'isExisting': false,
          'leadName': 'Unknown Lead',
          'leadId': '',
          'badgeMessage': 'ADD FAILED - RETRY',
        });
      }
    } catch (e) {
      debugPrint('[QuickAdd] Error in _performQuickAddLeadFromOverlay: $e');
      _schedulePendingQuickAddRetry();
      try {
        await _channel.invokeMethod('updateFloatingCardLeadInfo', {
          'phoneNumber': phone,
          'isExisting': false,
          'leadName': 'Unknown Caller',
          'leadId': '',
          'badgeMessage': 'QUEUED - WILL SYNC',
        });
      } catch (_) {}
    } finally {
      _inFlightOverlayQuickAddPhones.remove(phoneToSave);
    }
  }

  Future<bool> hasOverlayPermission() async {
    try {
      final bool? result = await _channel.invokeMethod('hasOverlayPermission');
      return result ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<void> requestOverlayPermission() async {
    try {
      await _channel.invokeMethod('requestOverlayPermission');
    } catch (_) {}
  }

  Future<bool> hasCallScreeningRole() async {
    try {
      final bool? result = await _channel.invokeMethod('hasCallScreeningRole');
      return result ?? true;
    } catch (_) {
      return true;
    }
  }

  Future<void> requestCallScreeningRole() async {
    try {
      await _channel.invokeMethod('requestCallScreeningRole');
    } catch (_) {}
  }

  Future<bool> requestPermissionsSequentially() async {
    try {
      final bool result = await _channel.invokeMethod('requestPermissionsSequentially');
      return result;
    } on PlatformException catch (e) {
      print("Failed to request permissions sequentially: '${e.message}'.");
      return false;
    }
  }

  Future<bool> hasStoragePermission() async {
    try {
      final bool result = await _channel.invokeMethod('hasStoragePermission');
      return result;
    } on PlatformException catch (e) {
      print("Failed to check storage permission: '${e.message}'.");
      return false;
    }
  }

  Future<void> openStoragePermissionSettings() async {
    try {
      await _channel.invokeMethod('openStoragePermissionSettings');
    } on PlatformException catch (e) {
      print("Failed to open storage permission settings: '${e.message}'.");
    }
  }

  Future<bool> requestAllFilesAccess() async {
    try {
      final bool result = await _channel.invokeMethod('requestAllFilesAccess');
      return result;
    } on PlatformException catch (e) {
      print("Failed to request all files access: '${e.message}'.");
      return false;
    }
  }

  Future<bool> isCallOngoing() async {
    try {
      final bool? result = await _channel.invokeMethod('isCallOngoing');
      return result ?? false;
    } catch (_) {
      return false;
    }
  }


  Future<String?> findLatestSystemRecording({
    required int callTimestamp,
    String phoneNumber = "",
  }) async {
    try {
      final String? path = await _channel.invokeMethod('findLatestSystemRecording', {
        'callTimestamp': callTimestamp,
        'phoneNumber': phoneNumber,
      });
      return path;
    } on PlatformException catch (e) {
      print("Failed to find latest system recording: '${e.message}'.");
      return null;
    }
  }

  Future<List<Map<String, dynamic>>> getAllSystemRecordings(String phoneNumber, {int callTimestamp = 0}) async {
    try {
      final List<dynamic>? recordings = await _channel.invokeMethod('getAllSystemRecordings', {
        'phoneNumber': phoneNumber,
        'callTimestamp': callTimestamp,
      });
      if (recordings == null) return [];
      
      return recordings.map((e) {
        final map = Map<String, dynamic>.from(e as Map);
        return map;
      }).toList();
    } on PlatformException catch (e) {
      print("Failed to get all system recordings: '${e.message}'.");
      return [];
    }
  }

  Future<Map<String, dynamic>?> getLatestCallDetails({
    required String phoneNumber,
    int callTimestamp = 0,
  }) async {
    try {
      final Map<dynamic, dynamic>? res = await _channel.invokeMethod('getLatestCallDetails', {
        'phoneNumber': phoneNumber,
        'callTimestamp': callTimestamp,
      });
      if (res != null) {
        return Map<String, dynamic>.from(res);
      }
      return null;
    } on PlatformException catch (e) {
      print("Failed to get latest call details: '${e.message}'.");
      return null;
    }
  }

  Future<List<Map<String, dynamic>>> getSystemCallLogs(String phoneNumber) async {
    try {
      final List<dynamic>? res = await _channel.invokeMethod('getSystemCallLogs', {
        'phoneNumber': phoneNumber,
      });
      if (res != null) {
        return res.map((e) => Map<String, dynamic>.from(e as Map)).toList();
      }
      return [];
    } on PlatformException catch (e) {
      print("Failed to get system call logs: '${e.message}'.");
      return [];
    }
  }

  /// Gets the device's own phone number from SIM / call log.
  /// Returns the phone number string, or empty string if unavailable.
  Future<String> getDevicePhoneNumber() async {
    try {
      final String? result = await _channel.invokeMethod('getDevicePhoneNumber');
      return result ?? '';
    } on PlatformException catch (e) {
      print("Failed to get device phone number: '${e.message}'.");
      return '';
    }
  }

  Future<void> playRecording(String path, {BuildContext? context, String? title, Function(int)? onDurationFound}) async {
    if (context != null && context.mounted) {
      InAppAudioPlayerModal.show(context, filePath: path, title: title ?? 'Recording', onDurationFound: onDurationFound);
      return;
    }

    try {
      await _channel.invokeMethod('playRecording', {
        'path': path,
      });
    } on PlatformException catch (e) {
      print("Failed to play recording: '${e.message}'.");
    }
  }

  Future<String?> saveToDownloads({
    required String filePath,
    required String fileName,
    String? mimeType,
  }) async {
    try {
      final String? savedPath = await _channel.invokeMethod('saveToDownloads', {
        'filePath': filePath,
        'fileName': fileName,
        'mimeType': mimeType,
      });
      return savedPath;
    } on PlatformException catch (e) {
      print("Failed to save to downloads: '${e.message}'.");
      return null;
    }
  }

  Future<String> detectCallType({
    required String filePath,
    required String fileName,
    required String phoneNumber,
    required int timestamp,
    int callTimestamp = 0,
  }) async {
    try {
      final String? type = await _channel.invokeMethod('detectCallType', {
        'filePath': filePath,
        'fileName': fileName,
        'phoneNumber': phoneNumber,
        'timestamp': timestamp,
        'callTimestamp': callTimestamp,
      });
      return type ?? 'inbound';
    } on PlatformException catch (e) {
      print("Failed to detect call type: '${e.message}'.");
      return 'inbound';
    }
  }

  Future<int> getAudioDuration(String filePath) async {
    try {
      final int ms = await _channel.invokeMethod('getAudioDuration', {'filePath': filePath});
      return ms;
    } on PlatformException catch (e) {
      print("Failed to get audio duration: '${e.message}'.");
      return 0;
    }
  }

  Future<void> playNativeAudio(String path) async {
    try {
      await _channel.invokeMethod('playNativeAudio', {
        'path': path,
      });
    } on PlatformException catch (e) {
      print("Failed to play native audio: '${e.message}'.");
    }
  }
}
