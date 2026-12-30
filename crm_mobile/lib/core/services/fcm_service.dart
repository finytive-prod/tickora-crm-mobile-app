import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:crm_mobile/core/network/api_constants.dart';
import 'package:crm_mobile/core/services/notification_service.dart';
import 'package:crm_mobile/core/services/secure_token_storage.dart';
import 'package:crm_mobile/injection/injection.dart';
import 'package:logger/logger.dart';

/// Top-level background message handler.
/// Must be a top-level function (not a class method) for Firebase Messaging.
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    final notification = message.notification;
    final data = FcmService.normalizeFcmData(message.data);

    final rawTitle = FcmService.extractTitle(notification, data);
    final body = FcmService.extractBody(notification, data);

    if (rawTitle.isEmpty && body.isEmpty) {
      debugPrint(
        'FCM background: skipping empty/silent message '
        '(id=${message.messageId}, dataKeys=${data.keys.toList()})',
      );
      return;
    }

    final displayTitle = rawTitle.isNotEmpty ? rawTitle : 'Tickora CRM';
    final isSelfAdd = NotificationService.isSelfAddLeadNotification(
      title: displayTitle,
      body: body,
      data: data,
    );
    final soundEnabled =
        await NotificationService.instance.isNotificationSoundEnabled();

    await NotificationService.instance.addNotificationAsync(
      title: displayTitle,
      body: body,
      type: data['type']?.toString() ??
          data['notificationType']?.toString() ??
          data['referenceType']?.toString(),
      data: data,
      speakTitle: soundEnabled && !isSelfAdd && rawTitle.isNotEmpty,
    );
  } catch (e) {
    debugPrint('Error handling background FCM message: $e');
  }
}

/// Singleton service that manages Firebase Cloud Messaging (FCM).
class FcmService {
  FcmService._();
  static final FcmService instance = FcmService._();

  final FirebaseMessaging _messaging = FirebaseMessaging.instance;
  final FlutterLocalNotificationsPlugin _localNotifications =
      FlutterLocalNotificationsPlugin();

  bool _isInitialized = false;
  bool _listenersAttached = false;
  bool _isLoggingOut = false;
  Future<void>? _initFuture;
  Future<void>? _tokenRegistrationFuture;
  String? _lastAttemptedToken;

  /// The Android notification channel used for foreground notifications.
  static const AndroidNotificationChannel _channel = AndroidNotificationChannel(
    'tickora_crm_notifications',
    'Tickora CRM Notifications',
    description: 'Notifications from Tickora CRM',
    importance: Importance.max,
    showBadge: true,
    playSound: true,
  );

  /// Notification channel used when the user disables notification sound.
  /// Preserves banner importance and vibration while muting only the sound.
  static const AndroidNotificationChannel _noSoundChannel = AndroidNotificationChannel(
    'tickora_crm_notifications_no_sound',
    'Tickora CRM Notifications (No Sound)',
    description: 'Notifications from Tickora CRM without sound',
    importance: Importance.max,
    showBadge: true,
    playSound: false,
    enableVibration: true,
  );

  /// Silent notification channel for self-created actions (no sound or vibration).
  static const AndroidNotificationChannel _silentChannel = AndroidNotificationChannel(
    'tickora_crm_notifications_silent',
    'Tickora CRM Silent Notifications',
    description: 'Silent notifications from Tickora CRM',
    importance: Importance.low,
    showBadge: true,
    playSound: false,
    enableVibration: false,
  );

  /// Initialize the FCM service. Call this on app startup or user authentication.
  Future<void> initialize() {
    if (_initFuture != null) return _initFuture!;
    _initFuture = _initializeInternal().whenComplete(() {
      _initFuture = null;
    });
    return _initFuture!;
  }

  Future<void> _initializeInternal() async {
    _isLoggingOut = false;
    if (!_isInitialized) {
      await _setupLocalNotifications();
      if (!_listenersAttached) {
        _listenForTokenRefresh();
        _listenForForegroundMessages();
        _handleNotificationTaps();
        _listenersAttached = true;
      }
      _isInitialized = true;
      await _requestPermission();
    }
    // Register token in the background so slow/unreachable probe endpoints
    // never block LoginBloc's timeout or delay FCM tap handlers.
    _getTokenAndRegister();
  }

  // ---------------------------------------------------------------------------
  // Permission
  // ---------------------------------------------------------------------------

  Future<void> _requestPermission() async {
    try {
      final settings = await _messaging.requestPermission(
        alert: true,
        announcement: false,
        badge: true,
        carPlay: false,
        criticalAlert: false,
        provisional: false,
        sound: true,
      );

      // Explicitly set foreground notification presentation options
      final soundEnabled = await NotificationService.instance.isNotificationSoundEnabled();
      await updateSoundPresentation(soundEnabled);

      if (sl.isRegistered<Logger>()) {
        sl<Logger>().i('FCM permission status: ${settings.authorizationStatus}');
      }
    } catch (e) {
      debugPrint('Error requesting FCM permissions: $e');
    }
  }

  // ---------------------------------------------------------------------------
  // Token management
  // ---------------------------------------------------------------------------

  Future<void> _getTokenAndRegister() async {
    try {
      final token = await _messaging.getToken();
      if (token != null && token.isNotEmpty) {
        await _sendTokenToBackend(token);
      }
    } catch (e) {
      debugPrint('Error fetching FCM token: $e');
    }
  }

  void _listenForTokenRefresh() {
    _messaging.onTokenRefresh.listen((newToken) {
      _sendTokenToBackend(newToken);
    });
  }

  /// Sends the FCM device token to backend endpoints.
  Future<void> _sendTokenToBackend(String token) {
    if (_isLoggingOut) {
      return Future.value();
    }
    final trimmed = token.trim();
    if (trimmed.isEmpty || trimmed == _lastAttemptedToken) {
      return Future.value();
    }
    if (sl.isRegistered<SharedPreferences>()) {
      final authToken = sl<SharedPreferences>().getString('token');
      if (authToken == null || authToken.isEmpty) {
        return Future.value();
      }
    }
    if (_tokenRegistrationFuture != null) {
      return _tokenRegistrationFuture!;
    }
    _lastAttemptedToken = trimmed;
    _tokenRegistrationFuture = _performTokenSend(trimmed).whenComplete(() {
      _tokenRegistrationFuture = null;
    });
    return _tokenRegistrationFuture!;
  }

  Future<void> _performTokenSend(String token) async {
    final logger = sl.isRegistered<Logger>() ? sl<Logger>() : null;
    logger?.i('FCM Token generated: $token');

    try {
      final candidateUrls = <String>[
        '${ApiUrl.notificationService}/fcm/register',
        '${ApiUrl.notificationService}/fcm/token',
        '${ApiUrl.notificationService}/fcm/device-token',
        '${ApiUrl.notificationService}/device-token',
        '${ApiUrl.notificationService}/register',
        '${ApiUrl.identityService}/users/device-token',
        '${ApiUrl.identityService}/users/fcm-token',
        '${ApiUrl.identityService}/auth/device-token',
        '${ApiUrl.leadService}/device-token',
      ];

      String? authToken;
      if (sl.isRegistered<SecureTokenStorage>()) {
        authToken = await sl<SecureTokenStorage>().getAccessToken();
      }
      authToken ??= sl.isRegistered<SharedPreferences>()
          ? sl<SharedPreferences>().getString('token')
          : null;

      if (authToken == null || authToken.isEmpty) {
        logger?.d('FCM: No auth token available to register FCM device token yet.');
        return;
      }

      // Use a standalone Dio client so background probe candidate 401s
      // NEVER trigger AuthInterceptor session expiration or log the user out.
      final backgroundDio = Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 6),
          receiveTimeout: const Duration(seconds: 6),
          headers: {
            'Authorization': 'Bearer $authToken',
            'Content-Type': 'application/json',
          },
          validateStatus: (status) => true,
        ),
      );

      bool success = false;

      final payload = {
        'token': token,
        'fcmToken': token,
        'deviceToken': token,
        'deviceType': 'android',
        'platform': 'ANDROID',
      };

      for (final url in candidateUrls) {
        if (_isLoggingOut) return;
        if (sl.isRegistered<SharedPreferences>()) {
          final current = sl<SharedPreferences>().getString('token');
          if (current == null || current.isEmpty) return;
        }
        try {
          final res = await backgroundDio.post(
            url,
            data: payload,
          );
          if (res.statusCode == 200 ||
              res.statusCode == 201 ||
              (res.data is Map && res.data['success'] == true)) {
            logger?.i('FCM token registered successfully via $url');
            success = true;
            break;
          }
        } catch (err) {
          logger?.d('Endpoint candidate $url failed: $err');
        }
      }

      if (!success) {
        logger?.w('Device token endpoint candidates completed. Token stored locally.');
      }
    } catch (e) {
      logger?.w('FCM token registration warning: $e');
    }
  }

  // ---------------------------------------------------------------------------
  // Local notifications setup (for foreground display)
  // ---------------------------------------------------------------------------

  Future<void> _setupLocalNotifications() async {
    final androidPlugin = _localNotifications
        .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>();

    await androidPlugin?.createNotificationChannel(_channel);
    await androidPlugin?.createNotificationChannel(_noSoundChannel);
    await androidPlugin?.createNotificationChannel(_silentChannel);

    // Request Android 13+ runtime notification permissions
    await androidPlugin?.requestNotificationsPermission();

    const androidSettings =
        AndroidInitializationSettings('@mipmap/launcher_icon');

    const initSettings = InitializationSettings(android: androidSettings);

    await _localNotifications.initialize(
      initSettings,
      onDidReceiveNotificationResponse: _onNotificationTapped,
    );

    final launchDetails = await _localNotifications.getNotificationAppLaunchDetails();
    if (launchDetails != null && launchDetails.didNotificationLaunchApp && launchDetails.notificationResponse != null) {
      _onNotificationTapped(launchDetails.notificationResponse!);
    }
  }

  // ---------------------------------------------------------------------------
  // Foreground message handling
  // ---------------------------------------------------------------------------

  static String _firstNonEmpty(Iterable<dynamic> candidates) {
    for (final candidate in candidates) {
      final value = candidate?.toString().trim() ?? '';
      if (value.isNotEmpty && value.toLowerCase() != 'null') {
        return value;
      }
    }
    return '';
  }

  static String extractTitle(
    RemoteNotification? notification,
    Map<String, dynamic> data,
  ) {
    return _firstNonEmpty([
      notification?.title,
      data['title'],
      data['notificationTitle'],
      data['name'],
      data['subject'],
      data['header'],
    ]);
  }

  static String extractBody(
    RemoteNotification? notification,
    Map<String, dynamic> data,
  ) {
    return _firstNonEmpty([
      notification?.body,
      data['body'],
      data['message'],
      data['content'],
      data['description'],
      data['text'],
    ]);
  }

  static Map<String, dynamic> normalizeFcmData(Map<String, dynamic> rawData) {
    final payloadData = Map<String, dynamic>.from(rawData);
    for (final nestedKey in const ['data', 'payload', 'metadata', 'extra']) {
      final rawNested = payloadData[nestedKey];
      if (rawNested is String && rawNested.trim().startsWith('{')) {
        try {
          final decoded = jsonDecode(rawNested);
          if (decoded is Map) {
            decoded.forEach((k, v) {
              payloadData.putIfAbsent(k.toString(), () => v);
            });
          }
        } catch (_) {}
      } else if (rawNested is Map) {
        rawNested.forEach((k, v) {
          payloadData.putIfAbsent(k.toString(), () => v);
        });
      }
    }
    return payloadData;
  }

  Map<String, dynamic> _normalizeFcmData(Map<String, dynamic> rawData) =>
      normalizeFcmData(rawData);

  void _listenForForegroundMessages() {
    FirebaseMessaging.onMessage.listen((RemoteMessage message) async {
      final notification = message.notification;
      final data = normalizeFcmData(message.data);

      final rawTitle = extractTitle(notification, data);
      final body = extractBody(notification, data);

      if (rawTitle.isEmpty && body.isEmpty) {
        debugPrint(
          'FCM foreground: skipping empty/silent message '
          '(id=${message.messageId}, dataKeys=${data.keys.toList()})',
        );
        return;
      }

      final displayTitle = rawTitle.isNotEmpty ? rawTitle : 'Tickora CRM';
      final isSelfAdd = NotificationService.isSelfAddLeadNotification(
        title: displayTitle,
        body: body,
        data: data,
      );
      final soundEnabled =
          await NotificationService.instance.isNotificationSoundEnabled();
      final shouldPlaySound = soundEnabled && !isSelfAdd;

      NotificationService.instance.addNotification(
        title: displayTitle,
        body: body,
        type: data['type']?.toString() ??
            data['notificationType']?.toString() ??
            data['referenceType']?.toString(),
        data: data,
        speakTitle: shouldPlaySound && rawTitle.isNotEmpty,
      );

      final rawId = message.messageId?.hashCode ??
          DateTime.now().millisecondsSinceEpoch;
      final notificationId = rawId.abs() & 0x7fffffff;

      final channel = isSelfAdd
          ? _silentChannel
          : (soundEnabled ? _channel : _noSoundChannel);

      final payloadData = Map<String, dynamic>.from(data);
      payloadData['title'] = displayTitle;
      payloadData['body'] = body;

      try {
        _localNotifications.show(
          notificationId,
          displayTitle,
          body,
          NotificationDetails(
            android: AndroidNotificationDetails(
              channel.id,
              channel.name,
              channelDescription: channel.description,
              importance: isSelfAdd ? Importance.low : Importance.max,
              priority: isSelfAdd ? Priority.low : Priority.high,
              icon: '@mipmap/launcher_icon',
              styleInformation: BigTextStyleInformation(body),
              playSound: shouldPlaySound,
              enableVibration: !isSelfAdd,
            ),
          ),
          payload: jsonEncode(payloadData),
        );
      } catch (e) {
        debugPrint('Local notification show warning: $e');
      }
    });
  }

  /// Updates foreground notification sound presentation (primarily for iOS).
  Future<void> updateSoundPresentation(bool soundEnabled) async {
    try {
      await _messaging.setForegroundNotificationPresentationOptions(
        alert: true,
        badge: true,
        sound: soundEnabled,
      );
    } catch (e) {
      debugPrint('Error updating notification sound presentation: $e');
    }
  }

  // ---------------------------------------------------------------------------
  // Notification tap handling
  // ---------------------------------------------------------------------------

  void _handleNotificationTaps() {
    FirebaseMessaging.onMessageOpenedApp.listen(_onMessageOpenedApp);

    _messaging.getInitialMessage().then((message) {
      if (message != null) {
        _onMessageOpenedApp(message);
      }
    });
  }

  void _onMessageOpenedApp(RemoteMessage message) {
    final notification = message.notification;
    final data = _normalizeFcmData(message.data);

    final title = notification?.title ??
        data['title']?.toString() ??
        data['name']?.toString() ??
        data['subject']?.toString() ??
        'Notification';

    final body = notification?.body ??
        data['body']?.toString() ??
        data['message']?.toString() ??
        data['content']?.toString() ??
        '';

    if (title.isNotEmpty || body.isNotEmpty) {
      NotificationService.instance.addNotification(
        title: title,
        body: body,
        type: data['type']?.toString() ??
            data['notificationType']?.toString() ??
            data['referenceType']?.toString(),
        data: data,
      );
    }

    _handleLeadNavigation(
      data,
      title: title,
      body: body,
      openNotificationsIfOther: true,
    );
  }

  /// Called when a user taps on a foreground local notification banner.
  void _onNotificationTapped(NotificationResponse response) {
    final logger = sl.isRegistered<Logger>() ? sl<Logger>() : null;
    logger?.i('Local notification tapped — payload: ${response.payload}');

    if (response.payload != null && response.payload!.isNotEmpty) {
      try {
        final decoded = jsonDecode(response.payload!);
        if (decoded is! Map) return;
        final data = _normalizeFcmData(Map<String, dynamic>.from(decoded));
        final title = data['title']?.toString() ?? 'Notification';
        final body = data['body']?.toString() ?? data['message']?.toString() ?? '';
        final type = data['type']?.toString() ??
            data['notificationType']?.toString() ??
            data['referenceType']?.toString();
        NotificationService.instance.addNotification(
          title: title,
          body: body,
          type: type,
          data: data,
        );
        _handleLeadNavigation(
          data,
          title: title,
          body: body,
          openNotificationsIfOther: true,
        );
      } catch (e) {
        logger?.w('Error parsing notification payload: $e');
      }
    }
  }

  Future<void> _handleLeadNavigation(
    Map<String, dynamic>? data, {
    String? title,
    String? body,
    bool openNotificationsIfOther = false,
  }) async {
    final resolvedType = data?['type']?.toString() ??
        data?['notificationType']?.toString() ??
        data?['referenceType']?.toString() ??
        data?['entityType']?.toString();
    await NotificationService.handleNotificationNavigation(
      id: data?['id']?.toString(),
      type: resolvedType,
      title: title,
      body: body,
      data: data,
      openNotificationsIfOther: openNotificationsIfOther,
    );
  }

  // ---------------------------------------------------------------------------
  // Cleanup
  // ---------------------------------------------------------------------------

  /// Returns the current FCM device token if available.
  Future<String?> getToken() async {
    try {
      return await _messaging.getToken();
    } catch (e) {
      debugPrint('Error getting FCM token: $e');
      return null;
    }
  }

  /// Deletes the FCM token. Call this on logout to stop receiving
  /// notifications for the logged-out user.
  Future<void> deleteToken() async {
    _isLoggingOut = true;
    try {
      await _messaging.deleteToken();
    } catch (_) {}
    _isInitialized = false;
    _lastAttemptedToken = null;
    final logger = sl.isRegistered<Logger>() ? sl<Logger>() : null;
    logger?.i('FCM token deleted (user logged out)');
  }
}
