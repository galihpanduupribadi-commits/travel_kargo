import 'package:flutter/foundation.dart';

/// Konfigurasi Supabase berbasis `--dart-define` agar mudah pisahkan Staging vs Production.
/// Contoh build production:
/// flutter build web --release \
///   --dart-define=SUPABASE_URL=https://xxx.supabase.co \
///   --dart-define=SUPABASE_PUBLISHABLE_KEY=sb_publishable_xxx \
///   --dart-define=APP_REDIRECT_URL=https://mitra.travelkargo.id
class SupabaseConfig {
  static const String url = String.fromEnvironment(
    'SUPABASE_URL',
    defaultValue: 'https://vjvvobgqzktuuvqubtvs.supabase.co',
  );

  static const String publishableKey = String.fromEnvironment(
    'SUPABASE_PUBLISHABLE_KEY',
    defaultValue: 'sb_publishable_lCkFhMtiJvfzZldP-gSr7g_DDqOWswG',
  );

  static const String _envRedirectUrl = String.fromEnvironment(
    'APP_REDIRECT_URL',
    defaultValue: '',
  );

  static String? get redirectUrl {
    if (_envRedirectUrl.isNotEmpty) return _envRedirectUrl;
    if (kIsWeb) return Uri.base.origin;
    return 'travelkargo-driver://auth-callback';
  }

  /// Normalisasi nomor HP Indonesia (08xx -> +628xx) untuk Supabase Phone OTP (E.164).
  static String? toE164Indonesia(String rawPhone) {
    final cleaned = rawPhone.replaceAll(RegExp(r'[\s\-()]'), '');
    if (cleaned.isEmpty) return null;
    if (cleaned.startsWith('+628') && cleaned.length >= 11 && cleaned.length <= 15) {
      return cleaned;
    }
    if (cleaned.startsWith('628') && cleaned.length >= 10 && cleaned.length <= 14) {
      return '+$cleaned';
    }
    if (cleaned.startsWith('08') && cleaned.length >= 10 && cleaned.length <= 14) {
      return '+62${cleaned.substring(1)}';
    }
    return null;
  }
}
