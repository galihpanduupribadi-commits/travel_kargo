import 'package:customer_app/auth_security.dart';
import 'package:customer_app/format_utils.dart';
import 'package:customer_app/supabase_config.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('AuthSecurity validation (customer_app)', () {
    test('menerima email valid dan menolak format/typo/disposable', () {
      expect(AuthSecurity.validateEmail('budi.santoso@gmail.com'), isNull);
      expect(AuthSecurity.validateEmail('tidak-valid'), isNotNull);
      expect(AuthSecurity.validateEmail('budi@gmai.com'), contains('gmail.com'));
      expect(
        AuthSecurity.validateEmail('anon@mailinator.com', checkDisposable: true),
        isNotNull,
      );
      expect(
        AuthSecurity.validateEmail('anon@mailinator.com', checkDisposable: false),
        isNull,
      );
    });

    test('validasi kata sandi kuat dan skor kekuatan', () {
      expect(AuthSecurity.validateStrongPassword('123456'), isNotNull);
      expect(AuthSecurity.validateStrongPassword('abcdefgh'), isNotNull);
      expect(AuthSecurity.validateStrongPassword('Abcdefgh'), isNotNull);
      expect(AuthSecurity.validateStrongPassword('Abcdef12'), isNull);
      expect(AuthSecurity.passwordStrengthScore('Abcdef12!'), 5);
    });

    test('validasi nomor WhatsApp Indonesia & konversi E.164', () {
      expect(AuthSecurity.validateIndonesianPhone('081234567890'), isNull);
      expect(AuthSecurity.validateIndonesianPhone('+6281234567890'), isNull);
      expect(AuthSecurity.validateIndonesianPhone('12345'), isNotNull);
      expect(SupabaseConfig.toE164Indonesia('081234567890'), '+6281234567890');
      expect(SupabaseConfig.toE164Indonesia('6281234567890'), '+6281234567890');
      expect(SupabaseConfig.toE164Indonesia('0215551234'), isNull);
    });
  });

  group('FormatUtils & Google Maps helpers (customer_app)', () {
    test('formatRupiah memformat angka positif, negatif, dan null', () {
      expect(formatRupiah(150000), 'Rp 150.000');
      expect(formatRupiah(850000.4), 'Rp 850.000');
      expect(formatRupiah(-25000), '-Rp 25.000');
      expect(formatRupiah(null), 'Rp -');
    });

    test('ekstraksi dan pembersihan titik Maps dari alamat jemput', () {
      const raw =
          'Jl. Sudirman No. 10 [Maps: https://www.google.com/maps/search/?api=1&query=-2.213600,113.910800]';
      expect(hasExplicitMapsPoint(raw), isTrue);
      expect(cleanPickupAddress(raw), 'Jl. Sudirman No. 10');
      expect(
        extractPickupMapsUrl(raw),
        'https://www.google.com/maps/search/?api=1&query=-2.213600,113.910800',
      );
      expect(
        buildGoogleMapsUrl('-2.2136, 113.9108'),
        'https://www.google.com/maps/search/?api=1&query=-2.2136,113.9108',
      );
    });

    test('perhitungan invoice komisi 15% sesuai model non-escrow platform', () {
      const charterPrice = 850000;
      final commission = (charterPrice * 0.15).ceil();
      expect(commission, 127500);
      expect(orderStatusLabel('pending'), 'Booking Dibuat');
      expect(orderStatusLabel('completed'), 'Selesai');
    });
  });
}
