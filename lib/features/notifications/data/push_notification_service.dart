import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:pettycash/firebase_options.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class PushNotificationService {
  PushNotificationService._();

  static final PushNotificationService instance = PushNotificationService._();

  StreamSubscription<String>? _tokenRefreshSubscription;
  String? _tokenRefreshUserId;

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
      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp(
          options: DefaultFirebaseOptions.currentPlatform,
        );
      }
      final messaging = FirebaseMessaging.instance;
      final permission = await messaging.requestPermission(
        alert: true,
        badge: true,
        sound: true,
        provisional: false,
      );
      if (permission.authorizationStatus != AuthorizationStatus.authorized) {
        throw StateError(
          'Notification permission was not granted. You can enable it later in Android settings.',
        );
      }

      final registration = messaging.onRegistered.first;
      await messaging.register();
      final token = await registration.timeout(const Duration(seconds: 30));
      if (token.isEmpty) {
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
        _tokenRefreshSubscription = messaging.onRegistered.listen(
          (newToken) async {
            try {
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
}
