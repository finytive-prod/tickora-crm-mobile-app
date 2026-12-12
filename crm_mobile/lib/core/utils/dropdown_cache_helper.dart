import 'dart:convert';
import 'package:crm_mobile/injection/injection.dart';
import 'package:crm_mobile/models/lead.dart';
import 'package:crm_mobile/models/staff_user.dart';
import 'package:shared_preferences/shared_preferences.dart';

class DropdownCacheHelper {
  DropdownCacheHelper._();

  static const String _sourcesPrefix = 'cached_lead_sources_';
  static const String _ownersPrefix = 'cached_staff_dropdown_';

  static String _orgKey(SharedPreferences prefs) {
    for (final key in const ['organizationId', 'tenantId', 'orgId']) {
      final val = prefs.getString(key)?.trim();
      if (val != null && val.isNotEmpty) return val;
    }
    return 'default';
  }

  static String? _ownersKey(SharedPreferences prefs) {
    final userId = prefs.getString('userId')?.trim();
    if (userId == null || userId.isEmpty) return null;
    return '$_ownersPrefix${_orgKey(prefs)}_$userId';
  }

  static List<LeadSource> loadCachedSources() {
    if (!sl.isRegistered<SharedPreferences>()) return const [];
    final prefs = sl<SharedPreferences>();
    final raw = prefs.getString('$_sourcesPrefix${_orgKey(prefs)}');
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return decoded
          .map(LeadSourceModel.fromJson)
          .where((s) => s.id.trim().isNotEmpty && s.name.trim().isNotEmpty)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  static Future<void> saveCachedSources(List<LeadSource> sources) async {
    if (!sl.isRegistered<SharedPreferences>() || sources.isEmpty) return;
    final prefs = sl<SharedPreferences>();
    final encoded = jsonEncode(
      sources
          .map((s) => {
                'id': s.id,
                'name': s.name,
                'category': s.category,
                'description': s.description,
                'active': s.active,
              })
          .toList(),
    );
    await prefs.setString('$_sourcesPrefix${_orgKey(prefs)}', encoded);
  }

  static List<StaffUser> loadCachedOwners() {
    if (!sl.isRegistered<SharedPreferences>()) return const [];
    final prefs = sl<SharedPreferences>();
    final key = _ownersKey(prefs);
    if (key == null) return const [];
    final raw = prefs.getString(key);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map>()
          .map((j) => StaffUser.fromJson(Map<String, dynamic>.from(j)))
          .where((u) => u.userId.isNotEmpty)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  static Future<void> saveCachedOwners(List<StaffUser> owners) async {
    if (!sl.isRegistered<SharedPreferences>()) return;
    final prefs = sl<SharedPreferences>();
    final key = _ownersKey(prefs);
    if (key == null) return;
    if (owners.isEmpty) {
      await prefs.remove(key);
      return;
    }
    final encoded = jsonEncode(
      owners
          .map((u) => {
                'userId': u.userId,
                'name': u.name,
                if (u.email != null) 'email': u.email,
                if (u.organizationId != null) 'organizationId': u.organizationId,
                if (u.userCode != null) 'userCode': u.userCode,
                if (u.role != null) 'role': u.role,
                if (u.isDefault != null) 'isDefault': u.isDefault,
              })
          .toList(),
    );
    await prefs.setString(key, encoded);
  }

  static Future<void> clear() async {
    if (!sl.isRegistered<SharedPreferences>()) return;
    final prefs = sl<SharedPreferences>();
    final keysToRemove = prefs
        .getKeys()
        .where((k) => k.startsWith(_sourcesPrefix) || k.startsWith(_ownersPrefix))
        .toList();
    for (final k in keysToRemove) {
      await prefs.remove(k);
    }
  }
}
