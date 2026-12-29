import 'dart:async';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'app_theme.dart';
import 'format_utils.dart';

/// Bid Mode (Tawar Harga) Khusus Tronton — Sisi Pengirim / Perusahaan:
/// Pengirim ajukan tawaran harga, Driver Tronton terima atau tawar balik sesuai margin secara real-time!
class CustomerTrontonBidScreen extends StatefulWidget {
  const CustomerTrontonBidScreen({super.key});

  @override
  State<CustomerTrontonBidScreen> createState() =>
      _CustomerTrontonBidScreenState();
}

class _CustomerTrontonBidScreenState extends State<CustomerTrontonBidScreen> {
  final _supabase = Supabase.instance.client;
  RealtimeChannel? _channel;

  final _originCtrl = TextEditingController(text: 'Palangka Raya (Gudang Km 10)');
  final _destCtrl = TextEditingController(text: 'Sampit (Pelabuhan / Industri)');
  final _cargoCtrl = TextEditingController(text: 'Besi Beton & Semen • 20 Ton');
  final _distCtrl = TextEditingController(text: '220');
  final _bidCtrl = TextEditingController(text: '5800000');
  bool _sending = false;

  final List<Map<String, dynamic>> _bids = [
    {
      'id': 'BID-901',
      'origin': 'Palangka Raya (Depo Baja)',
      'dest': 'Banjarmasin (Trisakti)',
      'cargo': 'Baja Ringan & Pipa • 22 Ton',
      'distance_km': 195,
      'sender_bid': 5400000,
      'driver_counter': 5750000,
      'driver_name': 'H. Ahmad Fauzi (Hino 500 Tronton)',
      'status': 'countered', // open | countered | accepted | locked
      'created_label': '10 menit lalu',
    },
  ];

  @override
  void initState() {
    super.initState();
    _channel = _supabase
        .channel('tronton-bid-mode')
        .onBroadcast(
          event: 'driver_response',
          callback: (payload) {
            if (!mounted) return;
            final id = payload['id']?.toString() ?? '';
            final action = payload['action']?.toString() ?? '';
            final counter = (payload['counter_price'] as num?)?.toInt();
            final dName =
                (payload['driver_name'] ?? 'Mitra Tronton').toString();
            setState(() {
              for (final b in _bids) {
                if (b['id'] == id) {
                  b['driver_name'] = dName;
                  if (action == 'accept') {
                    b['status'] = 'accepted';
                    b['driver_counter'] = b['sender_bid'];
                  } else if (action == 'counter' && counter != null) {
                    b['status'] = 'countered';
                    b['driver_counter'] = counter;
                  }
                }
              }
            });
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  action == 'accept'
                      ? 'Tawaran #$id DITERIMA oleh $dName!'
                      : 'Tawar balik baru dari $dName: ${formatRupiah(counter)}!',
                ),
                backgroundColor: AppColors.goGreenDark,
              ),
            );
          },
        )
        .subscribe();
  }

  @override
  void dispose() {
    if (_channel != null) _supabase.removeChannel(_channel!);
    _originCtrl.dispose();
    _destCtrl.dispose();
    _cargoCtrl.dispose();
    _distCtrl.dispose();
    _bidCtrl.dispose();
    super.dispose();
  }

  int get _suggestedMinMarket {
    final km = int.tryParse(_distCtrl.text.replaceAll(RegExp(r'[^0-9]'), '')) ?? 200;
    return (km * 24000).clamp(1500000, 30000000);
  }

  Future<void> _postTrontonBid() async {
    final bidPrice =
        int.tryParse(_bidCtrl.text.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
    final km =
        int.tryParse(_distCtrl.text.replaceAll(RegExp(r'[^0-9]'), '')) ?? 200;
    if (_originCtrl.text.trim().isEmpty ||
        _destCtrl.text.trim().isEmpty ||
        bidPrice < 500000) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Isi asal, tujuan, dan nominal tawaran minimal Rp 500.000.'),
        ),
      );
      return;
    }

    setState(() => _sending = true);
    final id =
        'BID-${DateTime.now().millisecondsSinceEpoch.toString().substring(8)}';
    final senderName =
        (_supabase.auth.currentUser?.userMetadata?['full_name'] ?? 'Pengirim')
            .toString();

    final item = {
      'id': id,
      'origin': _originCtrl.text.trim(),
      'dest': _destCtrl.text.trim(),
      'cargo': _cargoCtrl.text.trim(),
      'distance_km': km,
      'sender_bid': bidPrice,
      'sender_name': senderName,
      'status': 'open',
      'created_label': 'Baru dikirim',
    };

    try {
      await _channel?.sendBroadcastMessage(event: 'new_bid', payload: item);
    } catch (_) {}

    if (!mounted) return;
    setState(() {
      _sending = false;
      _bids.insert(0, item);
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Tawaran Tronton #$id (${formatRupiah(bidPrice)}) dikirim ke semua Mitra Tronton!',
        ),
        backgroundColor: AppColors.goGreenDark,
      ),
    );
  }

  Future<void> _lockDeal(Map<String, dynamic> b) async {
    final dealPrice = b['driver_counter'] ?? b['sender_bid'];
    setState(() => b['status'] = 'locked');
    try {
      await _channel?.sendBroadcastMessage(
        event: 'deal_locked',
        payload: {'id': b['id'], 'final_price': dealPrice},
      );
    } catch (_) {}
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Deal Terkunci! ${b['driver_name'] ?? 'Mitra Tronton'} siap muat di harga ${formatRupiah(dealPrice)}.',
        ),
        backgroundColor: AppColors.goGreenDark,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.surfaceBg,
      appBar: AppBar(
        backgroundColor: AppColors.darkInk,
        foregroundColor: Colors.white,
        surfaceTintColor: AppColors.darkInk,
        title: const Text(
          'Bid Mode — Tawar Harga Tronton',
          style: TextStyle(color: Colors.white),
        ),
      ),
      body: AppViewport(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [AppColors.goPurple, Color(0xFF4C1D95)],
                ),
                borderRadius: BorderRadius.circular(22),
                boxShadow: softCardShadow(AppColors.goPurple),
              ),
              child: const Row(
                children: [
                  Icon(Icons.local_shipping_rounded,
                      color: Colors.white, size: 28),
                  SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Tawar Harga Langsung ke Driver Tronton',
                          style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w800,
                            fontSize: 14.5,
                          ),
                        ),
                        SizedBox(height: 2),
                        Text(
                          'Ajukan harga sesuai budget proyek — pengemudi melihat kalkulasi margin bersih & menerima atau tawar balik real-time.',
                          style: TextStyle(color: Colors.white70, fontSize: 11.8),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(22),
                border: Border.all(color: AppColors.cardBorder),
                boxShadow: softCardShadow(),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Ajukan Tawaran Tronton Baru',
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _originCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Lokasi Muat',
                      prefixIcon: Icon(Icons.my_location_rounded),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _destCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Lokasi Bongkar / Tujuan',
                      prefixIcon: Icon(Icons.flag_rounded),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        flex: 2,
                        child: TextField(
                          controller: _cargoCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Muatan & Tonase',
                            prefixIcon: Icon(Icons.scale_rounded),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: _distCtrl,
                          keyboardType: TextInputType.number,
                          onChanged: (_) => setState(() {}),
                          decoration: const InputDecoration(
                            labelText: 'Jarak (km)',
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _bidCtrl,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: 'Tawaran Harga Anda (Rp)',
                      helperText:
                          'Referensi pasar jarak ini: ~${formatRupiah(_suggestedMinMarket)}',
                      prefixIcon: const Icon(Icons.gavel_rounded),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    children: [-500000, 0, 500000].map((delta) {
                      final val = (_suggestedMinMarket + delta).clamp(1000000, 50000000);
                      return ActionChip(
                        visualDensity: VisualDensity.compact,
                        label: Text(formatRupiah(val),
                            style: const TextStyle(fontSize: 11.2)),
                        onPressed: () =>
                            setState(() => _bidCtrl.text = val.toString()),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 14),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.goPurple,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                    onPressed: _sending ? null : _postTrontonBid,
                    icon: const Icon(Icons.campaign_rounded),
                    label: Text(
                      _sending
                          ? 'Mengirim Tawaran...'
                          : 'Kirim Tawaran ke Mitra Tronton',
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'Status Negosiasi & Tawaran (${_bids.length})',
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
            ),
            const SizedBox(height: 8),
            ..._bids.map((b) {
              final st = (b['status'] ?? 'open').toString();
              final isLocked = st == 'locked';
              final isAccepted = st == 'accepted';
              final isCountered = st == 'countered';
              final badgeColor = isLocked || isAccepted
                  ? AppColors.goGreenDark
                  : (isCountered ? AppColors.goOrange : AppColors.goBlueDark);

              return Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: isLocked ? AppColors.goGreen : AppColors.cardBorder,
                  ),
                  boxShadow: softCardShadow(),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          '${b['id']} • ${b['distance_km']} km',
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 13,
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: badgeColor.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            isLocked
                                ? 'DEAL TERKUNCI ✓'
                                : (isAccepted
                                    ? 'DITERIMA SOPIR'
                                    : (isCountered
                                        ? 'TAWAR BALIK SOPIR'
                                        : 'MENUNGGU RESPON')),
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              color: badgeColor,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '${b['origin']} → ${b['dest']}',
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 13.8,
                      ),
                    ),
                    Text(
                      (b['cargo'] ?? '').toString(),
                      style: const TextStyle(
                        fontSize: 11.8,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'Tawaran Anda: ${formatRupiah(b['sender_bid'])}',
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 12.2,
                          ),
                        ),
                        if (b['driver_counter'] != null)
                          Text(
                            'Balasan: ${formatRupiah(b['driver_counter'])}',
                            style: const TextStyle(
                              fontWeight: FontWeight.w900,
                              fontSize: 13.5,
                              color: AppColors.goPurple,
                            ),
                          ),
                      ],
                    ),
                    if (b['driver_name'] != null) ...[
                      const SizedBox(height: 4),
                      Text(
                        'Mitra: ${b['driver_name']}',
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: AppColors.goBlueDark,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                    if ((isCountered || isAccepted) && !isLocked) ...[
                      const SizedBox(height: 10),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          onPressed: () => _lockDeal(b),
                          icon: const Icon(Icons.handshake_rounded, size: 17),
                          label: Text(
                            'Sepakati Harga ${formatRupiah(b['driver_counter'] ?? b['sender_bid'])}',
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              );
            }),
          ],
        ),
      ),
    );
  }
}
