import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'app_theme.dart';
import 'format_utils.dart';

/// Fitur Job Tender B2B (Sisi Perusahaan / Customer):
/// Kirim brief pengiriman barang/proyek, terima bid harga dari driver-supplier, dan pilih pemenang.
class CargoTenderScreen extends StatefulWidget {
  const CargoTenderScreen({super.key});

  @override
  State<CargoTenderScreen> createState() => _CargoTenderScreenState();
}

class _CargoTenderScreenState extends State<CargoTenderScreen> {
  final _supabase = Supabase.instance.client;
  bool _loading = true;
  bool _isLocalFallback = false;
  List<Map<String, dynamic>> _tenders = [];
  Map<String, List<Map<String, dynamic>>> _bidsByTender = {};

  @override
  void initState() {
    super.initState();
    _loadTenders();
  }

  List<Map<String, dynamic>> _sampleLocalTenders() => [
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
              'Butuh Tronton bak rata + terpal + rantai ikat. Muat di gudang Km 8 pukul 07.00 WIB, bongkar memakai forklift proyek.',
          'status': 'open',
          'created_at': DateTime.now().toIso8601String(),
        },
      ];

  Map<String, List<Map<String, dynamic>>> _sampleLocalBids() => {
        'demo-tender-1': [
          {
            'id': 'demo-bid-1',
            'tender_id': 'demo-tender-1',
            'driver_name': 'Hendra Logistics (Hino 500 Tronton)',
            'vehicle_info': 'Truk Tronton • KH 9912 AB',
            'bid_price': 4450000,
            'eta_note': 'Siap muat jam 06.30, terpal & rantai lengkap',
            'status': 'pending',
          },
          {
            'id': 'demo-bid-2',
            'tender_id': 'demo-tender-1',
            'driver_name': 'CV Maju Angkutan (Fuso Fighter)',
            'vehicle_info': 'Truk Tronton • DA 8821 CD',
            'bid_price': 4650000,
            'eta_note': 'Include 2 helper & surat jalan resmi',
            'status': 'pending',
          },
        ],
      };

  Future<void> _loadTenders() async {
    setState(() => _loading = true);
    final uid = _supabase.auth.currentUser?.id;
    try {
      final tRows = await _supabase
          .from('cargo_tenders')
          .select()
          .eq('customer_id', uid ?? '')
          .order('created_at', ascending: false);
      final tenders = (tRows as List<dynamic>)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();

      final tenderIds = tenders
          .map((t) => t['id']?.toString() ?? '')
          .where((id) => id.isNotEmpty)
          .toList();

      final bidMap = <String, List<Map<String, dynamic>>>{};
      if (tenderIds.isNotEmpty) {
        final bRows = await _supabase
            .from('cargo_tender_bids')
            .select()
            .inFilter('tender_id', tenderIds)
            .order('bid_price', ascending: true);
        for (final raw in (bRows as List<dynamic>)) {
          final b = Map<String, dynamic>.from(raw as Map);
          final tid = b['tender_id']?.toString() ?? '';
          bidMap.putIfAbsent(tid, () => []).add(b);
        }
      }

      if (!mounted) return;
      setState(() {
        _isLocalFallback = false;
        _tenders = tenders;
        _bidsByTender = bidMap;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isLocalFallback = true;
        if (_tenders.isEmpty) {
          _tenders = _sampleLocalTenders();
          _bidsByTender = _sampleLocalBids();
        }
        _loading = false;
      });
    }
  }

  Future<void> _showCreateTenderDialog() async {
    final companyCtrl = TextEditingController(
      text: (_supabase.auth.currentUser?.userMetadata?['full_name'] ?? '')
          .toString(),
    );
    final titleCtrl = TextEditingController();
    final originCtrl = TextEditingController();
    final destCtrl = TextEditingController();
    final weightCtrl = TextEditingController(text: '5000');
    final volumeCtrl = TextEditingController(text: '12');
    final koliCtrl = TextEditingController(text: '50');
    final budgetCtrl = TextEditingController(text: '2500000');
    final briefCtrl = TextEditingController();
    String selectedVariant = 'flatbed_truck';
    String selectedCategory = 'Material Proyek';
    bool saving = false;

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          return Padding(
            padding: EdgeInsets.only(
              left: 20,
              right: 20,
              top: 4,
              bottom: MediaQuery.of(ctx).viewInsets.bottom + 24,
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Buat Brief Job Tender (B2B)',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Kirim kebutuhan pengiriman perusahaan Anda agar driver-supplier mengajukan penawaran harga terbaik.',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: companyCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Nama Perusahaan / Instansi',
                      prefixIcon: Icon(Icons.business_rounded),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: titleCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Judul Tender (Mis: Angkut 15 Ton Semen)',
                      prefixIcon: Icon(Icons.assignment_outlined),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: originCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Kota Muat',
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: destCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Kota Bongkar',
                            isDense: true,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    initialValue: selectedVariant,
                    decoration: const InputDecoration(
                      labelText: 'Sub-Varian Armada Dibutuhkan',
                    ),
                    items: kCargoVariants
                        .map(
                          (v) => DropdownMenuItem(
                            value: v.key,
                            child: Text('${v.title} (${v.subtitle})'),
                          ),
                        )
                        .toList(),
                    onChanged: (v) {
                      if (v != null) setModalState(() => selectedVariant = v);
                    },
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    initialValue: selectedCategory,
                    decoration: const InputDecoration(
                      labelText: 'Kategori Kargo',
                    ),
                    items: const [
                      'Material Proyek',
                      'Barang Dapur / Stok Restoran',
                      'Hewan / Pet Cargo',
                      'Logistik Pabrik / Palet',
                      'Alat Berat / Mesin',
                    ]
                        .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                        .toList(),
                    onChanged: (v) {
                      if (v != null) setModalState(() => selectedCategory = v);
                    },
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: weightCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'Berat (Kg)',
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: TextField(
                          controller: volumeCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'Vol (m³)',
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: TextField(
                          controller: koliCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'Koli',
                            isDense: true,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: budgetCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Target Budget / Pagu (Rp)',
                      prefixIcon: Icon(Icons.payments_outlined),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: briefCtrl,
                    maxLines: 3,
                    decoration: const InputDecoration(
                      labelText: 'Brief / Syarat Pengiriman',
                      hintText:
                          'Contoh: Wajib terpal, bongkar pakai forklift, surat jalan resmi...',
                    ),
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: saving
                        ? null
                        : () async {
                            if (titleCtrl.text.trim().isEmpty ||
                                originCtrl.text.trim().isEmpty ||
                                destCtrl.text.trim().isEmpty) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text(
                                    'Judul tender, kota muat, dan kota bongkar wajib diisi.',
                                  ),
                                ),
                              );
                              return;
                            }
                            setModalState(() => saving = true);
                            final uid = _supabase.auth.currentUser?.id;
                            final payload = {
                              'customer_id': uid,
                              'company_name': companyCtrl.text.trim().isEmpty
                                  ? 'Perusahaan'
                                  : companyCtrl.text.trim(),
                              'title': titleCtrl.text.trim(),
                              'origin_city': originCtrl.text.trim(),
                              'dest_city': destCtrl.text.trim(),
                              'vehicle_variant': selectedVariant,
                              'cargo_category': selectedCategory,
                              'weight_kg':
                                  double.tryParse(weightCtrl.text) ?? 1000,
                              'volume_m3':
                                  double.tryParse(volumeCtrl.text) ?? 4.0,
                              'koli_count': int.tryParse(koliCtrl.text) ?? 1,
                              'target_budget':
                                  double.tryParse(budgetCtrl.text) ?? 0,
                              'brief': briefCtrl.text.trim(),
                              'status': 'open',
                            };

                            if (_isLocalFallback) {
                              setState(() {
                                _tenders.insert(0, {
                                  ...payload,
                                  'id':
                                      'local-${DateTime.now().millisecondsSinceEpoch}',
                                  'created_at':
                                      DateTime.now().toIso8601String(),
                                });
                              });
                              if (ctx.mounted) Navigator.pop(ctx);
                              return;
                            }

                            try {
                              await _supabase
                                  .from('cargo_tenders')
                                  .insert(payload);
                              if (!ctx.mounted) return;
                              Navigator.pop(ctx);
                              await _loadTenders();
                              if (!mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text(
                                    'Job Tender B2B berhasil dipublikasikan ke Mitra Driver!',
                                  ),
                                  backgroundColor: AppColors.goGreenDark,
                                ),
                              );
                            } catch (e) {
                              setModalState(() => saving = false);
                              if (!mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text('Gagal membuat tender: $e'),
                                  backgroundColor: AppColors.danger,
                                ),
                              );
                            }
                          },
                    child: Text(
                      saving ? 'Mempublikasikan...' : 'Publikasikan Job Tender',
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _acceptBid(
    Map<String, dynamic> tender,
    Map<String, dynamic> bid,
  ) async {
    final tenderId = tender['id'].toString();
    final bidId = bid['id'].toString();

    if (_isLocalFallback) {
      setState(() {
        tender['status'] = 'awarded';
        for (final b in (_bidsByTender[tenderId] ?? [])) {
          b['status'] = b['id'] == bidId ? 'accepted' : 'rejected';
        }
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Penawaran ${bid['driver_name']} (${formatRupiah(bid['bid_price'])}) dipilih sebagai pemenang!',
          ),
          backgroundColor: AppColors.goGreenDark,
        ),
      );
      return;
    }

    try {
      await _supabase
          .from('cargo_tender_bids')
          .update({'status': 'accepted'})
          .eq('id', bidId);
      await _supabase
          .from('cargo_tenders')
          .update({'status': 'awarded', 'awarded_bid_id': bidId})
          .eq('id', tenderId);
      await _loadTenders();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Pemenang tender berhasil ditetapkan!'),
          backgroundColor: AppColors.goGreenDark,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Gagal memilih bid: $e'),
          backgroundColor: AppColors.danger,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.surfaceBg,
      appBar: AppBar(
        title: const Text('Job Tender B2B'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _loadTenders,
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _showCreateTenderDialog,
        icon: const Icon(Icons.add_rounded),
        label: const Text('Buat Tender'),
      ),
      body: AppViewport(
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 96),
                children: [
                  if (_isLocalFallback)
                    Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: AppColors.goOrangeSoft,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: AppColors.goOrange.withValues(alpha: 0.4),
                        ),
                      ),
                      child: const Text(
                        'Mode Preview Lokal: tabel `cargo_tenders` belum dibuat di Supabase. Anda tetap bisa simulasi membuat tender & memilih bid di sini.',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  if (_tenders.isEmpty)
                    Container(
                      padding: const EdgeInsets.all(24),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(22),
                        border: Border.all(color: AppColors.cardBorder),
                      ),
                      child: const Column(
                        children: [
                          Icon(
                            Icons.gavel_rounded,
                            size: 40,
                            color: AppColors.goGreen,
                          ),
                          SizedBox(height: 10),
                          Text(
                            'Belum Ada Job Tender B2B',
                            style: TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 15,
                            ),
                          ),
                          SizedBox(height: 4),
                          Text(
                            'Tekan "Buat Tender" untuk mengirim brief pengiriman agar driver-supplier mengajukan penawaran harga.',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 12.5,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    )
                  else
                    ..._tenders.map((t) => _buildTenderCard(t)),
                ],
              ),
      ),
    );
  }

  Widget _buildTenderCard(Map<String, dynamic> t) {
    final tid = t['id'].toString();
    final bids = _bidsByTender[tid] ?? const [];
    final isOpen = (t['status'] ?? 'open').toString() == 'open';
    final variant =
        cargoVariantForType((t['vehicle_variant'] ?? 'flatbed_truck').toString());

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
                  (t['company_name'] ?? 'Perusahaan').toString(),
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: AppColors.goBlueDark,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: isOpen ? AppColors.goGreenSoft : AppColors.goBlueSoft,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  isOpen ? 'OPEN BID' : 'AWARDED',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                    color:
                        isOpen ? AppColors.goGreenDark : AppColors.goBlueDark,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            (t['title'] ?? '-').toString(),
            style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 4),
          Text(
            '${t['origin_city']} → ${t['dest_city']} • ${variant.title} • ${t['cargo_category'] ?? 'Logistik'}',
            style: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: AppColors.goGreenDark,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Muatan: ${formatCargoCapacity(t['weight_kg'])} • ${t['volume_m3'] ?? '-'} m³ • ${t['koli_count'] ?? 1} koli • Pagu: ${formatRupiah(t['target_budget'])}',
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
          const Divider(height: 20),
          Text(
            'Penawaran Driver-Supplier (${bids.length} Bid)',
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
          ),
          const SizedBox(height: 8),
          if (bids.isEmpty)
            const Text(
              'Belum ada penawaran masuk dari mitra sopir.',
              style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
            )
          else
            ...bids.map((b) {
              final accepted = b['status'] == 'accepted';
              return Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: accepted ? AppColors.goGreenSoft : AppColors.surfaceBg,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: accepted ? AppColors.goGreen : AppColors.cardBorder,
                  ),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            (b['driver_name'] ?? 'Mitra Supplier').toString(),
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 13,
                            ),
                          ),
                          if ((b['vehicle_info'] ?? '').toString().isNotEmpty)
                            Text(
                              b['vehicle_info'].toString(),
                              style: const TextStyle(
                                fontSize: 11.5,
                                color: AppColors.textSecondary,
                              ),
                            ),
                          if ((b['eta_note'] ?? '').toString().isNotEmpty)
                            Text(
                              b['eta_note'].toString(),
                              style: const TextStyle(fontSize: 11.5),
                            ),
                          const SizedBox(height: 3),
                          Text(
                            formatRupiah(b['bid_price']),
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 14.5,
                              color: AppColors.goGreenDark,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (isOpen)
                      FilledButton(
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(0, 38),
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                        ),
                        onPressed: () => _acceptBid(t, b),
                        child: const Text('Pilih'),
                      )
                    else if (accepted)
                      const Chip(
                        label: Text('Pemenang'),
                        backgroundColor: AppColors.goGreen,
                        labelStyle: TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }
}
