import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'app_theme.dart';
import 'format_utils.dart';

/// Fitur Job Tender B2B (Sisi Driver-Supplier):
/// Lihat brief pengiriman dari perusahaan & ajukan penawaran harga (bid).
class DriverTenderScreen extends StatefulWidget {
  final List<dynamic> driverVehicles;

  const DriverTenderScreen({
    super.key,
    required this.driverVehicles,
  });

  @override
  State<DriverTenderScreen> createState() => _DriverTenderScreenState();
}

class _DriverTenderScreenState extends State<DriverTenderScreen> {
  final _supabase = Supabase.instance.client;
  bool _loading = true;
  bool _isLocalFallback = false;
  List<Map<String, dynamic>> _openTenders = [];
  final Map<String, Map<String, dynamic>> _myBidByTender = {};

  @override
  void initState() {
    super.initState();
    _loadOpenTenders();
  }

  List<Map<String, dynamic>> _sampleOpenTenders() => [
        {
          'id': 'demo-tender-1',
          'company_name': 'PT Borneo Konstruksi Mandiri',
          'title': 'Angkut 20 Ton Semen & Besi Beton Proyek Jembatan',
          'origin_city': 'Palangka Raya',
          'dest_city': 'Sampit',
          'vehicle_variant': 'flatbed_truck',
          'cargo_category': 'Material Proyek',
          'weight_kg': 20000,
          'volume_m3': 28.0,
          'koli_count': 400,
          'target_budget': 4800000,
          'brief':
              'Butuh Tronton bak rata + terpal + rantai ikat. Muat di gudang Km 8 pukul 07.00 WIB.',
          'status': 'open',
        },
        {
          'id': 'demo-tender-2',
          'company_name': 'Resto Nusantara Group',
          'title': 'Distribusi Stok Dapur & Bahan Baku 1,2 Ton',
          'origin_city': 'Banjarmasin',
          'dest_city': 'Palangka Raya',
          'vehicle_variant': 'pickup',
          'cargo_category': 'Barang Dapur / Stok Restoran',
          'weight_kg': 1200,
          'volume_m3': 3.5,
          'koli_count': 35,
          'target_budget': 1150000,
          'brief':
              'Barang dapur & bumbu kering, butuh penutup anti-hujan dan antar ke 2 cabang resto.',
          'status': 'open',
        },
      ];

  Future<void> _loadOpenTenders() async {
    setState(() => _loading = true);
    final uid = _supabase.auth.currentUser?.id;
    try {
      final rows = await _supabase
          .from('cargo_tenders')
          .select()
          .eq('status', 'open')
          .order('created_at', ascending: false);
      final list = (rows as List<dynamic>)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();

      final myBids = <String, Map<String, dynamic>>{};
      if (uid != null && list.isNotEmpty) {
        final bRows = await _supabase
            .from('cargo_tender_bids')
            .select()
            .eq('driver_id', uid);
        for (final raw in (bRows as List<dynamic>)) {
          final b = Map<String, dynamic>.from(raw as Map);
          final tid = b['tender_id']?.toString() ?? '';
          if (tid.isNotEmpty) myBids[tid] = b;
        }
      }

      if (!mounted) return;
      setState(() {
        _isLocalFallback = false;
        _openTenders = list;
        _myBidByTender
          ..clear()
          ..addAll(myBids);
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isLocalFallback = true;
        if (_openTenders.isEmpty) {
          _openTenders = _sampleOpenTenders();
        }
        _loading = false;
      });
    }
  }

  Future<void> _showBidDialog(Map<String, dynamic> tender) async {
    final target = (tender['target_budget'] as num? ?? 1000000).toInt();
    final priceCtrl = TextEditingController(text: '${(target * 0.95).round()}');
    final noteCtrl = TextEditingController();
    String vehicleInfo = widget.driverVehicles.isNotEmpty
        ? '${(widget.driverVehicles.first as Map)['vehicle_name']} • ${(widget.driverVehicles.first as Map)['plate_number']}'
        : 'Armada Mitra';
    bool submitting = false;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          return AlertDialog(
            title: const Text('Ajukan Penawaran (Bid)'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    (tender['title'] ?? '').toString(),
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 13.5,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Pagu Perusahaan: ${formatRupiah(target)}',
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppColors.goBlueDark,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (widget.driverVehicles.isNotEmpty) ...[
                    DropdownButtonFormField<String>(
                      initialValue: vehicleInfo,
                      decoration: const InputDecoration(
                        labelText: 'Armada yang Diajukan',
                      ),
                      items: widget.driverVehicles.map((raw) {
                        final v = Map<String, dynamic>.from(raw as Map);
                        final label =
                            '${v['vehicle_name']} • ${v['plate_number']}';
                        return DropdownMenuItem(
                          value: label,
                          child: Text(label, overflow: TextOverflow.ellipsis),
                        );
                      }).toList(),
                      onChanged: (v) {
                        if (v != null) setDialogState(() => vehicleInfo = v);
                      },
                    ),
                    const SizedBox(height: 10),
                  ],
                  TextField(
                    controller: priceCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Harga Penawaran Anda (Rp)',
                      prefixIcon: Icon(Icons.payments_outlined),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: noteCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: 'Catatan / Keunggulan (Terpal, Helper, ETA)',
                      hintText: 'Mis: Siap muat jam 07.00, terpal & tali siap',
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: submitting ? null : () => Navigator.pop(ctx),
                child: const Text('Batal'),
              ),
              FilledButton(
                onPressed: submitting
                    ? null
                    : () async {
                        final bidVal = double.tryParse(
                              priceCtrl.text.replaceAll(RegExp(r'[^0-9]'), ''),
                            ) ??
                            0;
                        if (bidVal <= 0) return;

                        setDialogState(() => submitting = true);
                        final user = _supabase.auth.currentUser;
                        final driverName =
                            (user?.userMetadata?['full_name'] ?? 'Mitra Sopir')
                                .toString();
                        final tid = tender['id'].toString();

                        final payload = {
                          'tender_id': tid,
                          'driver_id': user?.id,
                          'driver_name': driverName,
                          'vehicle_info': vehicleInfo,
                          'bid_price': bidVal,
                          'eta_note': noteCtrl.text.trim(),
                          'status': 'pending',
                        };

                        if (_isLocalFallback) {
                          setState(() => _myBidByTender[tid] = payload);
                          if (ctx.mounted) Navigator.pop(ctx);
                          if (!mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                'Penawaran ${formatRupiah(bidVal)} terkirim (simulasi lokal)!',
                              ),
                              backgroundColor: AppColors.goGreenDark,
                            ),
                          );
                          return;
                        }

                        try {
                          await _supabase
                              .from('cargo_tender_bids')
                              .insert(payload);
                          if (!ctx.mounted) return;
                          Navigator.pop(ctx);
                          await _loadOpenTenders();
                          if (!mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                'Penawaran ${formatRupiah(bidVal)} berhasil dikirim ke perusahaan!',
                              ),
                              backgroundColor: AppColors.goGreenDark,
                            ),
                          );
                        } catch (e) {
                          setDialogState(() => submitting = false);
                          if (!mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text('Gagal mengirim bid: $e'),
                              backgroundColor: AppColors.danger,
                            ),
                          );
                        }
                      },
                child: Text(submitting ? 'Mengirim...' : 'Kirim Penawaran'),
              ),
            ],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.surfaceBg,
      appBar: AppBar(
        title: const Text('Job Tender B2B (Supplier)'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _loadOpenTenders,
          ),
        ],
      ),
      body: AppViewport(
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  if (_isLocalFallback)
                    Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: AppColors.goOrangeSoft,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: const Text(
                        'Mode Preview Lokal: jalankan SQL tabel `cargo_tenders` di Supabase agar tender B2B tersinkronisasi online.',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  if (_openTenders.isEmpty)
                    Container(
                      padding: const EdgeInsets.all(24),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(22),
                        border: Border.all(color: AppColors.cardBorder),
                      ),
                      child: const Center(
                        child: Text(
                          'Belum ada job tender B2B yang terbuka saat ini.',
                          style: TextStyle(color: AppColors.textSecondary),
                        ),
                      ),
                    )
                  else
                    ..._openTenders.map((t) {
                      final tid = t['id'].toString();
                      final myBid = _myBidByTender[tid];
                      return Container(
                        margin: const EdgeInsets.only(bottom: 14),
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
                                Expanded(
                                  child: Text(
                                    (t['company_name'] ?? 'Perusahaan')
                                        .toString(),
                                    style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w800,
                                      color: AppColors.goBlueDark,
                                    ),
                                  ),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 9,
                                    vertical: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: AppColors.goPurpleSoft,
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  child: Text(
                                    vehicleCategoryLabel(t['vehicle_variant']),
                                    style: const TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w800,
                                      color: AppColors.goPurple,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Text(
                              (t['title'] ?? '-').toString(),
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '${t['origin_city']} → ${t['dest_city']} • ${t['cargo_category'] ?? 'Logistik'}',
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: AppColors.goGreenDark,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Muatan: ${formatCargoCapacity(t['weight_kg'])} • ${t['volume_m3'] ?? '-'} m³ • ${t['koli_count'] ?? 1} koli',
                              style: const TextStyle(
                                fontSize: 12,
                                color: AppColors.textSecondary,
                              ),
                            ),
                            if ((t['brief'] ?? '').toString().trim().isNotEmpty) ...[
                              const SizedBox(height: 8),
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: AppColors.surfaceBg,
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Text(
                                  t['brief'].toString(),
                                  style: const TextStyle(fontSize: 12),
                                ),
                              ),
                            ],
                            const SizedBox(height: 12),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text(
                                      'Pagu Budget',
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: AppColors.textSecondary,
                                      ),
                                    ),
                                    Text(
                                      formatRupiah(t['target_budget']),
                                      style: const TextStyle(
                                        fontSize: 15.5,
                                        fontWeight: FontWeight.w800,
                                        color: AppColors.textPrimary,
                                      ),
                                    ),
                                  ],
                                ),
                                if (myBid != null)
                                  Chip(
                                    backgroundColor: AppColors.goGreenSoft,
                                    label: Text(
                                      'Bid Anda: ${formatRupiah(myBid['bid_price'])}',
                                      style: const TextStyle(
                                        color: AppColors.goGreenDark,
                                        fontWeight: FontWeight.w800,
                                        fontSize: 12,
                                      ),
                                    ),
                                  )
                                else
                                  FilledButton.icon(
                                    onPressed: () => _showBidDialog(t),
                                    icon: const Icon(
                                      Icons.gavel_rounded,
                                      size: 17,
                                    ),
                                    label: const Text('Ajukan Bid'),
                                  ),
                              ],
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
}
