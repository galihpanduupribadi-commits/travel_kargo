import 'dart:async';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
// ignore: depend_on_referenced_packages
import 'package:url_launcher/url_launcher.dart';
import 'app_theme.dart';
import 'chat_notifier.dart';
import 'format_utils.dart';

class OrderChatScreen extends StatefulWidget {
  final String bookingId;
  final String peerName;
  final String? peerPhone;
  final bool isOrderActive;

  const OrderChatScreen({
    super.key,
    required this.bookingId,
    required this.peerName,
    this.peerPhone,
    this.isOrderActive = true,
  });

  @override
  State<OrderChatScreen> createState() => _OrderChatScreenState();
}

class _OrderChatScreenState extends State<OrderChatScreen> {
  final _supabase = Supabase.instance.client;
  final _msgCtrl = TextEditingController();
  final _scrollCtrl = ScrollController();

  StreamSubscription<List<Map<String, dynamic>>>? _streamSub;
  List<Map<String, dynamic>> _messages = [];
  bool _loading = true;
  bool _sending = false;
  String? _errorMsg;

  @override
  void initState() {
    super.initState();
    ChatNotifier.instance.enterChat(widget.bookingId);
    _loadMessages();
    _subscribeMessages();
  }

  void _subscribeMessages() {
    _streamSub?.cancel();
    _streamSub = _supabase
        .from('order_messages')
        .stream(primaryKey: ['id'])
        .eq('booking_id', widget.bookingId)
        .order('created_at', ascending: true)
        .listen(
          (rows) {
            if (!mounted) return;
            setState(() {
              _messages = rows;
              _loading = false;
              _errorMsg = null;
            });
            _scrollToBottom();
          },
          onError: (e) {
            debugPrint('CHAT_STREAM_ERR: $e');
          },
        );
  }

  Future<void> _loadMessages() async {
    try {
      final rows = await _supabase
          .from('order_messages')
          .select()
          .eq('booking_id', widget.bookingId)
          .order('created_at', ascending: true);
      final list = (rows as List<dynamic>)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      if (!mounted) return;
      setState(() {
        _messages = list;
        _loading = false;
        _errorMsg = null;
      });
      _scrollToBottom();
    } catch (e) {
      debugPrint('CHAT_LOAD_ERR: $e');
      if (!mounted) return;
      setState(() {
        _loading = false;
        _errorMsg = e.toString();
      });
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollCtrl.hasClients) {
        _scrollCtrl.jumpTo(_scrollCtrl.position.maxScrollExtent);
      }
    });
  }

  @override
  void dispose() {
    ChatNotifier.instance.leaveChat(widget.bookingId);
    _streamSub?.cancel();
    _msgCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  Future<void> _sendMessage() async {
    if (!widget.isOrderActive) return;
    final text = _msgCtrl.text.trim();
    final uid = _supabase.auth.currentUser?.id;
    if (text.isEmpty || uid == null) return;

    setState(() => _sending = true);
    try {
      await _supabase.from('order_messages').insert({
        'booking_id': widget.bookingId,
        'sender_id': uid,
        'message': text,
      });
      _msgCtrl.clear();
      await _loadMessages();
    } catch (e) {
      debugPrint('CHAT_SEND_ERR: $e');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Gagal mengirim pesan: $e'),
          backgroundColor: AppColors.danger,
          duration: const Duration(seconds: 6),
        ),
      );
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  void _showPhoneInfo() {
    final phone = (widget.peerPhone ?? '').trim();
    final masked = maskPhoneNumber(phone);
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(11),
                  decoration: BoxDecoration(
                    color: AppColors.goGreenSoft,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: const Icon(
                    Icons.privacy_tip_rounded,
                    color: AppColors.goGreenDark,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Panggilan Privacy Masked',
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      Text(
                        '${widget.peerName} • $masked',
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: AppColors.textSecondary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.surfaceBg,
                borderRadius: BorderRadius.circular(14),
              ),
              child: const Text(
                'Nomor asli Anda dan mitra disamarkan untuk menjaga privasi. Gunakan panggilan terproteksi atau chat in-app selama pesanan aktif.',
                style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
              ),
            ),
            const SizedBox(height: 14),
            FilledButton.icon(
              onPressed: phone.isEmpty
                  ? null
                  : () async {
                      Navigator.pop(ctx);
                      final uri = Uri.tryParse('tel:$phone');
                      if (uri != null) {
                        await launchUrl(uri, mode: LaunchMode.externalApplication);
                      }
                    },
              icon: const Icon(Icons.call_rounded, size: 18),
              label: Text(
                phone.isEmpty
                    ? 'Nomor Belum Tersedia'
                    : 'Hubungi via Relay ($masked)',
              ),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: phone.isEmpty
                  ? null
                  : () async {
                      Navigator.pop(ctx);
                      final wa = normalizeWhatsAppPhone(phone);
                      final uri = Uri.tryParse('https://wa.me/$wa');
                      if (uri != null) {
                        await launchUrl(uri, mode: LaunchMode.externalApplication);
                      }
                    },
              icon: const Icon(Icons.chat_rounded, size: 18),
              label: const Text('Lanjut ke WhatsApp'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final myId = _supabase.auth.currentUser?.id;
    final initial =
        widget.peerName.isNotEmpty ? widget.peerName[0].toUpperCase() : 'S';

    return Scaffold(
      backgroundColor: AppColors.surfaceBg,
      appBar: AppBar(
        titleSpacing: 4,
        title: Row(
          children: [
            CircleAvatar(
              radius: 18,
              backgroundColor: AppColors.goGreenSoft,
              child: Text(
                initial,
                style: const TextStyle(
                  color: AppColors.goGreenDark,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.peerName,
                    style: const TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w800,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                  Row(
                    children: [
                      Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          color: widget.isOrderActive
                              ? AppColors.goGreen
                              : AppColors.textSecondary,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 5),
                      Text(
                        widget.isOrderActive
                            ? 'Pesanan aktif'
                            : 'Chat diarsipkan',
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: AppColors.textSecondary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh_rounded),
            tooltip: 'Muat Ulang Pesan',
            onPressed: _loadMessages,
          ),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: IconButton.filledTonal(
              style: IconButton.styleFrom(
                backgroundColor: AppColors.goGreenSoft,
                foregroundColor: AppColors.goGreenDark,
              ),
              icon: const Icon(Icons.call_rounded, size: 20),
              tooltip: 'Info Telepon',
              onPressed: _showPhoneInfo,
            ),
          ),
        ],
      ),
      body: AppViewport(
        child: Column(
          children: [
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _errorMsg != null
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(20),
                            child: Text(
                              'Gagal memuat chat: $_errorMsg',
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: AppColors.danger),
                            ),
                          ),
                        )
                      : _messages.isEmpty
                          ? Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Container(
                                    padding: const EdgeInsets.all(18),
                                    decoration: const BoxDecoration(
                                      color: AppColors.goGreenSoft,
                                      shape: BoxShape.circle,
                                    ),
                                    child: const Icon(
                                      Icons.forum_rounded,
                                      color: AppColors.goGreen,
                                      size: 32,
                                    ),
                                  ),
                                  const SizedBox(height: 12),
                                  const Text(
                                    'Belum ada pesan.\nMulai koordinasi jemput atau muatan di sini.',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      color: AppColors.textSecondary,
                                      fontSize: 13,
                                    ),
                                  ),
                                ],
                              ),
                            )
                          : ListView.builder(
                              controller: _scrollCtrl,
                              padding: const EdgeInsets.all(16),
                              itemCount: _messages.length,
                              itemBuilder: (context, i) {
                                final m = _messages[i];
                                final isMe = m['sender_id'] == myId;
                                return Align(
                                  alignment: isMe
                                      ? Alignment.centerRight
                                      : Alignment.centerLeft,
                                  child: Container(
                                    margin: const EdgeInsets.only(bottom: 10),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                      vertical: 10,
                                    ),
                                    constraints: BoxConstraints(
                                      maxWidth:
                                          MediaQuery.of(context).size.width *
                                              0.72,
                                    ),
                                    decoration: BoxDecoration(
                                      color: isMe
                                          ? AppColors.goGreen
                                          : Colors.white,
                                      borderRadius: BorderRadius.only(
                                        topLeft: const Radius.circular(18),
                                        topRight: const Radius.circular(18),
                                        bottomLeft:
                                            Radius.circular(isMe ? 18 : 4),
                                        bottomRight:
                                            Radius.circular(isMe ? 4 : 18),
                                      ),
                                      border: isMe
                                          ? null
                                          : Border.all(
                                              color: AppColors.cardBorder,
                                            ),
                                      boxShadow: isMe
                                          ? null
                                          : [
                                              BoxShadow(
                                                color: AppColors.darkInk
                                                    .withValues(alpha: 0.04),
                                                blurRadius: 8,
                                                offset: const Offset(0, 3),
                                              ),
                                            ],
                                    ),
                                    child: Text(
                                      (m['message'] ?? '').toString(),
                                      style: TextStyle(
                                        color: isMe
                                            ? Colors.white
                                            : AppColors.textPrimary,
                                        fontSize: 14,
                                        height: 1.35,
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
            ),
            if (widget.isOrderActive)
              Container(
                color: Colors.white,
                padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      'Titik jemput/muat sudah sesuai Maps',
                      'Kira-kira jam berapa sampai?',
                      'Muatan / penumpang sudah siap',
                      'Tolong kabari jika sudah dekat',
                    ].map((tpl) {
                      return Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ActionChip(
                          visualDensity: VisualDensity.compact,
                          label: Text(
                            tpl,
                            style: const TextStyle(fontSize: 12),
                          ),
                          onPressed: _sending
                              ? null
                              : () {
                                  _msgCtrl.text = tpl;
                                  _sendMessage();
                                },
                        ),
                      );
                    }).toList(),
                  ),
                ),
              ),
            Container(
              decoration: const BoxDecoration(
                color: Colors.white,
                border: Border(top: BorderSide(color: AppColors.cardBorder)),
              ),
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _msgCtrl,
                          enabled: widget.isOrderActive && !_sending,
                          decoration: InputDecoration(
                            hintText: widget.isOrderActive
                                ? 'Ketik pesan ke ${widget.peerName}...'
                                : 'Pesanan sudah selesai',
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 18,
                              vertical: 12,
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(999),
                              borderSide:
                                  const BorderSide(color: AppColors.cardBorder),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(999),
                              borderSide:
                                  const BorderSide(color: AppColors.cardBorder),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(999),
                              borderSide: const BorderSide(
                                color: AppColors.goGreen,
                                width: 1.6,
                              ),
                            ),
                          ),
                          onSubmitted: (_) => _sendMessage(),
                        ),
                      ),
                      const SizedBox(width: 8),
                      IconButton.filled(
                        style: IconButton.styleFrom(
                          backgroundColor: AppColors.goGreen,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.all(12),
                        ),
                        onPressed: widget.isOrderActive && !_sending
                            ? _sendMessage
                            : null,
                        icon: const Icon(Icons.send_rounded, size: 20),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
