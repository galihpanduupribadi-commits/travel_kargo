import 'package:flutter/material.dart';
import 'app_theme.dart';

enum CabinLayoutType { mpv, hiace }

/// Widget denah kursi kabin otomatis sesuai jenis mobil di jadwal:
/// - MPV biasa: formasi 2 (1 penumpang kiri + 1 sopir kanan) - 3 - 3 (7 kursi)
/// - HiAce: formasi kabin HiAce (14 kursi)
class CabinSeatPicker extends StatelessWidget {
  final CabinLayoutType layout;
  final String vehicleLabel;
  final Set<String> selectedSeats;
  final Set<String> occupiedSeats;
  final int maxSelectable;
  final ValueChanged<String> onToggleSeat;

  const CabinSeatPicker({
    super.key,
    required this.layout,
    required this.vehicleLabel,
    required this.selectedSeats,
    required this.occupiedSeats,
    required this.maxSelectable,
    required this.onToggleSeat,
  });

  /// Deteksi otomatis apakah kendaraan pada jadwal adalah HiAce.
  static CabinLayoutType detectLayout({
    required String vehicleType,
    required String vehicleName,
  }) {
    final typeLower = vehicleType.trim().toLowerCase();
    final nameLower = vehicleName.trim().toLowerCase();
    if (typeLower == 'minibus' ||
        nameLower.contains('hiace') ||
        nameLower.contains('elf')) {
      return CabinLayoutType.hiace;
    }
    return CabinLayoutType.mpv;
  }

  /// Susunan baris kursi; `null` = lorong/konsol, `'DRV'` = kursi sopir (sebelah kanan).
  static List<List<String?>> rowsForLayout(CabinLayoutType layout) {
    switch (layout) {
      case CabinLayoutType.hiace:
        return const [
          ['1A', null, null, 'DRV'],
          ['2A', '2B', null, '2C'],
          ['3A', '3B', null, '3C'],
          ['4A', '4B', null, '4C'],
          ['5A', '5B', '5C', '5D'],
        ];
      case CabinLayoutType.mpv:
        // Formasi 2 (1 penumpang kiri + 1 sopir kanan) - 3 - 3
        return const [
          ['1A', null, 'DRV'],
          ['2A', '2B', '2C'],
          ['3A', '3B', '3C'],
        ];
    }
  }

  static List<String> allSeatCodes(CabinLayoutType layout) {
    return rowsForLayout(layout)
        .expand((r) => r)
        .where((c) => c != null && c != 'DRV')
        .cast<String>()
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final rows = rowsForLayout(layout);
    final selectedList = selectedSeats.toList()..sort();
    final isHiace = layout == CabinLayoutType.hiace;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surfaceBg,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.cardBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(
                Icons.event_seat_rounded,
                size: 18,
                color: AppColors.goGreen,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isHiace ? 'Denah Kabin HiAce' : 'Denah Kabin MPV (2-3-3)',
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 13.5,
                      ),
                    ),
                    Text(
                      vehicleLabel,
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: AppColors.textSecondary,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: AppColors.goGreenSoft,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  '${selectedSeats.length}/$maxSelectable dipilih',
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: AppColors.goGreenDark,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Legenda status kursi
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _legendDot(Colors.white, AppColors.cardBorder, 'Tersedia'),
              const SizedBox(width: 14),
              _legendDot(AppColors.goGreen, AppColors.goGreen, 'Dipilih'),
              const SizedBox(width: 14),
              _legendDot(
                const Color(0xFFD5DCE0),
                const Color(0xFFD5DCE0),
                'Terisi',
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Visual Badan Kabin Kendaraan
          Container(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: AppColors.cardBorder, width: 1.4),
            ),
            child: Column(
              children: [
                Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.inputFill,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: const Text(
                    'DEPAN • SETIR KANAN',
                    style: TextStyle(
                      fontSize: 9.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.8,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ),
                ...rows.map((row) {
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: row.map((cell) {
                        if (cell == null) {
                          return SizedBox(width: isHiace ? 22 : 52);
                        }
                        if (cell == 'DRV') {
                          return _buildDriverSeat(isHiace: isHiace);
                        }
                        return _buildPassengerSeat(cell, isHiace: isHiace);
                      }).toList(),
                    ),
                  );
                }),
              ],
            ),
          ),

          const SizedBox(height: 10),
          if (selectedList.isNotEmpty)
            Text(
              'Nomor Kursi Dipilih: ${selectedList.join(', ')}',
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w800,
                color: AppColors.goGreenDark,
              ),
              textAlign: TextAlign.center,
            )
          else
            const Text(
              'Ketuk nomor kursi di denah kabin untuk memilih tempat duduk Anda.',
              style: TextStyle(
                fontSize: 11.5,
                color: AppColors.textSecondary,
              ),
              textAlign: TextAlign.center,
            ),
        ],
      ),
    );
  }

  Widget _legendDot(Color fill, Color border, String label) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 13,
          height: 13,
          decoration: BoxDecoration(
            color: fill,
            borderRadius: BorderRadius.circular(4),
            border: Border.all(color: border),
          ),
        ),
        const SizedBox(width: 5),
        Text(
          label,
          style: const TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: AppColors.textSecondary,
          ),
        ),
      ],
    );
  }

  Widget _buildDriverSeat({required bool isHiace}) {
    final size = isHiace ? 44.0 : 50.0;
    return Container(
      width: size,
      height: size,
      margin: const EdgeInsets.symmetric(horizontal: 4),
      decoration: BoxDecoration(
        color: AppColors.darkInk,
        borderRadius: BorderRadius.circular(13),
      ),
      child: const Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.sports_motorsports_rounded, size: 16, color: Colors.white),
          SizedBox(height: 1),
          Text(
            'SOPIR',
            style: TextStyle(
              color: Colors.white,
              fontSize: 8,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPassengerSeat(String code, {required bool isHiace}) {
    final isOccupied = occupiedSeats.contains(code);
    final isSelected = selectedSeats.contains(code);
    final size = isHiace ? 44.0 : 50.0;

    return GestureDetector(
      onTap: isOccupied ? null : () => onToggleSeat(code),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        width: size,
        height: size,
        margin: const EdgeInsets.symmetric(horizontal: 4),
        decoration: BoxDecoration(
          color: isOccupied
              ? const Color(0xFFE2E8EC)
              : (isSelected ? AppColors.goGreen : Colors.white),
          borderRadius: BorderRadius.circular(13),
          border: Border.all(
            color: isOccupied
                ? const Color(0xFFCBD5DC)
                : (isSelected ? AppColors.goGreenDark : AppColors.cardBorder),
            width: isSelected ? 1.7 : 1.2,
          ),
          boxShadow: isSelected
              ? [
                  BoxShadow(
                    color: AppColors.goGreen.withValues(alpha: 0.28),
                    blurRadius: 8,
                    offset: const Offset(0, 3),
                  ),
                ]
              : null,
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              isOccupied
                  ? Icons.close_rounded
                  : Icons.airline_seat_recline_normal_rounded,
              size: isHiace ? 15 : 17,
              color: isOccupied
                  ? AppColors.textSecondary
                  : (isSelected ? Colors.white : AppColors.goGreenDark),
            ),
            Text(
              code,
              style: TextStyle(
                fontSize: isHiace ? 10 : 10.5,
                fontWeight: FontWeight.w800,
                color: isOccupied
                    ? AppColors.textSecondary
                    : (isSelected ? Colors.white : AppColors.textPrimary),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
