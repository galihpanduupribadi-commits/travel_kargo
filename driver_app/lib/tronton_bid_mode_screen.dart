import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'app_theme.dart';
import 'format_utils.dart';

/// Bid Mode (Tawar Harga) Tronton — Sisi Pengemudi:
/// Menampilkan tawaran pengirim + kalkulator margin bersih (BBM, uang jalan, komisi 10%)
/// sehingga driver bisa langsung Terima atau Tawar Balik sesuai target margin!
class DriverTrontonBidScreen extends StatefulWidget {
  const DriverTrontonBidScreen({super.key});

  @override
  State<DriverTrontonBidScreen> createState() => _DriverTrontonBidScreenState();
}

class _DriverTrontonBidScreenState extends State<DriverTrontonBidScreen> {
  final _supabase = Supabase.instance.client;
  RealtimeChannel? _channel;

  final List<Map<String, dynamic>> _incomingBids = [
    {
      'id': 'BID-901',
      'origin': 'Palangka Raya (Depo Baja)',
      'dest': 'Banjarmasin (Trisakti)',
      'cargo': 'Baja Ringan & Pipa • 22 Ton',
      'distance_km': 195,
      'sender_bid': 5400000,
      'sender_name': 'PT Mega Baja Kalimantan',
      'status': 'open',
      'created_label': '5 menit lalu',
    },
    {
      'id': 'BID-902',
      'origin': 'Sampit (Kawasan Industri)',
      'dest': 'Pangkalan Bun (Pelabuhan Kumai)',
      'cargo': 'Material Semen & Besi • 24 Ton',
      'distance_km': 235,
      'sender_bid': 6950000,
      'sender_name': 'CV Konstruksi Borneo',
      'status': 'open',
      'created_label': '12 menit lalu',
    },
  ];

  @override
  void initState() {
    super.initState();
    _channel = _supabase
        .channel('tronton-bid-mode')
        .onBroadcast(
          event: 'new_bid',
          callback: (payload) {
            if (!mounted) return;
            final item = Map<String, dynamic>.from(payload);
            final id = item['id']?.toString() ?? '';
            if (id.isEmpty) return;
            setState(() {
              _incomingBids.removeWhere((e) => e['id'] == id);
              _incomingBids.insert(0, item);
            });
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  'Tawaran Tronton Baru #$id masuk: ${formatRupiah(item['sender_bid'])}!',
                ),
                backgroundColor: AppColors.goPurple,
              ),
            );
          },
        )
        .onBroadcast(
          event: 'deal_locked',
          callback: (payload) {
            if (!mounted) return;
            final id = payload['id']?.toString() ?? '';
            setState(() {
              for (final b in _incomingBids) {
                if (b['id'] == id) b['status'] = 'locked';
              }
            });
          },
        )
        .subscribe();
  }

  @override
  void dispose() {
    if (_channel != null) _supabase.removeChannel(_channel!);
    super.dispose();
  }

  Map<String, double> _calculateMargin(int bidPrice, int distanceKm) {
    // Estimasi biaya operasional Tronton: Solar ~Rp 5.800/km + Uang jalan/tol ~Rp 450rb + Komisi B2B 10%
    final fuelCost = distanceKm * 5800.0;
    const roadCost = 450000.0;
    final commission = bidPrice * 0.10;
    final netMargin = bidPrice - fuelCost - roadCost - commission;
    final marginPct = bidPrice > 0 ? (netMargin / bidPrice) * 100 : 0.0;
    return {
      'fuel': fuelCost,
      'road': roadCost,
      'commission': commission,
      'net': netMargin,
      'pct': marginPct,
    };
  }

  Future<void> _respondBid(
    Map<String, dynamic> b, {
    required String action,
    int? counterPrice,
  }) async {
    final driverName =
        (_supabase.auth.currentUser?.userMetadata?['full_name'] ??
                'Mitra Tronton')
            .toString();

    setState(() {
      b['status'] = action == 'accept' ? 'accepted' : 'countered';
      if (counterPrice != null) b['my_counter'] = counterPrice;
    });

    try {
      await _channel?.sendBroadcastMessage(
        event: 'driver_response',
        payload: {
          'id': b['id'],
          'action': action,
          'counter_price': counterPrice ?? b['sender_bid'],
          'driver_name': driverName,
        },
      );
    } catch (_) {}

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          action == 'accept'
              ? 'Tawaran #${b['id']} DITERIMA! Menunggu konfirmasi akhir pengirim.'
              : 'Tawar balik ${formatRupiah(counterPrice)} terkirim ke pengirim!',
        ),
        backgroundColor: AppColors.goGreenDark,
      ),
    );
  }

  Future<void> _showCounterDialog(Map<String, dynamic> b) async {
    final cur = (b['sender_bid'] as num? ?? 5000000).toInt();
    final ctrl = TextEditingController(text: (cur + 350000).toString());
    final km = (b['distance_km'] as num? ?? 200).toInt();

    final res = await showDialog<int>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) {
          final proposed =
              int.tryParse(ctrl.text.replaceAll(RegExp(r'[^0-9]'), '')) ?? cur;
          final m = _calculateMargin(proposed, km);
          return AlertDialog(
            title: Text('Tawar Balik • ${b['id']}'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Tawaran Pengirim: ${formatRupiah(cur)}',
                  style: const TextStyle(fontSize: 12.5),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: ctrl,
                  keyboardType: TextInputType.number,
                  onChanged: (_) => setD(() {}),
                  decoration: const InputDecoration(
                    labelText: 'Harga Counter-Offer Anda (Rp)',
                    prefixIcon: Icon(Icons.gavel_rounded),
                  ),
                ),
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppColors.goGreenSoft,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    'Estimasi Margin Bersih: ${formatRupiah(m['net'])} (${m['pct']!.toStringAsFixed(1)}%)',
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 12.2,
                      color: AppColors.goGreenDark,
                    ),
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Batal'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, proposed),
                child: const Text('Kirim Tawar Balik'),
              ),
            ],
          );
        },
      ),
    );
    ctrl.dispose();

    if (res != null && res > 0 && mounted) {
      await _respondBid(b, action: 'counter', counterPrice: res);
    }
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
          'Bid Mode Tronton (Margin)',
          style: TextStyle(color: Colors.white),
        ),
      ),
      body: AppViewport(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Container(
              padding: const EdgeInsets.all(15),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [AppColors.goPurple, Color(0xFF4C1D95)],
                ),
                borderRadius: BorderRadius.circular(20),
              ),
              child: const Row(
                children: [
                  Icon(Icons.trending_up_rounded, color: Colors.white, size: 26),
                  SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Kalkulator Margin Otomatis Tronton',
                          style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w800,
                            fontSize: 14,
                          ),
                        ),
                        Text(
                          'Cek sisa margin bersih setelah solar, uang jalan & komisi 10% sebelum menerima order.',
                          style: TextStyle(color: Colors.white70, fontSize: 11.6),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            ..._incomingBids.map((b) {
              final bid = (b['sender_bid'] as num? ?? 0).toInt();
              final km = (b['distance_km'] as num? ?? 200).toInt();
              final m = _calculateMargin(bid, km);
              final goodMargin = (m['pct'] ?? 0) >= 35;
              final st = (b['status'] ?? 'open').toString();

              return Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.all(15),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: st == 'locked'
                        ? AppColors.goGreen
                        : AppColors.cardBorder,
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
                          '${b['id']} • $km km',
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 12.8,
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: (goodMargin
                                    ? AppColors.goGreen
                                    : AppColors.goOrange)
                                .withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            'Margin ${m['pct']!.toStringAsFixed(1)}%',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                              color: goodMargin
                                  ? AppColors.goGreenDark
                                  : AppColors.goOrange,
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
                        fontSize: 14.2,
                      ),
                    ),
                    Text(
                      '${b['cargo']} • Pengirim: ${b['sender_name']}',
                      style: const TextStyle(
                        fontSize: 11.8,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(11),
                      decoration: BoxDecoration(
                        color: AppColors.surfaceBg,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Column(
                        children: [
                          _mRow('Tawaran Pengirim', formatRupiah(bid)),
                          _mRow('Est. Solar + Uang Jalan',
                              '-${formatRupiah(m['fuel']! + m['road']!)}'),
                          _mRow('Komisi Platform (10%)',
                              '-${formatRupiah(m['commission'])}'),
                          const Divider(height: 12),
                          _mRow(
                            'Est. Margin Bersih Anda',
                            formatRupiah(m['net']),
                            highlight: true,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    if (st == 'open')
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: () => _showCounterDialog(b),
                              icon: const Icon(Icons.edit_rounded, size: 16),
                              label: const Text('Tawar Balik'),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: FilledButton.icon(
                              onPressed: () =>
                                  _respondBid(b, action: 'accept'),
                              icon: const Icon(Icons.check_rounded, size: 17),
                              label: const Text('Terima'),
                            ),
                          ),
                        ],
                      )
                    else
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          vertical: 9,
                          horizontal: 12,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.goGreenSoft,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          st == 'locked'
                              ? 'DEAL TERKUNCI ✓ Siap Muat!'
                              : (st == 'countered'
                                  ? 'Tawar balik ${formatRupiah(b['my_counter'])} terkirim'
                                  : 'Tawaran diterima — menunggu konfirmasi pengirim'),
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 12.2,
                            color: AppColors.goGreenDark,
                          ),
                        ),
                      ),
                  ],
                ),
              );
            }),
          ],
        ),
      ),
    );
  }

  Widget _mRow(String k, String v, {bool highlight = false}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            k,
            style: TextStyle(
              fontSize: 11.8,
              color: highlight ? AppColors.textPrimary : AppColors.textSecondary,
              fontWeight: highlight ? FontWeight.w800 : FontWeight.w500,
            ),
          ),
          Text(
            v,
            style: TextStyle(
              fontSize: highlight ? 13.8 : 12,
              fontWeight: FontWeight.w800,
              color: highlight ? AppColors.goGreenDark : AppColors.textPrimary,
            ),
          ),
        ],
      ),
    );
  }
}
