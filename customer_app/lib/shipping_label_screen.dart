import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'app_theme.dart';
import 'format_utils.dart';

/// Layar Pratinjau & Cetak Label Stiker Pengiriman (Thermal 100x150mm / PDF) untuk tiap koli.
class ShippingLabelScreen extends StatefulWidget {
  final Map<String, dynamic> order;

  const ShippingLabelScreen({super.key, required this.order});

  @override
  State<ShippingLabelScreen> createState() => _ShippingLabelScreenState();
}

class _ShippingLabelScreenState extends State<ShippingLabelScreen> {
  late int _koliCount;
  bool _printing = false;

  String get _orderId => (widget.order['id'] ?? '').toString();
  String get _shortId =>
      _orderId.length > 8 ? _orderId.substring(0, 8).toUpperCase() : _orderId;
  String get _pickup => cleanAddress(widget.order['pickup_address']);
  String get _dropoff => cleanAddress(widget.order['dropoff_address']);
  String get _desc => (widget.order['item_description'] ?? '').toString().trim();
  bool get _isFragile => _desc.toUpperCase().contains('FRAGILE');
  bool get _hasInsurance => _desc.toLowerCase().contains('asuransi');
  String get _weightLabel =>
      formatCargoCapacity(widget.order['cargo_weight_kg'] ?? 0);

  @override
  void initState() {
    super.initState();
    final koliMatch = RegExp(r'(\d+)\s*koli', caseSensitive: false)
        .firstMatch(_desc);
    _koliCount =
        (int.tryParse(koliMatch?.group(1) ?? '') ?? 1).clamp(1, 50);
  }

  Future<Uint8List> _buildThermalPdf(PdfPageFormat format) async {
    final doc = pw.Document();
    const thermalFormat = PdfPageFormat(
      100 * PdfPageFormat.mm,
      150 * PdfPageFormat.mm,
      marginAll: 6 * PdfPageFormat.mm,
    );

    final route = widget.order['origin_city'] != null &&
            widget.order['dest_city'] != null
        ? '${widget.order['origin_city']} -> ${widget.order['dest_city']}'
        : 'PENGIRIMAN KARGO';
    final service = serviceTypeLabel(widget.order['service_type']);

    for (int i = 1; i <= _koliCount; i++) {
      final qrData = 'TK-$_shortId-KOLI-$i/$_koliCount';
      doc.addPage(
        pw.Page(
          pageFormat: thermalFormat,
          build: (_) {
            return pw.Container(
              decoration: pw.BoxDecoration(
                border: pw.Border.all(color: PdfColors.black, width: 1.5),
              ),
              padding: const pw.EdgeInsets.all(8),
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                children: [
                  pw.Row(
                    mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                    children: [
                      pw.Column(
                        crossAxisAlignment: pw.CrossAxisAlignment.start,
                        children: [
                          pw.Text(
                            'TRAVEL & KARGO',
                            style: pw.TextStyle(
                              fontSize: 13,
                              fontWeight: pw.FontWeight.bold,
                            ),
                          ),
                          pw.Text(
                            service.toUpperCase(),
                            style: const pw.TextStyle(fontSize: 8.5),
                          ),
                        ],
                      ),
                      pw.Container(
                        padding: const pw.EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: const pw.BoxDecoration(
                          color: PdfColors.black,
                        ),
                        child: pw.Text(
                          'KOLI $i / $_koliCount',
                          style: pw.TextStyle(
                            color: PdfColors.white,
                            fontSize: 11,
                            fontWeight: pw.FontWeight.bold,
                          ),
                        ),
                      ),
                    ],
                  ),
                  pw.Divider(thickness: 1.2),
                  pw.Row(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Expanded(
                        child: pw.Column(
                          crossAxisAlignment: pw.CrossAxisAlignment.start,
                          children: [
                            pw.Text(
                              'RESI: #$_shortId',
                              style: pw.TextStyle(
                                fontSize: 11,
                                fontWeight: pw.FontWeight.bold,
                              ),
                            ),
                            pw.SizedBox(height: 3),
                            pw.Text(
                              route,
                              style: pw.TextStyle(
                                fontSize: 10,
                                fontWeight: pw.FontWeight.bold,
                              ),
                            ),
                            pw.SizedBox(height: 4),
                            pw.Text(
                              'Berat: $_weightLabel',
                              style: const pw.TextStyle(fontSize: 9),
                            ),
                            if (_isFragile || _hasInsurance) ...[
                              pw.SizedBox(height: 4),
                              pw.Wrap(
                                spacing: 4,
                                runSpacing: 4,
                                children: [
                                  if (_isFragile)
                                    pw.Container(
                                      padding: const pw.EdgeInsets.symmetric(
                                        horizontal: 5,
                                        vertical: 2,
                                      ),
                                      decoration: pw.BoxDecoration(
                                        border: pw.Border.all(width: 1),
                                      ),
                                      child: pw.Text(
                                        'FRAGILE - JANGAN DIBANTING',
                                        style: pw.TextStyle(
                                          fontSize: 7.5,
                                          fontWeight: pw.FontWeight.bold,
                                        ),
                                      ),
                                    ),
                                  if (_hasInsurance)
                                    pw.Container(
                                      padding: const pw.EdgeInsets.symmetric(
                                        horizontal: 5,
                                        vertical: 2,
                                      ),
                                      decoration: pw.BoxDecoration(
                                        border: pw.Border.all(width: 1),
                                      ),
                                      child: pw.Text(
                                        'ASURANSI AKTIF',
                                        style: pw.TextStyle(
                                          fontSize: 7.5,
                                          fontWeight: pw.FontWeight.bold,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                      pw.SizedBox(width: 6),
                      pw.BarcodeWidget(
                        barcode: pw.Barcode.qrCode(),
                        data: qrData,
                        width: 58,
                        height: 58,
                      ),
                    ],
                  ),
                  pw.Divider(),
                  pw.Text(
                    'ALAMAT MUAT / PENGIRIM:',
                    style: pw.TextStyle(
                      fontSize: 8,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                  pw.Text(
                    _pickup,
                    style: const pw.TextStyle(fontSize: 8.5),
                    maxLines: 2,
                  ),
                  pw.SizedBox(height: 6),
                  pw.Text(
                    'ALAMAT TUJUAN / BONGKAR:',
                    style: pw.TextStyle(
                      fontSize: 8,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                  pw.Text(
                    _dropoff,
                    style: pw.TextStyle(
                      fontSize: 9.5,
                      fontWeight: pw.FontWeight.bold,
                    ),
                    maxLines: 3,
                  ),
                  if (_desc.isNotEmpty) ...[
                    pw.Divider(),
                    pw.Text(
                      'DETAIL MUATAN:',
                      style: pw.TextStyle(
                        fontSize: 8,
                        fontWeight: pw.FontWeight.bold,
                      ),
                    ),
                    pw.Text(
                      _desc,
                      style: const pw.TextStyle(fontSize: 8),
                      maxLines: 4,
                    ),
                  ],
                  pw.Spacer(),
                  pw.Divider(),
                  pw.Row(
                    mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                    children: [
                      pw.Text(
                        'Total: ${formatRupiah(widget.order['total_price'])} (Tunai)',
                        style: pw.TextStyle(
                          fontSize: 8.5,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                      pw.Text(
                        'Koli $i/$_koliCount',
                        style: const pw.TextStyle(fontSize: 8.5),
                      ),
                    ],
                  ),
                ],
              ),
            );
          },
        ),
      );
    }

    return doc.save();
  }

  Future<void> _printLabels() async {
    setState(() => _printing = true);
    try {
      await Printing.layoutPdf(
        name: 'Label_Koli_$_shortId.pdf',
        onLayout: _buildThermalPdf,
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Gagal membuka pratinjau cetak PDF: $e'),
          backgroundColor: AppColors.danger,
        ),
      );
    } finally {
      if (mounted) setState(() => _printing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.surfaceBg,
      appBar: AppBar(
        title: Text('Label Stiker #$_shortId'),
      ),
      bottomNavigationBar: Container(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
        decoration: const BoxDecoration(
          color: Colors.white,
          border: Border(top: BorderSide(color: AppColors.cardBorder)),
        ),
        child: SafeArea(
          top: false,
          child: AppViewport(
            shrinkHeight: true,
            child: FilledButton.icon(
              onPressed: _printing ? null : _printLabels,
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 15),
              ),
              icon: _printing
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.print_rounded, size: 20),
              label: Text(
                'Cetak / Simpan PDF Thermal ($_koliCount Koli)',
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
          ),
        ),
      ),
      body: AppViewport(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            // Pengaturan Jumlah Koli
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: AppColors.cardBorder),
                boxShadow: softCardShadow(),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Jumlah Label Stiker (Koli)',
                        style: TextStyle(fontWeight: FontWeight.w800),
                      ),
                      Text(
                        'Format Thermal 100×150 mm + QR Code',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                  Row(
                    children: [
                      IconButton.outlined(
                        onPressed: _koliCount > 1
                            ? () => setState(() => _koliCount--)
                            : null,
                        icon: const Icon(Icons.remove_rounded, size: 18),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        child: Text(
                          '$_koliCount',
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      IconButton.filled(
                        onPressed: _koliCount < 50
                            ? () => setState(() => _koliCount++)
                            : null,
                        icon: const Icon(Icons.add_rounded, size: 18),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // Pratinjau Stiker di Layar (maks 5 preview agar ringan)
            ...List.generate(_koliCount.clamp(1, 5), (idx) {
              final koliNo = idx + 1;
              return Container(
                margin: const EdgeInsets.only(bottom: 14),
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: AppColors.darkInk, width: 1.6),
                  boxShadow: softCardShadow(),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'TRAVEL & KARGO',
                              style: TextStyle(
                                fontWeight: FontWeight.w900,
                                fontSize: 15,
                                letterSpacing: 0.4,
                              ),
                            ),
                            Text(
                              'THERMAL SHIPPING LABEL',
                              style: TextStyle(
                                fontSize: 10,
                                color: AppColors.textSecondary,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.darkInk,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            'KOLI $koliNo / $_koliCount',
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w800,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const Divider(height: 18, thickness: 1.2),
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'RESI #$_shortId',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 14,
                                ),
                              ),
                              Text(
                                'Berat: $_weightLabel',
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Wrap(
                                spacing: 6,
                                runSpacing: 4,
                                children: [
                                  if (_isFragile)
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 7,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: AppColors.dangerSoft,
                                        borderRadius: BorderRadius.circular(6),
                                        border: Border.all(
                                          color: AppColors.danger,
                                        ),
                                      ),
                                      child: const Text(
                                        'FRAGILE',
                                        style: TextStyle(
                                          color: AppColors.danger,
                                          fontWeight: FontWeight.w900,
                                          fontSize: 10,
                                        ),
                                      ),
                                    ),
                                  if (_hasInsurance)
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 7,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: AppColors.goBlueSoft,
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: const Text(
                                        'ASURANSI',
                                        style: TextStyle(
                                          color: AppColors.goBlueDark,
                                          fontWeight: FontWeight.w900,
                                          fontSize: 10,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            border: Border.all(color: AppColors.cardBorder),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Icon(
                            Icons.qr_code_2_rounded,
                            size: 56,
                            color: AppColors.darkInk,
                          ),
                        ),
                      ],
                    ),
                    const Divider(height: 16),
                    Text(
                      'MUAT: $_pickup',
                      style: const TextStyle(fontSize: 12),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'TUJUAN: $_dropoff',
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w800,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (_desc.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        _desc,
                        style: const TextStyle(
                          fontSize: 11,
                          color: AppColors.textSecondary,
                        ),
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ],
                ),
              );
            }),
            if (_koliCount > 5)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  '+ ${_koliCount - 5} stiker koli lainnya akan otomatis ikut tercetak di file PDF.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.textSecondary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
