import 'dart:async';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'app_theme.dart';
import 'order_chat_screen.dart';

class ChatNotifier {
  ChatNotifier._();
  static final ChatNotifier instance = ChatNotifier._();

  final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();
  final GlobalKey<ScaffoldMessengerState> scaffoldMessengerKey =
      GlobalKey<ScaffoldMessengerState>();

  final ValueNotifier<Map<String, int>> unreadByBooking =
      ValueNotifier<Map<String, int>>({});

  RealtimeChannel? _channel;
  StreamSubscription<AuthState>? _authSub;
  String? _activeBookingId;
  bool _initialized = false;

  int get totalUnread =>
      unreadByBooking.value.values.fold<int>(0, (sum, n) => sum + n);

  int unreadFor(String bookingId) => unreadByBooking.value[bookingId] ?? 0;

  void init() {
    if (_initialized) return;
    _initialized = true;

    final supabase = Supabase.instance.client;
    if (supabase.auth.currentUser != null) {
      _subscribe();
    }

    _authSub = supabase.auth.onAuthStateChange.listen((data) {
      if (data.session?.user != null) {
        _subscribe();
      } else {
        _unsubscribe();
        unreadByBooking.value = {};
      }
    });
  }

  void enterChat(String bookingId) {
    _activeBookingId = bookingId;
    if (unreadByBooking.value.containsKey(bookingId)) {
      final next = Map<String, int>.from(unreadByBooking.value);
      next.remove(bookingId);
      unreadByBooking.value = next;
    }
  }

  void leaveChat(String bookingId) {
    if (_activeBookingId == bookingId) {
      _activeBookingId = null;
    }
  }

  void _subscribe() {
    final supabase = Supabase.instance.client;
    final uid = supabase.auth.currentUser?.id;
    if (uid == null) return;

    _unsubscribe();
    _channel = supabase
        .channel('customer-chat-notif-$uid')
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'order_messages',
          callback: (payload) => _handleIncoming(payload.newRecord),
        )
        .subscribe();
  }

  void _unsubscribe() {
    if (_channel != null) {
      Supabase.instance.client.removeChannel(_channel!);
      _channel = null;
    }
  }

  void _handleIncoming(Map<String, dynamic> record) {
    final myId = Supabase.instance.client.auth.currentUser?.id;
    final senderId = record['sender_id']?.toString();
    final bookingId = record['booking_id']?.toString() ?? '';
    final message = (record['message'] ?? '').toString().trim();

    if (myId == null || bookingId.isEmpty || senderId == myId) return;
    if (_activeBookingId == bookingId) return;

    final next = Map<String, int>.from(unreadByBooking.value);
    next[bookingId] = (next[bookingId] ?? 0) + 1;
    unreadByBooking.value = next;

    final shortId = bookingId.length > 8 ? bookingId.substring(0, 8) : bookingId;
    final preview =
        message.length > 60 ? '${message.substring(0, 60)}...' : message;

    final messenger = scaffoldMessengerKey.currentState;
    if (messenger != null) {
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          backgroundColor: AppColors.goGreenDeep,
          duration: const Duration(seconds: 5),
          content: Row(
            children: [
              const Icon(Icons.chat_bubble, color: Colors.white, size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Pesan baru dari Sopir (Order #$shortId)',
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                      ),
                    ),
                    if (preview.isNotEmpty)
                      Text(
                        preview,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12),
                      ),
                  ],
                ),
              ),
            ],
          ),
          action: SnackBarAction(
            label: 'Buka',
            textColor: AppColors.goGreenGlow,
            onPressed: () {
              navigatorKey.currentState?.push(
                MaterialPageRoute(
                  builder: (_) => OrderChatScreen(
                    bookingId: bookingId,
                    peerName: 'Sopir Travel',
                    isOrderActive: true,
                  ),
                ),
              );
            },
          ),
        ),
      );
    }
  }

  void dispose() {
    _unsubscribe();
    _authSub?.cancel();
    _initialized = false;
  }
}
