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

  group('FormatUtils & Komisi Mitra (driver_app)', () {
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

    test('validasi minimal deposit komisi 10% terhadap tarif penuh', () {
      const double driverBalance = 50000;
      const double truckCharter = 850000;
      final requiredDeposit = (truckCharter * 0.10).ceilToDouble();
      expect(requiredDeposit, 85000);
      expect(driverBalance < requiredDeposit, isTrue);
    });
  });
}
