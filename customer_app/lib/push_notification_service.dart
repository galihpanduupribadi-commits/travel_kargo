import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'chat_notifier.dart';

@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  try {
    if (Firebase.apps.isEmpty) {
      await Firebase.initializeApp();
    }
    debugPrint('[FCM Background] ${message.notification?.title}: ${message.notification?.body}');
  } catch (e) {
    debugPrint('[FCM Background] Skip init: $e');
  }
}

/// Mengelola Push Notification via Firebase Cloud Messaging (FCM).
/// Aman dijalankan meskipun google-services.json belum dipasang (tidak crash).
class PushNotificationService {
  PushNotificationService._();
  static final PushNotificationService instance = PushNotificationService._();

  static const String _appRole = 'customer';
  bool _initialized = false;
  String? _currentToken;

  Future<void> init() async {
    if (_initialized || kIsWeb) return;
    try {
      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp();
      }
      FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);

      final messaging = FirebaseMessaging.instance;
      await messaging.requestPermission(
        alert: true,
        badge: true,
        sound: true,
      );

      _currentToken = await messaging.getToken();
      await _syncTokenToSupabase(_currentToken);

      messaging.onTokenRefresh.listen((newToken) {
        _currentToken = newToken;
        _syncTokenToSupabase(newToken);
      });

      Supabase.instance.client.auth.onAuthStateChange.listen((data) {
        if (data.session?.user != null && _currentToken != null) {
          _syncTokenToSupabase(_currentToken);
        }
      });

      FirebaseMessaging.onMessage.listen((RemoteMessage message) {
        final title = message.notification?.title ?? 'Laju';
        final body = message.notification?.body ?? '';
        if (body.isEmpty) return;
        final messenger = ChatNotifier.instance.scaffoldMessengerKey.currentState;
        messenger?.showSnackBar(
          SnackBar(
            behavior: SnackBarBehavior.floating,
            content: Text('$title — $body'),
          ),
        );
      });

      _initialized = true;
      debugPrint('[FCM Customer] Aktif. Token siap disinkronkan.');
    } catch (e) {
      debugPrint('[FCM Customer] Belum aktif (tambahkan google-services.json dari Firebase Console): $e');
    }
  }

  Future<void> _syncTokenToSupabase(String? token) async {
    final user = Supabase.instance.client.auth.currentUser;
    if (user == null || token == null || token.trim().isEmpty) return;
    try {
      await Supabase.instance.client.from('user_device_tokens').upsert(
        {
          'user_id': user.id,
          'fcm_token': token.trim(),
          'app_role': _appRole,
          'platform': defaultTargetPlatform.name,
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        },
        onConflict: 'user_id,fcm_token',
      );
    } catch (e) {
      debugPrint('[FCM Customer] Gagal simpan token ke Supabase: $e');
    }
  }

  Future<void> sendPushToUser({
    required String recipientUserId,
    required String title,
    required String body,
    Map<String, dynamic>? data,
  }) async {
    try {
      await Supabase.instance.client.functions.invoke(
        'send-push',
        body: {
          'recipient_user_id': recipientUserId,
          'title': title,
          'body': body,
          'data': data ?? <String, dynamic>{},
        },
      );
    } catch (e) {
      debugPrint('[FCM Customer] Skip push dispatch: $e');
    }
  }
}
