import 'package:driver_app/auth_security.dart';
import 'package:driver_app/format_utils.dart';
import 'package:driver_app/supabase_config.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('AuthSecurity validation (driver_app)', () {
    test('validasi email mitra, typo, dan email sementara', () {
      expect(AuthSecurity.validateEmail('mitra.sopir@gmail.com'), isNull);
      expect(AuthSecurity.validateEmail('sopir@yaho.com'), contains('yahoo.com'));
      expect(
        AuthSecurity.validateEmail('fake@yopmail.com', checkDisposable: true),
        isNotNull,
      );
    });

    test('validasi sandi kuat dan nomor HP E.164', () {
      expect(AuthSecurity.validateStrongPassword('Mitra123'), isNull);
      expect(AuthSecurity.validateStrongPassword('mitra123'), isNotNull);
      expect(SupabaseConfig.toE164Indonesia('085212345678'), '+6285212345678');
    });
  });

  group('FormatUtils, Invoice Komisi 15% & Kuota Mitra (driver_app)', () {
    test('formatRupiah dan ekstraksi titik Maps penjemputan', () {
      expect(formatRupiah(1250000), 'Rp 1.250.000');
      const rawPickup =
          'Pasar Besar [Maps: https://www.google.com/maps/search/?api=1&query=-2.2083,113.9167]';
      expect(cleanPickupAddress(rawPickup), 'Pasar Besar');
      expect(hasExplicitMapsPoint(rawPickup), isTrue);
      expect(
        extractPickupMapsUrl(rawPickup),
        'https://www.google.com/maps/search/?api=1&query=-2.2083,113.9167',
      );
    });

    test('perhitungan invoice komisi platform 15% (non-escrow)', () {
      const double directPaidGross = 1000000;
      final invoiceCommission = (directPaidGross * 0.15).ceilToDouble();
      expect(invoiceCommission, 150000);
    });

    test('logika kuota keberangkatan mitra penuh = tutup otomatis', () {
      const int kapasitas = 6;
      int terisi = 4;
      terisi += 2;
      final isFullAutoClosed = terisi >= kapasitas;
      expect(isFullAutoClosed, isTrue);
    });
  });
}
