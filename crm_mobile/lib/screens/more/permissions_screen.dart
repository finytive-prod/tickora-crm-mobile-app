import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:crm_mobile/core/theme/app_colors.dart';

class _PermissionItem {
  final String key;
  final String title;
  final String subtitle;
  final IconData icon;

  const _PermissionItem({
    required this.key,
    required this.title,
    required this.subtitle,
    required this.icon,
  });
}

const List<_PermissionItem> _kMobilePermissions = [
  _PermissionItem(
    key: 'phone',
    title: 'Phone & Calls',
    subtitle: 'Make direct calls and detect incoming or outgoing calls',
    icon: Icons.phone_outlined,
  ),
  _PermissionItem(
    key: 'callLog',
    title: 'Call Logs',
    subtitle: 'Sync recent call history and duration with leads',
    icon: Icons.history_outlined,
  ),
  _PermissionItem(
    key: 'storage',
    title: 'Call Recordings & Storage',
    subtitle: 'Access recorded call audio files on your device',
    icon: Icons.graphic_eq_outlined,
  ),
  _PermissionItem(
    key: 'overlay',
    title: 'Display Over Other Apps',
    subtitle: 'Show floating caller card during active calls',
    icon: Icons.layers_outlined,
  ),
  _PermissionItem(
    key: 'notifications',
    title: 'Notifications',
    subtitle: 'Receive lead, follow-up, and alert notifications',
    icon: Icons.notifications_outlined,
  ),
  _PermissionItem(
    key: 'microphone',
    title: 'Microphone',
    subtitle: 'Record audio notes and voice recordings',
    icon: Icons.mic_none_outlined,
  ),
  _PermissionItem(
    key: 'contacts',
    title: 'Contacts',
    subtitle: 'Match saved device contacts during calls',
    icon: Icons.contacts_outlined,
  ),
  _PermissionItem(
    key: 'callScreening',
    title: 'Caller ID & Call Screening',
    subtitle: 'Identify incoming numbers on Android 10+',
    icon: Icons.shield_outlined,
  ),
];

/// Displays mobile permission status grouped by pending and enabled,
/// allowing the user to grant permissions directly via switches.
class PermissionsScreen extends StatefulWidget {
  final MethodChannel? channel;

  const PermissionsScreen({super.key, this.channel});

  @override
  State<PermissionsScreen> createState() => _PermissionsScreenState();
}

class _PermissionsScreenState extends State<PermissionsScreen>
    with WidgetsBindingObserver {
  static const MethodChannel _defaultChannel = MethodChannel(
    'com.example.crm_mobile/call_recording',
  );

  MethodChannel get _channel => widget.channel ?? _defaultChannel;

  Map<String, bool> _statuses = {};
  bool _isLoading = true;
  String? _busyKey;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadPermissions();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _loadPermissions(showLoader: false);
    }
  }

  Future<void> _loadPermissions({bool showLoader = true}) async {
    if (showLoader && mounted) {
      setState(() => _isLoading = true);
    }
    final next = <String, bool>{};
    try {
      final raw = await _channel
          .invokeMapMethod<dynamic, dynamic>('getAppPermissionsStatus')
          .timeout(const Duration(seconds: 3));
      if (raw != null) {
        raw.forEach((k, v) {
          if (k != null) next[k.toString()] = v == true;
        });
      }
    } catch (_) {}
    if (mounted) {
      setState(() {
        _statuses = next;
        _isLoading = false;
      });
    }
  }

  Future<void> _onToggle(_PermissionItem item, bool turnOn) async {
    if (_busyKey != null) return;
    setState(() => _busyKey = item.key);
    try {
      await _channel.invokeMethod(
        turnOn ? 'requestAppPermission' : 'openPermissionSettings',
        {'key': item.key},
      );
      await _loadPermissions(showLoader: false);
    } on MissingPluginException {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Please do a full app restart/rebuild to activate native permission controls.',
            ),
          ),
        );
      }
    } catch (_) {
    } finally {
      if (mounted) {
        setState(() => _busyKey = null);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final pending = _kMobilePermissions
        .where((p) => _statuses[p.key] != true)
        .toList();
    final enabled = _kMobilePermissions
        .where((p) => _statuses[p.key] == true)
        .toList();

    return Scaffold(
      backgroundColor: AppColors.secondary,
      appBar: AppBar(
        title: const Text(
          'Permissions',
          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
        ),
        backgroundColor: Colors.white,
        foregroundColor: AppColors.textPrimary,
        elevation: 0,
        actions: [
          IconButton(
            tooltip: 'Open app settings',
            icon: const Icon(
              Icons.settings_outlined,
              color: AppColors.primary,
            ),
            onPressed: () async {
              try {
                await _channel.invokeMethod('openPermissionSettings', {
                  'key': 'app',
                });
              } catch (_) {}
            },
          ),
          IconButton(
            tooltip: 'Refresh permissions',
            icon: const Icon(Icons.refresh_rounded, color: AppColors.primary),
            onPressed: () => _loadPermissions(),
          ),
        ],
      ),
      body: _isLoading
          ? const Center(
              child: CircularProgressIndicator(color: AppColors.primary),
            )
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                _buildSummaryCard(enabled.length, pending.length),
                if (pending.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  _buildSectionHeader(
                    'Need to Enable (${pending.length})',
                    const Color(0xFFD97706),
                  ),
                  const SizedBox(height: 8),
                  ...pending.map((item) => _buildPermissionTile(item, false)),
                ],
                if (enabled.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  _buildSectionHeader(
                    'Enabled (${enabled.length})',
                    const Color(0xFF16A34A),
                  ),
                  const SizedBox(height: 8),
                  ...enabled.map((item) => _buildPermissionTile(item, true)),
                ],
              ],
            ),
    );
  }

  Widget _buildSummaryCard(int enabledCount, int pendingCount) {
    final allGranted = pendingCount == 0;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Row(
        children: [
          Icon(
            allGranted ? Icons.verified_user_rounded : Icons.security_outlined,
            color: allGranted ? const Color(0xFF16A34A) : AppColors.primary,
            size: 26,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '$enabledCount of ${_kMobilePermissions.length} Permissions Enabled',
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 15,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  allGranted
                      ? 'All required mobile permissions are active.'
                      : 'Turn on the toggles below to grant permissions on your phone.',
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSectionHeader(String title, Color dotColor) {
    return Row(
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: dotColor, shape: BoxShape.circle),
        ),
        const SizedBox(width: 8),
        Text(
          title,
          style: const TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w700,
            color: AppColors.textPrimary,
          ),
        ),
      ],
    );
  }

  Widget _buildPermissionTile(_PermissionItem item, bool isGranted) {
    final isBusy = _busyKey == item.key;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        onTap: isBusy ? null : () => _onToggle(item, !isGranted),
        leading: CircleAvatar(
          backgroundColor: isGranted
              ? const Color(0xFF16A34A).withValues(alpha: 0.1)
              : AppColors.primary.withValues(alpha: 0.08),
          child: Icon(
            item.icon,
            size: 20,
            color: isGranted ? const Color(0xFF16A34A) : AppColors.primary,
          ),
        ),
        title: Text(
          item.title,
          style: const TextStyle(
            fontWeight: FontWeight.w600,
            fontSize: 14.5,
            color: AppColors.textPrimary,
          ),
        ),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Text(
            item.subtitle,
            style: const TextStyle(
              fontSize: 12.5,
              color: AppColors.textSecondary,
            ),
          ),
        ),
        trailing: isBusy
            ? const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: AppColors.primary,
                ),
              )
            : Switch(
                value: isGranted,
                activeThumbColor: Colors.white,
                activeTrackColor: AppColors.primary,
                onChanged: (val) => _onToggle(item, val),
              ),
      ),
    );
  }
}
