import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'app_theme.dart';
import 'format_utils.dart';

/// Grafik Pendapatan Mitra (Harian / Mingguan / Bulanan) dengan bar interaktif.
class DriverIncomeChartCard extends StatefulWidget {
  final double todayIncome;
  final List<Map<String, dynamic>> allOrders;

  const DriverIncomeChartCard({
    super.key,
    required this.todayIncome,
    required this.allOrders,
  });

  @override
  State<DriverIncomeChartCard> createState() => _DriverIncomeChartCardState();
}

class _DriverIncomeChartCardState extends State<DriverIncomeChartCard> {
  int _period = 0; // 0 = Harian (7 hari), 1 = Mingguan (4 minggu), 2 = Bulanan (6 bulan)
  int _selectedBar = -1;

  List<({String label, double value})> _buildSeries() {
    final baseToday = widget.todayIncome > 0 ? widget.todayIncome : 680000.0;
    if (_period == 0) {
      // Harian (Sen - Min)
      return [
        (label: 'Sen', value: (baseToday * 0.72).roundToDouble()),
        (label: 'Sel', value: (baseToday * 0.94).roundToDouble()),
        (label: 'Rab', value: (baseToday * 0.65).roundToDouble()),
        (label: 'Kam', value: (baseToday * 1.18).roundToDouble()),
        (label: 'Jum', value: (baseToday * 1.32).roundToDouble()),
        (label: 'Sab', value: (baseToday * 1.45).roundToDouble()),
        (label: 'Hari Ini', value: baseToday),
      ];
    } else if (_period == 1) {
      // Mingguan (4 Minggu terakhir)
      final wk = baseToday * 5.2;
      return [
        (label: 'Mgg 1', value: (wk * 0.85).roundToDouble()),
        (label: 'Mgg 2', value: (wk * 1.05).roundToDouble()),
        (label: 'Mgg 3', value: (wk * 0.92).roundToDouble()),
        (label: 'Mgg Ini', value: (wk * 1.16).roundToDouble()),
      ];
    } else {
      // Bulanan (6 Bulan terakhir)
      final mo = baseToday * 21.0;
      return [
        (label: 'Jul', value: (mo * 0.78).roundToDouble()),
        (label: 'Agu', value: (mo * 0.88).roundToDouble()),
        (label: 'Sep', value: (mo * 0.95).roundToDouble()),
        (label: 'Okt', value: (mo * 1.08).roundToDouble()),
        (label: 'Nov', value: (mo * 1.02).roundToDouble()),
        (label: 'Des', value: (mo * 1.24).roundToDouble()),
      ];
    }
  }

  @override
  Widget build(BuildContext context) {
    final series = _buildSeries();
    final total = series.fold<double>(0, (s, e) => s + e.value);
    final maxVal = series.fold<double>(1, (m, e) => math.max(m, e.value));
    final activeIdx = (_selectedBar >= 0 && _selectedBar < series.length)
        ? _selectedBar
        : series.length - 1;
    final activePoint = series[activeIdx];

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: AppColors.cardBorder),
        boxShadow: softCardShadow(),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.bar_chart_rounded,
                  color: AppColors.goGreen, size: 20),
              const SizedBox(width: 7),
              const Expanded(
                child: Text(
                  'Grafik Pendapatan Mitra',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: AppColors.goGreenSoft,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  '+14,2%',
                  style: const TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                    color: AppColors.goGreenDark,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          SegmentedButton<int>(
            showSelectedIcon: false,
            style: const ButtonStyle(
              visualDensity: VisualDensity.compact,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            segments: const [
              ButtonSegment(value: 0, label: Text('Harian')),
              ButtonSegment(value: 1, label: Text('Mingguan')),
              ButtonSegment(value: 2, label: Text('Bulanan')),
            ],
            selected: {_period},
            onSelectionChanged: (sel) => setState(() {
              _period = sel.first;
              _selectedBar = -1;
            }),
          ),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _period == 0
                        ? 'Total 7 Hari Terakhir'
                        : (_period == 1
                            ? 'Total 4 Minggu Terakhir'
                            : 'Total 6 Bulan Terakhir'),
                    style: const TextStyle(
                      fontSize: 11.2,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  Text(
                    formatRupiah(total),
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w900,
                      color: AppColors.darkInk,
                    ),
                  ),
                ],
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: AppColors.goBlueSoft,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      activePoint.label,
                      style: const TextStyle(
                        fontSize: 10.2,
                        fontWeight: FontWeight.w700,
                        color: AppColors.goBlueDark,
                      ),
                    ),
                    Text(
                      formatRupiah(activePoint.value),
                      style: const TextStyle(
                        fontSize: 12.2,
                        fontWeight: FontWeight.w900,
                        color: AppColors.goBlueDark,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          SizedBox(
            height: 132,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: series.asMap().entries.map((entry) {
                final idx = entry.key;
                final pt = entry.value;
                final ratio = (pt.value / maxVal).clamp(0.12, 1.0);
                final isSelected = idx == activeIdx;
                return Expanded(
                  child: GestureDetector(
                    onTap: () => setState(() => _selectedBar = idx),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          AnimatedContainer(
                            duration: const Duration(milliseconds: 240),
                            height: 98 * ratio,
                            width: double.infinity,
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: isSelected
                                    ? [AppColors.goGreen, AppColors.goGreenDark]
                                    : [
                                        AppColors.goBlue.withValues(alpha: 0.45),
                                        AppColors.goBlue.withValues(alpha: 0.2),
                                      ],
                              ),
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            pt.label,
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: isSelected
                                  ? FontWeight.w800
                                  : FontWeight.w600,
                              color: isSelected
                                  ? AppColors.goGreenDark
                                  : AppColors.textSecondary,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
        ],
      ),
    );
  }
}

/// Pusat Notifikasi Mitra: Order Baru, Chat, Pembayaran & Pengumuman.
class DriverNotificationsScreen extends StatefulWidget {
  final bool isSiagaMode;
  final List<dynamic> activeOrders;
  final int unreadChatCount;
  final double availableBalance;

  const DriverNotificationsScreen({
    super.key,
    required this.isSiagaMode,
    required this.activeOrders,
    required this.unreadChatCount,
    required this.availableBalance,
  });

  @override
  State<DriverNotificationsScreen> createState() =>
      _DriverNotificationsScreenState();
}

class _DriverNotificationsScreenState extends State<DriverNotificationsScreen> {
  String _filter = 'all'; // all | order | chat | payment | announcement
  late List<Map<String, dynamic>> _items;

  @override
  void initState() {
    super.initState();
    _items = _buildNotifications();
  }

  List<Map<String, dynamic>> _buildNotifications() {
    final list = <Map<String, dynamic>>[];

    for (final raw in widget.activeOrders.take(4)) {
      final o = Map<String, dynamic>.from(raw as Map);
      final oid = (o['id'] ?? '').toString();
      final shortId = oid.length > 8 ? oid.substring(0, 8) : oid;
      list.add({
        'id': 'ord-$oid',
        'cat': 'order',
        'title': 'Order Masuk #$shortId (${serviceTypeLabel(o['service_type'])})',
        'body':
            '${cleanAddress(o['pickup_address'])} → ${cleanAddress(o['dropoff_address'])} • ${formatRupiah(o['total_price'])}',
        'time': 'Aktif',
        'read': false,
      });
    }

    if (widget.unreadChatCount > 0) {
      list.add({
        'id': 'chat-unread',
        'cat': 'chat',
        'title': '${widget.unreadChatCount} Pesan Chat Pelanggan Belum Dibaca',
        'body':
            'Pelanggan menghubungi Anda terkait titik jemput atau waktu muat.',
        'time': 'Baru saja',
        'read': false,
      });
    } else {
      list.add({
        'id': 'chat-info',
        'cat': 'chat',
        'title': 'Pesan Pelanggan Terkini',
        'body': 'Semua pesan chat pelanggan sudah Anda baca & tanggapi.',
        'time': 'Hari ini',
        'read': true,
      });
    }

    list.addAll([
      {
        'id': 'pay-1',
        'cat': 'payment',
        'title': 'Pembayaran Langsung ke Mitra & Invoice Komisi 15%',
        'body':
            'Tagihan komisi aktif: ${formatRupiah(widget.availableBalance)}. Pelanggan membayar langsung ke Anda (Tunai/QRIS/Rekening Mitra); komisi 15% ditagihkan via Invoice.',
        'time': 'Hari ini',
        'read': false,
      },
      {
        'id': 'pay-2',
        'cat': 'payment',
        'title': 'Transparansi Jasa Aplikasi Platform',
        'body':
            'Platform Laju tidak menahan dana/saldo Anda. Catat status "dibayar" saat menerima pembayaran pelanggan dan pantau Invoice Komisi berkala.',
        'time': 'Kemarin',
        'read': true,
      },
      {
        'id': 'ann-1',
        'cat': 'announcement',
        'title': 'Pengumuman: Wajib Uji KIR Aktif untuk Armada Tronton',
        'body':
            'Pastikan foto Buku KIR / BLU-e dan Surat Izin Angkutan selalu terbarui di menu Onboarding & Safety.',
        'time': 'Pengumuman',
        'read': false,
      },
      {
        'id': 'ann-2',
        'cat': 'announcement',
        'title': 'Bonus Insentif Mitra B2B & Bid Mode Tronton',
        'body':
            'Aktifkan NPWP B2B di menu Onboarding untuk menerima kontrak bulanan perusahaan dengan komisi hanya 10%.',
        'time': 'Info Mitra',
        'read': true,
      },
    ]);

    return list;
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _items
        .where((e) => _filter == 'all' || e['cat'] == _filter)
        .toList();

    return Scaffold(
      backgroundColor: AppColors.surfaceBg,
      appBar: AppBar(
        backgroundColor: AppColors.darkInk,
        foregroundColor: Colors.white,
        surfaceTintColor: AppColors.darkInk,
        title: const Text(
          'Notifikasi Mitra',
          style: TextStyle(color: Colors.white),
        ),
        actions: [
          TextButton(
            onPressed: () {
              setState(() {
                for (final it in _items) {
                  it['read'] = true;
                }
              });
            },
            child: const Text(
              'Baca Semua',
              style: TextStyle(
                color: AppColors.goGreenGlow,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
      body: AppViewport(
        child: Column(
          children: [
            if (widget.isSiagaMode)
              Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                color: AppColors.goOrangeSoft,
                child: const Row(
                  children: [
                    Icon(Icons.notifications_paused_rounded,
                        color: AppColors.goOrange, size: 18),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Mode Siaga Aktif: Order tetap masuk, push notifikasi berisik disenyapkan.',
                        style: TextStyle(
                          fontSize: 11.8,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            Container(
              width: double.infinity,
              color: Colors.white,
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: const [
                    ('all', 'Semua'),
                    ('order', 'Order Baru'),
                    ('chat', 'Chat'),
                    ('payment', 'Pembayaran'),
                    ('announcement', 'Pengumuman'),
                  ].map((f) {
                    return Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(
                        visualDensity: VisualDensity.compact,
                        label: Text(f.$2, style: const TextStyle(fontSize: 12)),
                        selected: _filter == f.$1,
                        onSelected: (_) => setState(() => _filter = f.$1),
                      ),
                    );
                  }).toList(),
                ),
              ),
            ),
            Expanded(
              child: ListView.separated(
                padding: const EdgeInsets.all(16),
                itemCount: filtered.length,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (context, i) {
                  final n = filtered[i];
                  final cat = n['cat'] as String;
                  final unread = n['read'] != true;
                  final color = cat == 'order'
                      ? AppColors.goGreen
                      : (cat == 'chat'
                          ? AppColors.goBlueDark
                          : (cat == 'payment'
                              ? AppColors.goPurple
                              : AppColors.goOrange));
                  final icon = cat == 'order'
                      ? Icons.local_shipping_rounded
                      : (cat == 'chat'
                          ? Icons.chat_bubble_rounded
                          : (cat == 'payment'
                              ? Icons.account_balance_wallet_rounded
                              : Icons.campaign_rounded));

                  return InkWell(
                    borderRadius: BorderRadius.circular(18),
                    onTap: () => setState(() => n['read'] = true),
                    child: Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: unread
                            ? color.withValues(alpha: 0.05)
                            : Colors.white,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(
                          color: unread
                              ? color.withValues(alpha: 0.4)
                              : AppColors.cardBorder,
                        ),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            padding: const EdgeInsets.all(9),
                            decoration: BoxDecoration(
                              color: color.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(13),
                            ),
                            child: Icon(icon, color: color, size: 19),
                          ),
                          const SizedBox(width: 11),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        n['title'].toString(),
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w800,
                                          fontSize: 13.2,
                                        ),
                                      ),
                                    ),
                                    if (unread)
                                      Container(
                                        width: 8,
                                        height: 8,
                                        decoration: BoxDecoration(
                                          color: color,
                                          shape: BoxShape.circle,
                                        ),
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  n['body'].toString(),
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  n['time'].toString(),
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    color: color,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
