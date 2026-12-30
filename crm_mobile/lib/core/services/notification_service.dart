import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:crm_mobile/injection/injection.dart';
import 'package:crm_mobile/core/network/api_client.dart';
import 'package:crm_mobile/core/network/api_constants.dart';
import 'package:crm_mobile/core/utils/navigation_service.dart';
import 'package:crm_mobile/repositories/leads_repository.dart';

enum NotificationNavigationTarget { lead, followup, staff, other }

class AppNotification {
  final String id;
  final String title;
  final String body;
  final String type;
  final DateTime timestamp;
  bool isRead;
  final Map<String, dynamic>? data;

  AppNotification({
    required this.id,
    required this.title,
    required this.body,
    required this.type,
    required this.timestamp,
    this.isRead = false,
    this.data,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'body': body,
        'type': type,
        'timestamp': timestamp.toIso8601String(),
        'isRead': isRead,
        'data': data,
      };

  factory AppNotification.fromJson(Map<String, dynamic> json) {
    final id = json['id']?.toString() ??
        DateTime.now().millisecondsSinceEpoch.toString();
    final notificationType = (json['type'] ??
            json['notificationType'] ??
            json['referenceType'] ??
            'SYSTEM_ALERT')
        .toString()
        .trim();
    final rawTime = (json['timestamp'] ?? json['createdAt'])?.toString();
    final parsedTime =
        rawTime != null ? DateTime.tryParse(rawTime)?.toLocal() : null;

    Map<String, dynamic> decodeMap(dynamic raw) {
      if (raw is Map) return Map<String, dynamic>.from(raw);
      if (raw is String && raw.trim().startsWith('{')) {
        try {
          final decoded = jsonDecode(raw);
          if (decoded is Map) return Map<String, dynamic>.from(decoded);
        } catch (_) {}
      }
      return <String, dynamic>{};
    }

    final data = decodeMap(json['data']);
    for (final nestedKey in const ['payload', 'metadata', 'extra']) {
      final extra = decodeMap(json[nestedKey]);
      extra.forEach((k, v) => data.putIfAbsent(k, () => v));
    }

    final referenceId = json['referenceId']?.toString().trim();
    final referenceType = json['referenceType']?.toString().trim();

    if (json['id'] != null) {
      data.putIfAbsent('notificationId', () => id);
    }
    for (final passthroughKey in const [
      'notificationType',
      'entityType',
      'entityId',
      'targetId',
      'recordId',
      'objectId',
      'leadId',
      'lead_id',
      'followupId',
      'followUpId',
      'follow_up_id',
      'staffId',
      'staff_id',
      'memberId',
      'phone',
      'phoneNumber',
      'mobile',
      'action',
      'module',
      'screen',
      'url',
      'link',
      'route',
      'organizationId',
      'isRead',
      'createdAt',
    ]) {
      final v = json[passthroughKey];
      if (v != null && v.toString().trim().isNotEmpty && v.toString().trim() != 'null') {
        data.putIfAbsent(passthroughKey, () => v);
      }
    }
    if (referenceId != null && referenceId.isNotEmpty && referenceId != 'null') {
      data.putIfAbsent('referenceId', () => referenceId);
      if (referenceType != null &&
          referenceType.isNotEmpty &&
          referenceType != 'null') {
        data.putIfAbsent('referenceType', () => referenceType);
      }
      final refUpper = (referenceType ?? notificationType).toUpperCase();
      if (refUpper.contains('FOLLOWUP') ||
          refUpper.contains('FOLLOW_UP') ||
          refUpper.contains('REMINDER')) {
        data.putIfAbsent('followupId', () => referenceId);
      } else if (refUpper.contains('LEAD') || refUpper.isEmpty) {
        data.putIfAbsent('leadId', () => referenceId);
      }
    }
    if (notificationType.isNotEmpty) {
      data.putIfAbsent('type', () => notificationType);
    }

    return AppNotification(
      id: id,
      title: json['title']?.toString() ?? 'Notification',
      body: (json['body'] ?? json['message'] ?? '').toString(),
      type: notificationType.isNotEmpty ? notificationType : 'SYSTEM_ALERT',
      timestamp: parsedTime ?? DateTime.now(),
      isRead: json['isRead'] == true || json['read'] == true,
      data: data.isEmpty ? null : data,
    );
  }
}

class NotificationService extends ValueNotifier<List<AppNotification>> {
  NotificationService._() : super([]) {
    _loadNotifications();
  }

  static final NotificationService instance = NotificationService._();
  static const String _storageKey = 'tickora_notifications_cache_v1';
  static const String soundEnabledKey = 'notification_sound_enabled';

  final FlutterTts _tts = FlutterTts();
  bool _ttsInitialized = false;
  bool _soundEnabled = true;
  DateTime? _lastSelfLeadCreatedAt;
  String? _cachedUserId;
  int _fetchGeneration = 0;

  bool get isSoundEnabled => _soundEnabled;

  Future<bool> isNotificationSoundEnabled() async {
    try {
      final prefs = await _getPrefs();
      if (prefs == null) return _soundEnabled;
      // Reload when running outside the main DI isolate (e.g., FCM background handler)
      // so changes made in the UI isolate are reflected immediately.
      if (!sl.isRegistered<SharedPreferences>()) {
        await prefs.reload();
      }
      _soundEnabled = prefs.getBool(soundEnabledKey) ?? true;
    } catch (_) {}
    return _soundEnabled;
  }

  Future<void> setNotificationSoundEnabled(bool enabled) async {
    _soundEnabled = enabled;
    try {
      final prefs = await _getPrefs();
      await prefs?.setBool(soundEnabledKey, enabled);
    } catch (_) {}
    if (!enabled) {
      try {
        await _tts.stop();
      } catch (_) {}
    }
  }

  bool get isRecentSelfLeadCreated =>
      _lastSelfLeadCreatedAt != null &&
      DateTime.now().difference(_lastSelfLeadCreatedAt!).inMinutes < 3;

  void recordSelfLeadCreated() {
    _lastSelfLeadCreatedAt = DateTime.now();
  }

  static bool isSelfAddLeadNotification({
    required String title,
    required String body,
    Map<String, dynamic>? data,
  }) {
    final lowerTitle = title.toLowerCase();
    final lowerBody = body.toLowerCase();
    final type = data?['type']?.toString().toLowerCase() ?? '';
    final action = data?['action']?.toString().toLowerCase() ?? '';
    final fullText = '$lowerTitle $lowerBody $type $action';

    // Admin assignments, reminders, followups, calls, tasks MUST play sound
    if (fullText.contains('assign') ||
        fullText.contains('reminder') ||
        fullText.contains('followup') ||
        fullText.contains('follow-up') ||
        fullText.contains('call') ||
        fullText.contains('task')) {
      return false;
    }

    // Explicit self-lead creation keywords
    final hasSelfKeyword = fullText.contains('self') && fullText.contains('lead');
    final hasLeadCreatedKeyword = fullText.contains('lead created') ||
        fullText.contains('lead added') ||
        fullText.contains('created lead') ||
        fullText.contains('create lead') ||
        fullText.contains('new lead created') ||
        fullText.contains('new lead added') ||
        fullText.contains('lead registration') ||
        fullText.contains('lead_created') ||
        fullText.contains('lead_create') ||
        fullText.contains('lead_add') ||
        fullText.contains('self_lead') ||
        fullText.contains('self_add');

    if (hasSelfKeyword || hasLeadCreatedKeyword) {
      return true;
    }

    // Lead created recently in this app (within 3 minutes)
    if (instance.isRecentSelfLeadCreated && fullText.contains('lead')) {
      return true;
    }

    // Created by the currently logged-in user
    if (instance._cachedUserId != null && instance._cachedUserId!.isNotEmpty) {
      final createdBy = data?['createdBy']?.toString() ?? data?['creatorId']?.toString();
      if (createdBy != null && createdBy == instance._cachedUserId && fullText.contains('lead')) {
        return true;
      }
    }

    return false;
  }

  static bool isFollowUpNotification({
    String? type,
    String? title,
    String? body,
    Map<String, dynamic>? data,
  }) {
    final t = '${type ?? ''} ${data?['type'] ?? ''} ${data?['category'] ?? ''} ${data?['action'] ?? ''} ${data?['entityType'] ?? ''} ${data?['entity_type'] ?? ''}'.toLowerCase();
    if (t.contains('followup') || t.contains('follow_up') || t.contains('follow-up') || t.contains('reminder')) {
      return true;
    }
    if (data != null && (data['followupId'] != null || data['followUpId'] != null || data['follow_up_id'] != null)) {
      return true;
    }
    final text = '${title ?? ''} ${body ?? ''}'.toLowerCase();
    return text.contains('follow up') || text.contains('followup') || text.contains('follow-up') || text.contains('reminder');
  }

  static String? extractLeadId(Map<String, dynamic>? data, {String? title, String? body}) {
    if (data != null && data.isNotEmpty) {
      // 1. Direct lead keys
      for (final key in [
        'leadId',
        'lead_id',
        'leadID',
        'leadIdToUpload',
        'leadUuid',
        'lead_uuid',
      ]) {
        final val = data[key]?.toString().trim();
        if (val != null && val.isNotEmpty && val != 'null') {
          return val;
        }
      }

      // 2. Nested objects
      if (data['lead'] != null) {
        if (data['lead'] is Map) {
          final m = data['lead'] as Map;
          final val = (m['id'] ?? m['leadId'] ?? m['lead_id'])?.toString().trim();
          if (val != null && val.isNotEmpty && val != 'null') return val;
        } else if (data['lead'] is String) {
          final val = data['lead'].toString().trim();
          if (val.isNotEmpty && val != 'null') return val;
        }
      }

      // 3. Nested data / payload object
      for (final containerKey in const ['data', 'payload', 'metadata', 'extra']) {
        final rawContainer = data[containerKey];
        Map? nestedMap;
        if (rawContainer is Map) {
          nestedMap = rawContainer;
        } else if (rawContainer is String && rawContainer.trim().startsWith('{')) {
          try {
            final decoded = jsonDecode(rawContainer);
            if (decoded is Map) nestedMap = decoded;
          } catch (_) {}
        }
        if (nestedMap != null) {
          final typedNested = Map<String, dynamic>.from(nestedMap);
          final nestedLead = extractLeadId(typedNested);
          if (nestedLead != null) return nestedLead;
        }
      }

      // 3b. Route / link containing /leads/<id>
      for (final pathKey in const ['route', 'url', 'link']) {
        final pathVal = data[pathKey]?.toString().trim();
        if (pathVal != null && pathVal.isNotEmpty) {
          final match = RegExp(r'/leads?/([A-Za-z0-9\-_]+)').firstMatch(pathVal);
          if (match != null) return match.group(1);
        }
      }

      // 4. Entity / Generic keys
      final notifId = data['notificationId']?.toString().trim();
      for (final key in [
        'referenceId',
        'refId',
        'entityId',
        'entity_id',
        'targetId',
        'recordId',
        'objectId',
        'id',
      ]) {
        final val = data[key]?.toString().trim();
        if (val != null && val.isNotEmpty && val != 'null') {
          if (key == 'id' && notifId != null && val == notifId) {
            continue;
          }
          return val;
        }
      }
    }

    return null;
  }

  static Future<String?> resolveLeadId(
    Map<String, dynamic>? data, {
    String? id,
    String? title,
    String? body,
  }) async {
    // 1. Direct extraction
    final directId = extractLeadId(data, title: title, body: body);
    if (directId != null && directId.isNotEmpty) {
      return directId;
    }

    // 2. Direct ID parameter (skip if `id` is a notification record UUID)
    final cleanId = id?.trim();
    final isNotificationRecordWrapper = data != null &&
        (_hasNotificationEnvelope(data) ||
            (cleanId != null && data['id']?.toString().trim() == cleanId));
    if (!isNotificationRecordWrapper &&
        cleanId != null &&
        cleanId.isNotEmpty &&
        cleanId != 'null') {
      return cleanId;
    }

    // 3. Candidate IDs against backend endpoints
    final candidateIds = <String>[];
    if (data != null) {
      for (final k in ['followupId', 'followUpId', 'follow_up_id', 'entityId', 'entity_id', 'id']) {
        final val = data[k]?.toString().trim();
        if (val != null && val.isNotEmpty && val != 'null' && !candidateIds.contains(val)) {
          candidateIds.add(val);
        }
      }
    }

    if (candidateIds.isNotEmpty && sl.isRegistered<ApiClient>()) {
      final apiClient = sl<ApiClient>();
      final baseUrl = ApiUrl.leadService;

      for (final cid in candidateIds) {
        // Try follow-up lookup
        try {
          final res = await apiClient.get('$baseUrl/leads/followups/$cid');
          final rBody = res.data;
          if (rBody != null && rBody['data'] != null) {
            final fData = rBody['data'] is Map ? rBody['data'] as Map : null;
            final realLeadId = (fData?['leadId'] ?? fData?['lead']?['id'])?.toString().trim();
            if (realLeadId != null && realLeadId.isNotEmpty) {
              return realLeadId;
            }
          }
        } catch (_) {}

        // Try direct lead verification
        try {
          final res = await apiClient.get('$baseUrl/leads/$cid');
          final rBody = res.data;
          if (rBody != null && (rBody['success'] == true || res.statusCode == 200) && rBody['data'] != null) {
            return cid;
          }
        } catch (_) {}
      }
    }

    // 4. Try phone search if present in data, title, or body
    if (sl.isRegistered<LeadsRepository>()) {
      final phone = data?['phone']?.toString().trim() ??
          data?['phoneNumber']?.toString().trim() ??
          data?['mobile']?.toString().trim();
      if (phone != null && phone.isNotEmpty) {
        try {
          final searchRes = await sl<LeadsRepository>().searchLeadByNumber(phone);
          final leadId = searchRes.fold((_) => null, (r) => r.leadId);
          if (leadId != null && leadId.isNotEmpty) return leadId;
        } catch (_) {}
      }

      final text = '${title ?? ''} ${body ?? ''}';
      final phoneMatch = RegExp(r'(?:\+91|0)?[6-9]\d{9}').firstMatch(text);
      if (phoneMatch != null) {
        try {
          final searchRes = await sl<LeadsRepository>().searchLeadByNumber(phoneMatch.group(0)!);
          final leadId = searchRes.fold((_) => null, (r) => r.leadId);
          if (leadId != null && leadId.isNotEmpty) return leadId;
        } catch (_) {}
      }

      // 4b. Search lead by leadNumber or quoted/named lead inside title/body
      final queries = _extractLeadSearchQueries(title: title, body: body);
      for (final query in queries) {
        try {
          final res = await sl<LeadsRepository>().searchLeads(query, page: 0, size: 5);
          final matchedId = res.fold<String?>((_) => null, (leads) {
            if (leads.isEmpty) return null;
            final qLower = query.toLowerCase();
            for (final l in leads) {
              final fullName = '${l.firstName} ${l.lastName}'.trim().toLowerCase();
              if (l.leadNumber.trim().toLowerCase() == qLower ||
                  fullName == qLower ||
                  l.firstName.trim().toLowerCase() == qLower) {
                return l.id;
              }
            }
            return leads.first.id;
          });
          if (matchedId != null && matchedId.isNotEmpty) return matchedId;
        } catch (_) {}
      }
    }

    // 5. Fallback candidate ID so user is never stranded
    if (candidateIds.isNotEmpty) {
      return candidateIds.first;
    }

    return null;
  }

  static List<String> _extractLeadSearchQueries({String? title, String? body}) {
    final queries = <String>[];
    void addQuery(String? raw) {
      final clean = raw?.trim();
      if (clean != null && clean.length >= 2 && !queries.contains(clean)) {
        queries.add(clean);
      }
    }

    final text = '${title ?? ''} ${body ?? ''}'.trim();
    if (text.isEmpty) return queries;

    final leadNumMatch = RegExp(r'\bLD\d+\b', caseSensitive: false).firstMatch(text);
    if (leadNumMatch != null) {
      addQuery(leadNumMatch.group(0));
    }

    for (final pattern in [
      RegExp(r"'([^']{2,60})'"),
      RegExp(r'"([^"]{2,60})"'),
    ]) {
      for (final match in pattern.allMatches(text)) {
        final quoted = match.group(1)?.trim();
        if (quoted != null && quoted.isNotEmpty) {
          addQuery(quoted);
          final beforeParen = quoted.split('(').first.trim();
          addQuery(beforeParen);
        }
      }
    }

    final afterLeadMatch = RegExp(
      r'\blead(?:\s+for|\s*[:\-])?\s+([A-Za-z][A-Za-z0-9\s\.]{1,40})',
      caseSensitive: false,
    ).firstMatch(body ?? title ?? '');
    if (afterLeadMatch != null) {
      final candidate = afterLeadMatch
          .group(1)
          ?.split(RegExp(r'\s+(?:has been|was|is|assigned|created|updated|on|at)\b', caseSensitive: false))
          .first
          .trim();
      addQuery(candidate);
    }

    return queries;
  }

  static bool _hasNotificationEnvelope(Map<String, dynamic>? data) {
    if (data == null) return false;
    final idVal = data['id']?.toString().trim();
    final notifId = data['notificationId']?.toString().trim();
    return data.containsKey('organizationId') ||
        data.containsKey('isRead') ||
        data.containsKey('createdAt') ||
        (notifId != null && notifId.isNotEmpty && (idVal == null || idVal == notifId));
  }

  static List<String> _collectTypeSignals(String? type, Map<String, dynamic>? data) {
    final signals = <String>[];
    void addSignal(dynamic raw) {
      final s = raw?.toString().trim();
      if (s != null && s.isNotEmpty && s.toLowerCase() != 'null') {
        signals.add(s.toUpperCase());
      }
    }

    addSignal(type);
    if (data != null) {
      for (final key in const [
        'notificationType',
        'referenceType',
        'entityType',
        'type',
        'category',
        'module',
        'screen',
        'eventType',
        'event',
        'action',
      ]) {
        addSignal(data[key]);
      }
    }
    return signals;
  }

  static String? _firstIdFromKeys(
    Map<String, dynamic>? data,
    List<String> keys, {
    List<String> nestedContainers = const [],
  }) {
    if (data == null) return null;
    for (final key in keys) {
      final val = data[key]?.toString().trim();
      if (val != null && val.isNotEmpty && val.toLowerCase() != 'null') {
        return val;
      }
    }
    for (final container in nestedContainers) {
      final nested = data[container];
      if (nested is Map) {
        final nestedId = nested['id']?.toString().trim();
        if (nestedId != null &&
            nestedId.isNotEmpty &&
            nestedId.toLowerCase() != 'null') {
          return nestedId;
        }
      }
    }
    return null;
  }

  static NotificationNavigationTarget classifyNotification({
    String? type,
    String? title,
    String? body,
    Map<String, dynamic>? data,
  }) {
    final signals = _collectTypeSignals(type, data);
    final hasFollowSignal = signals.any((s) => s.contains('FOLLOW'));
    final hasLeadSignal = signals.any((s) => s.contains('LEAD'));
    final hasStaffSignal = signals.any(
      (s) =>
          s.contains('STAFF') ||
          s.contains('EMPLOYEE') ||
          s.contains('TEAM_MEMBER') ||
          s == 'USER' ||
          s == 'USER_CREATED' ||
          s == 'USER_UPDATED',
    );

    if (hasFollowSignal) return NotificationNavigationTarget.followup;
    if (hasStaffSignal && !hasLeadSignal) return NotificationNavigationTarget.staff;
    if (hasLeadSignal) return NotificationNavigationTarget.lead;

    if (_firstIdFromKeys(
          data,
          const ['followupId', 'followUpId', 'follow_up_id'],
          nestedContainers: const ['followup', 'followUp'],
        ) !=
        null) {
      return NotificationNavigationTarget.followup;
    }
    if (_firstIdFromKeys(
          data,
          const ['staffId', 'staff_id', 'memberId', 'member_id'],
          nestedContainers: const ['staff', 'member'],
        ) !=
        null) {
      return NotificationNavigationTarget.staff;
    }
    if (_firstIdFromKeys(
          data,
          const ['leadId', 'lead_id', 'leadUuid', 'lead_uuid'],
          nestedContainers: const ['lead', 'leadDetails'],
        ) !=
        null) {
      return NotificationNavigationTarget.lead;
    }

    final lowerTitle = (title ?? '').toLowerCase();
    final lowerBody = (body ?? '').toLowerCase();
    final combined = '$lowerTitle $lowerBody';

    if (combined.contains('follow-up') ||
        combined.contains('followup') ||
        combined.contains('follow up')) {
      return NotificationNavigationTarget.followup;
    }

    final hasLeadTitle =
        lowerTitle.contains('lead') || lowerTitle.contains('quick invite');
    if (hasLeadTitle) {
      return NotificationNavigationTarget.lead;
    }

    const staffPhrases = [
      'create staff',
      'created staff',
      'staff created',
      'new staff',
      'update staff',
      'updated staff',
      'staff updated',
      'staff member',
      'staff activated',
      'staff deactivated',
      'staff profile',
      'staff role',
      'staff target',
      'user created',
      'user updated',
    ];
    if (lowerTitle.contains('staff') ||
        staffPhrases.any((phrase) => combined.contains(phrase))) {
      return NotificationNavigationTarget.staff;
    }

    final leadWordPattern = RegExp(r'\bleads?\b');
    if (leadWordPattern.hasMatch(lowerBody) ||
        RegExp(r'(?:\+91|0)?[6-9]\d{9}').hasMatch(combined)) {
      return NotificationNavigationTarget.lead;
    }

    if (_firstIdFromKeys(
          data,
          const ['phone', 'phoneNumber', 'mobile'],
        ) !=
        null) {
      return NotificationNavigationTarget.lead;
    }

    return NotificationNavigationTarget.other;
  }

  static String? extractStaffId(Map<String, dynamic>? data, {String? id}) {
    final explicitStaffId = _firstIdFromKeys(
      data,
      const [
        'staffId',
        'staff_id',
        'memberId',
        'member_id',
        'targetUserId',
        'target_user_id',
        'createdUserId',
        'updatedUserId',
      ],
      nestedContainers: const ['staff', 'member'],
    );
    if (explicitStaffId != null) return explicitStaffId;

    final refType = (data?['referenceType'] ?? data?['entityType'])
        ?.toString()
        .toUpperCase();
    final allowReference =
        refType == null || (!refType.contains('LEAD') && !refType.contains('FOLLOW'));
    if (allowReference) {
      final refId = _firstIdFromKeys(data, const ['referenceId', 'entityId']);
      if (refId != null) return refId;
    }

    if (!_hasNotificationEnvelope(data)) {
      final nonEnvelopeId =
          _firstIdFromKeys(data, const ['userId', 'id']) ?? id?.trim();
      if (nonEnvelopeId != null &&
          nonEnvelopeId.isNotEmpty &&
          nonEnvelopeId.toLowerCase() != 'null') {
        return nonEnvelopeId;
      }
    }
    return null;
  }

  static String? _extractFollowUpId(Map<String, dynamic>? data, {String? id}) {
    final explicitFollowUpId = _firstIdFromKeys(
      data,
      const ['followupId', 'followUpId', 'follow_up_id'],
      nestedContainers: const ['followup', 'followUp'],
    );
    if (explicitFollowUpId != null) return explicitFollowUpId;

    final refType = (data?['referenceType'] ?? data?['entityType'])
        ?.toString()
        .toUpperCase();
    if (refType == null || !refType.contains('STAFF')) {
      final refId = _firstIdFromKeys(data, const ['referenceId', 'entityId']);
      if (refId != null) return refId;
    }

    if (!_hasNotificationEnvelope(data)) {
      final fallback = _firstIdFromKeys(data, const ['id']) ?? id?.trim();
      if (fallback != null &&
          fallback.isNotEmpty &&
          fallback.toLowerCase() != 'null') {
        return fallback;
      }
    }
    return null;
  }

  static Future<String?> _resolveLeadIdFromFollowUpId(String followupId) async {
    if (!sl.isRegistered<ApiClient>()) return null;
    try {
      final res = await sl<ApiClient>()
          .get('${ApiUrl.leadService}/leads/followups/$followupId');
      final body = res.data;
      if (body is! Map) return null;
      final dataNode = body['data'];
      if (dataNode is Map) {
        final direct = _firstIdFromKeys(
          Map<String, dynamic>.from(dataNode),
          const ['leadId', 'lead_id'],
          nestedContainers: const ['lead', 'leadDetails'],
        );
        if (direct != null) return direct;

        for (final listKey in const ['followups', 'content']) {
          final list = dataNode[listKey];
          if (list is List && list.isNotEmpty && list.first is Map) {
            final itemLeadId = list.first['leadId']?.toString().trim();
            if (itemLeadId != null &&
                itemLeadId.isNotEmpty &&
                itemLeadId.toLowerCase() != 'null') {
              return itemLeadId;
            }
          }
        }
      }
    } catch (_) {}
    return null;
  }

  static Future<void> handleNotificationNavigation({
    String? id,
    String? type,
    String? title,
    String? body,
    Map<String, dynamic>? data,
    bool openNotificationsIfOther = false,
  }) async {
    final target = classifyNotification(
      type: type,
      title: title,
      body: body,
      data: data,
    );
    debugPrint(
      '[NotificationNav] target=$target id=$id type=$type title=$title dataKeys=${data?.keys.toList()}',
    );

    if (target == NotificationNavigationTarget.staff) {
      final staffId = extractStaffId(data, id: id);
      final staffName = data?['staffName']?.toString() ??
          data?['fullName']?.toString() ??
          data?['memberName']?.toString();
      if (staffId != null && staffId.isNotEmpty) {
        NavigationService.navigateToStaffDetails(staffId, staffName: staffName);
      } else {
        NavigationService.navigateToStaffList();
      }
      return;
    }

    if (target == NotificationNavigationTarget.followup) {
      final explicitLeadId = _firstIdFromKeys(
        data,
        const ['leadId', 'lead_id', 'leadUuid', 'lead_uuid'],
        nestedContainers: const ['lead', 'leadDetails'],
      );
      if (explicitLeadId != null) {
        NavigationService.navigateToLeadFollowUpDetails(explicitLeadId);
        return;
      }

      final refType = (data?['referenceType'] ?? data?['entityType'])
          ?.toString()
          .toUpperCase();
      final followupOrRefId = _extractFollowUpId(data, id: id);
      if (followupOrRefId != null && followupOrRefId.isNotEmpty) {
        if (refType != null && refType.contains('LEAD')) {
          NavigationService.navigateToLeadFollowUpDetails(followupOrRefId);
          return;
        }
        final resolvedLeadId =
            await _resolveLeadIdFromFollowUpId(followupOrRefId);
        NavigationService.navigateToLeadFollowUpDetails(
          (resolvedLeadId != null && resolvedLeadId.isNotEmpty)
              ? resolvedLeadId
              : followupOrRefId,
        );
        return;
      }

      final safeData = _withoutEnvelopeId(data);
      final searchedLeadId =
          await resolveLeadId(safeData, title: title, body: body);
      if (searchedLeadId != null && searchedLeadId.isNotEmpty) {
        NavigationService.navigateToLeadFollowUpDetails(searchedLeadId);
      } else {
        NavigationService.navigateToFollowUps();
      }
      return;
    }

    if (target == NotificationNavigationTarget.lead) {
      final explicitLeadId = _firstIdFromKeys(
        data,
        const ['leadId', 'lead_id', 'leadUuid', 'lead_uuid'],
        nestedContainers: const ['lead', 'leadDetails'],
      );
      if (explicitLeadId != null) {
        NavigationService.navigateToLeadDetails(explicitLeadId);
        return;
      }

      final refType = (data?['referenceType'] ?? data?['entityType'])
          ?.toString()
          .toUpperCase();
      if (refType == null ||
          (!refType.contains('STAFF') && !refType.contains('FOLLOW'))) {
        final refId = _firstIdFromKeys(data, const ['referenceId', 'entityId']);
        if (refId != null) {
          NavigationService.navigateToLeadDetails(refId);
          return;
        }
      }

      final isEnvelope = _hasNotificationEnvelope(data);
      final targetLeadId = await resolveLeadId(
        isEnvelope ? _withoutEnvelopeId(data) : data,
        id: isEnvelope ? null : id,
        title: title,
        body: body,
      );
      if (targetLeadId != null && targetLeadId.isNotEmpty) {
        NavigationService.navigateToLeadDetails(targetLeadId);
      }
      return;
    }

    if (openNotificationsIfOther) {
      NavigationService.navigateToNotifications();
    }
  }

  static Map<String, dynamic>? _withoutEnvelopeId(Map<String, dynamic>? data) {
    if (data == null) return null;
    final copy = Map<String, dynamic>.from(data);
    if (_hasNotificationEnvelope(copy)) {
      copy.remove('id');
      copy.remove('notificationId');
    }
    return copy;
  }

  static String _resolveStoredType(
    String? type, {
    String? title,
    String? body,
    Map<String, dynamic>? data,
  }) {
    switch (classifyNotification(type: type, title: title, body: body, data: data)) {
      case NotificationNavigationTarget.followup:
        return 'FOLLOWUP';
      case NotificationNavigationTarget.staff:
        return 'STAFF';
      case NotificationNavigationTarget.lead:
        return 'LEAD';
      case NotificationNavigationTarget.other:
        final explicit = type?.trim();
        if (explicit != null && explicit.isNotEmpty) return explicit;
        final fromData = data?['notificationType']?.toString().trim() ??
            data?['referenceType']?.toString().trim() ??
            data?['type']?.toString().trim();
        if (fromData != null && fromData.isNotEmpty && fromData != 'null') {
          return fromData;
        }
        return 'SYSTEM_ALERT';
    }
  }


  int get unreadCount => value.where((n) => !n.isRead).length;

  Future<void> _initTts() async {
    if (_ttsInitialized) return;
    try {
      await _tts.setLanguage("en-US");
      await _tts.setSpeechRate(0.38);
      await _tts.setVolume(1.0);
      await _tts.setPitch(1.0);
      await _tts.awaitSpeakCompletion(true);
      try {
        await _tts.setIosAudioCategory(
          IosTextToSpeechAudioCategory.playback,
          [
            IosTextToSpeechAudioCategoryOptions.duckOthers,
            IosTextToSpeechAudioCategoryOptions.mixWithOthers,
            IosTextToSpeechAudioCategoryOptions.defaultToSpeaker,
          ],
        );
      } catch (_) {}
      _ttsInitialized = true;
    } catch (e) {
      debugPrint("TTS Init Error: $e");
    }
  }

  Future<void> speakNotificationTitle(String title) async {
    try {
      if (title.trim().isEmpty) return;
      final soundOn = await isNotificationSoundEnabled();
      if (!soundOn) return;
      await _initTts();
      await _tts.stop();
      await _tts.setSpeechRate(0.38);
      final cleanTitle = title.replaceAll(RegExp(r'[^\w\s\d,.-]'), '').trim();
      final textToSpeak = cleanTitle.isNotEmpty ? cleanTitle : title;
      await _tts.speak(textToSpeak);
    } catch (e) {
      debugPrint("TTS Speak Error: $e");
    }
  }

  Future<SharedPreferences?> _getPrefs() async {
    try {
      if (sl.isRegistered<SharedPreferences>()) {
        return sl<SharedPreferences>();
      }
      return await SharedPreferences.getInstance();
    } catch (_) {
      try {
        return await SharedPreferences.getInstance();
      } catch (_) {
        return null;
      }
    }
  }

  static List<dynamic>? _firstList(Map<dynamic, dynamic> map, List<String> keys) {
    for (final key in keys) {
      final candidate = map[key];
      if (candidate is List) return candidate;
    }
    return null;
  }

  static bool _inferHasMore(
    Map<dynamic, dynamic> meta,
    int itemCount,
    int page,
    int size,
  ) {
    if (meta['last'] is bool) return !(meta['last'] as bool);
    if (meta['hasNext'] is bool) return meta['hasNext'] as bool;
    if (meta['hasMore'] is bool) return meta['hasMore'] as bool;
    if (meta['totalPages'] is int) return (page + 1) < (meta['totalPages'] as int);
    return itemCount >= size;
  }

  Future<bool> fetchNotifications({
    int page = 0,
    int size = 20,
    bool append = false,
  }) async {
    final gen = ++_fetchGeneration;
    if (!sl.isRegistered<ApiClient>()) {
      await _loadNotifications();
      return false;
    }

    final response = await sl<ApiClient>().get(
      '${ApiUrl.notificationService}/notifications',
      queryParameters: {'page': page, 'size': size},
    );

    dynamic body = response.data;
    if (body is String) {
      final trimmed = body.trim();
      if (trimmed.isNotEmpty) {
        body = jsonDecode(trimmed);
      }
    }

    List<dynamic>? rawList;
    bool hasMore = false;

    if (body is List) {
      rawList = body;
      hasMore = rawList.length >= size;
    } else if (body is Map) {
      final dataNode = body['data'];
      if (dataNode is List) {
        rawList = dataNode;
        hasMore = _inferHasMore(body, rawList.length, page, size);
      } else if (dataNode is Map) {
        rawList = _firstList(
          dataNode,
          const ['content', 'notifications', 'items', 'records', 'list'],
        );
        hasMore = rawList != null &&
            _inferHasMore(
              {...body, ...dataNode},
              rawList.length,
              page,
              size,
            );
      } else {
        rawList = _firstList(
          body,
          const ['content', 'notifications', 'items', 'records', 'list'],
        );
        hasMore = rawList != null && _inferHasMore(body, rawList.length, page, size);
      }

      if (body['success'] == false && rawList == null) {
        throw Exception(
          body['message']?.toString() ?? 'Failed to load notifications',
        );
      }
    }

    final fetched = <AppNotification>[];
    final seenIds = <String>{};
    for (final item in rawList ?? const <dynamic>[]) {
      if (item is! Map) continue;
      final parsed = AppNotification.fromJson(Map<String, dynamic>.from(item));
      if (seenIds.add(parsed.id)) {
        fetched.add(parsed);
      }
    }

    if (gen != _fetchGeneration) return hasMore;

    if (append) {
      final existingIds = value.map((n) => n.id).toSet();
      value = [...value, ...fetched.where((n) => !existingIds.contains(n.id))];
    } else {
      value = fetched;
    }
    await _saveNotifications();
    return hasMore;
  }

  Future<void> refresh() async {
    await fetchNotifications(page: 0, size: 20);
  }

  Future<void> _loadNotifications() async {
    final startGen = _fetchGeneration;
    try {
      final prefs = await _getPrefs();
      if (prefs == null) return;
      _cachedUserId ??= prefs.getString('userId');
      _soundEnabled = prefs.getBool(soundEnabledKey) ?? true;
      final rawJson = prefs.getString(_storageKey);
      if (rawJson != null &&
          rawJson.isNotEmpty &&
          startGen == _fetchGeneration &&
          value.isEmpty) {
        final List<dynamic> decoded = jsonDecode(rawJson);
        value = decoded.map((item) => AppNotification.fromJson(item as Map<String, dynamic>)).toList();
      }
    } catch (_) {}
  }

  Future<void> _saveNotifications() async {
    try {
      final prefs = await _getPrefs();
      if (prefs == null) return;
      final encoded = jsonEncode(value.map((n) => n.toJson()).toList());
      await prefs.setString(_storageKey, encoded);
    } catch (_) {}
  }

  void addNotification({
    required String title,
    required String body,
    String? type,
    Map<String, dynamic>? data,
    bool speakTitle = false,
  }) {
    addNotificationAsync(
      title: title,
      body: body,
      type: type,
      data: data,
      speakTitle: speakTitle,
    );
  }

  Future<void> addNotificationAsync({
    required String title,
    required String body,
    String? type,
    Map<String, dynamic>? data,
    bool speakTitle = false,
  }) async {
    _fetchGeneration++;
    final notificationId = data?['notificationId']?.toString() ??
        data?['id']?.toString() ??
        DateTime.now().millisecondsSinceEpoch.toString();

    // Avoid duplicate adding by notificationId
    final existingIndex = value.indexWhere((n) => n.id == notificationId);
    if (existingIndex != -1) return;

    final newNotification = AppNotification(
      id: notificationId,
      title: title,
      body: body,
      type: _resolveStoredType(type, title: title, body: body, data: data),
      timestamp: DateTime.now(),
      isRead: false,
      data: data,
    );

    value = [newNotification, ...value];
    await _saveNotifications();

    final isSelfLead = isSelfAddLeadNotification(title: title, body: body, data: data);
    final soundOn = await isNotificationSoundEnabled();
    if (soundOn && speakTitle && !isSelfLead) {
      await speakNotificationTitle(title);
    }
  }

  void markAsRead(String id) {
    bool updated = false;
    final newList = value.map((n) {
      if (n.id == id && !n.isRead) {
        updated = true;
        return AppNotification(
          id: n.id,
          title: n.title,
          body: n.body,
          type: n.type,
          timestamp: n.timestamp,
          isRead: true,
          data: n.data,
        );
      }
      return n;
    }).toList();

    if (updated) {
      _fetchGeneration++;
      value = newList;
      _saveNotifications();
    }
  }

  void markAllAsRead() {
    _fetchGeneration++;
    value = value
        .map((n) => AppNotification(
              id: n.id,
              title: n.title,
              body: n.body,
              type: n.type,
              timestamp: n.timestamp,
              isRead: true,
              data: n.data,
            ))
        .toList();
    _saveNotifications();
  }

  void clearAll() {
    _fetchGeneration++;
    value = [];
    _saveNotifications();
  }
}
