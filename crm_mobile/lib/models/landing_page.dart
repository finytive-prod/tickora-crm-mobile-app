import 'package:equatable/equatable.dart';

class LandingPage extends Equatable {
  final String id;
  final String title;
  final String slug;
  final String description;
  final bool isActive;
  final String ownerName;
  final String leadSource;
  final int submissionsCount;
  final String defaultStatus;
  final String publicUrl;
  final String? accentColorHex;

  const LandingPage({
    required this.id,
    required this.title,
    required this.slug,
    required this.description,
    required this.isActive,
    required this.ownerName,
    required this.leadSource,
    required this.submissionsCount,
    required this.defaultStatus,
    required this.publicUrl,
    this.accentColorHex,
  });

  String get slugPath {
    if (slug.isEmpty) return '';
    return slug.startsWith('/') ? slug : '/landing/$slug';
  }

  factory LandingPage.fromJson(Map<String, dynamic> json) {
    String? readString(List<String> keys) {
      for (final key in keys) {
        final value = json[key];
        if (value == null) continue;
        if (value is String && value.trim().isNotEmpty) {
          return value.trim();
        }
        if (value is Map<String, dynamic>) {
          final nested =
              value['name'] ?? value['fullName'] ?? value['label'] ?? value['title'];
          if (nested != null && nested.toString().trim().isNotEmpty) {
            return nested.toString().trim();
          }
        }
      }
      return null;
    }

    int readInt(List<String> keys) {
      for (final key in keys) {
        final value = json[key];
        if (value is int) return value;
        if (value is num) return value.toInt();
        if (value is String) {
          final parsed = int.tryParse(value.trim());
          if (parsed != null) return parsed;
        }
      }
      return 0;
    }

    bool readIsActive() {
      for (final key in ['isActive', 'active', 'enabled']) {
        final value = json[key];
        if (value is bool) return value;
        if (value is String) {
          final lower = value.toLowerCase().trim();
          if (lower == 'true' || lower == 'active') return true;
          if (lower == 'false' || lower == 'inactive') return false;
        }
      }
      final status = json['status']?.toString().toLowerCase().trim();
      if (status != null && status.isNotEmpty) {
        return status == 'active' || status == 'enabled' || status == 'published';
      }
      return true;
    }

    final rawSlug = readString(['slug', 'pageSlug', 'urlSlug']) ?? '';
    final cleanSlug = rawSlug
        .replaceFirst(RegExp(r'^/landing/'), '')
        .replaceFirst(RegExp(r'^/+'), '');

    return LandingPage(
      id: readString(['id', 'landingPageId', 'uuid']) ?? cleanSlug,
      title: readString(['title', 'name', 'heading', 'pageTitle']) ?? 'Untitled Page',
      slug: cleanSlug,
      description: readString(['description', 'subtitle', 'subTitle', 'summary']) ?? '',
      isActive: readIsActive(),
      ownerName: readString([
            'ownerName',
            'owner',
            'assignedToName',
            'assignedUserName',
            'assignedTo',
            'createdByName',
            'createdBy',
          ]) ??
          '-',
      leadSource: readString([
            'leadSourceName',
            'leadSource',
            'sourceName',
            'source',
          ]) ??
          '-',
      submissionsCount: readInt([
        'submissionCount',
        'submissionsCount',
        'submissions',
        'totalSubmissions',
        'leadCount',
      ]),
      defaultStatus: readString([
            'defaultStatusName',
            'defaultLeadStatusName',
            'defaultStatus',
            'leadStatusName',
            'initialStatus',
          ]) ??
          'Fresh (Auto)',
      publicUrl: readString(['publicUrl', 'url', 'shareUrl', 'link']) ?? '',
      accentColorHex: readString([
        'themeColor',
        'accentColor',
        'primaryColor',
        'brandColor',
        'color',
      ]),
    );
  }

  @override
  List<Object?> get props => [
        id,
        title,
        slug,
        description,
        isActive,
        ownerName,
        leadSource,
        submissionsCount,
        defaultStatus,
        publicUrl,
        accentColorHex,
      ];
}
