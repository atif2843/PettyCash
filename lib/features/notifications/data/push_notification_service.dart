import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:pettycash/firebase_options.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class PushNotificationService {
  PushNotificationService._();

  static final PushNotificationService instance = PushNotificationService._();

  static const _channel = AndroidNotificationChannel(
    'mizan_updates',
    'Mizan updates',
    description: 'Request, expense, and cash notifications.',
    importance: Importance.max,
  );
  final FlutterLocalNotificationsPlugin _localNotifications =
      FlutterLocalNotificationsPlugin();
  StreamSubscription<RemoteMessage>? _foregroundSubscription;
  StreamSubscription<String>? _tokenRefreshSubscription;
  String? _tokenRefreshUserId;

  Future<void> initialize() async {
    if (defaultTargetPlatform != TargetPlatform.android) return;
    if (Firebase.apps.isEmpty) {
      await Firebase.initializeApp(
        options: DefaultFirebaseOptions.currentPlatform,
      );
    }

    await _localNotifications.initialize(
      const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      ),
    );
    final androidNotifications = _localNotifications
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    await androidNotifications?.createNotificationChannel(_channel);

    _foregroundSubscription ??= FirebaseMessaging.onMessage.listen(
      _showForegroundNotification,
      onError: (Object error, StackTrace stackTrace) {
        debugPrint('[Notifications] Foreground message failed: $error');
      },
    );
  }

  Future<void> enable({
    required String organizationId,
    required String userId,
  }) async {
    if (defaultTargetPlatform != TargetPlatform.android) {
      throw StateError(
        'Push notifications are currently available on Android.',
      );
    }

    try {
      await initialize();
      final messaging = FirebaseMessaging.instance;
      final permission = await messaging.requestPermission(
        alert: true,
        badge: true,
        sound: true,
        provisional: false,
      );
      if (permission.authorizationStatus != AuthorizationStatus.authorized) {
        if (permission.authorizationStatus ==
            AuthorizationStatus.deniedPermanently) {
          throw StateError(
            'Notifications are blocked for Mizan. Allow them in Android Settings > Apps > Mizan > Notifications, then try again.',
          );
        }
        throw StateError(
          'Notification permission was not granted. You can enable it later in Android settings.',
        );
      }

      // FCM HTTP v1 sends to registration tokens; onRegistered emits an FID.
      // ignore: deprecated_member_use
      final token = await messaging.getToken();
      if (token == null || token.isEmpty) {
        throw StateError(
          'Android did not provide a push token. Check Firebase configuration and try again.',
        );
      }

      await _saveToken(token);
      await Supabase.instance.client.from('notification_preferences').upsert({
        'organization_id': organizationId,
        'user_id': userId,
        'push_enabled': true,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      }, onConflict: 'organization_id,user_id');

      if (_tokenRefreshUserId != userId) {
        await _tokenRefreshSubscription?.cancel();
        _tokenRefreshUserId = userId;
        // ignore: deprecated_member_use
        _tokenRefreshSubscription = messaging.onTokenRefresh.listen(
          (newToken) async {
            try {
              if (Supabase.instance.client.auth.currentUser?.id != userId) {
                return;
              }
              await _saveToken(newToken);
            } catch (error, stackTrace) {
              debugPrint(
                '[Notifications] Could not update push token: $error\n$stackTrace',
              );
            }
          },
          onError: (Object error, StackTrace stackTrace) {
            debugPrint('[Notifications] Push token refresh failed: $error');
          },
        );
      }
    } on FirebaseException catch (error, stackTrace) {
      debugPrint(
        '[Notifications] Firebase push setup is unavailable: $error\n$stackTrace',
      );
      throw StateError(
        'Android push is not configured for this app yet. In-app notifications remain available.',
      );
    }
  }

  Future<void> disable({
    required String organizationId,
    required String userId,
  }) async {
    await Supabase.instance.client.from('notification_preferences').upsert({
      'organization_id': organizationId,
      'user_id': userId,
      'push_enabled': false,
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    }, onConflict: 'organization_id,user_id');
  }

  Future<void> _saveToken(String token) async {
    await Supabase.instance.client.rpc(
      'register_notification_device',
      params: {'p_token': token, 'p_platform': 'android'},
    );
  }

  Future<void> _showForegroundNotification(RemoteMessage message) async {
    final notification = message.notification;
    if (notification == null) return;

    try {
      await _localNotifications.show(
        message.messageId?.hashCode ??
            DateTime.now().millisecondsSinceEpoch.remainder(100000),
        notification.title ?? 'Mizan update',
        notification.body ?? '',
        const NotificationDetails(
          android: AndroidNotificationDetails(
            'mizan_updates',
            'Mizan updates',
            channelDescription: 'Request, expense, and cash notifications.',
            importance: Importance.max,
            priority: Priority.high,
            icon: '@mipmap/ic_launcher',
          ),
        ),
        payload: message.data['notificationId']?.toString(),
      );
    } catch (error, stackTrace) {
      debugPrint(
        '[Notifications] Could not show foreground notification: $error\n$stackTrace',
      );
    }
  }
}
