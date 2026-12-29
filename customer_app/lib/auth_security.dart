import 'package:supabase_flutter/supabase_flutter.dart';

class AuthSecurity {
  static final RegExp _emailRegex = RegExp(
    r'^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$',
  );

  static const Set<String> _disposableDomains = {
    'mailinator.com',
    'tempmail.com',
    'temp-mail.org',
    'guerrillamail.com',
    'yopmail.com',
    '10minutemail.com',
    'sharklasers.com',
    'trashmail.com',
    'getnada.com',
    'dispostable.com',
    'maildrop.cc',
    'fakeinbox.com',
    'mohmal.com',
    'throwawaymail.com',
  };

  static const Map<String, String> _commonTypos = {
    'gmai.com': 'gmail.com',
    'gmial.com': 'gmail.com',
    'gmal.com': 'gmail.com',
    'gamil.com': 'gmail.com',
    'gmail.co': 'gmail.com',
    'gmail.con': 'gmail.com',
    'yaho.com': 'yahoo.com',
    'yahooo.com': 'yahoo.com',
    'hotmial.com': 'hotmail.com',
    'outlok.com': 'outlook.com',
  };

  static String? validateEmail(String rawEmail, {bool checkDisposable = false}) {
    final email = rawEmail.trim().toLowerCase();
    if (email.isEmpty) return 'Email wajib diisi.';
    if (!_emailRegex.hasMatch(email)) {
      return 'Format email tidak valid (contoh: nama@gmail.com).';
    }
    final domain = email.split('@').last;
    if (_commonTypos.containsKey(domain)) {
      return 'Domain email "$domain" tampak typo. Maksud Anda "${_commonTypos[domain]}"?';
    }
    if (checkDisposable && _disposableDomains.contains(domain)) {
      return 'Email sementara ($domain) tidak diizinkan. Gunakan email aktif asli Anda.';
    }
    return null;
  }

  static String? validateName(String rawName) {
    final name = rawName.trim();
    if (name.length < 3) {
      return 'Nama lengkap minimal 3 karakter.';
    }
    if (!RegExp(r"^[a-zA-Z\s.,'-]+$").hasMatch(name)) {
      return 'Nama lengkap hanya boleh berisi huruf dan spasi.';
    }
    return null;
  }

  static String? validateIndonesianPhone(String rawPhone) {
    final cleaned = rawPhone.replaceAll(RegExp(r'[\s\-()]'), '');
    if (cleaned.isEmpty) return 'Nomor WhatsApp wajib diisi.';
    final normalized = cleaned.startsWith('+62')
        ? '0${cleaned.substring(3)}'
        : (cleaned.startsWith('62') ? '0${cleaned.substring(2)}' : cleaned);
    if (!RegExp(r'^08[0-9]{8,12}$').hasMatch(normalized)) {
      return 'Nomor WhatsApp tidak valid. Gunakan format Indonesia (contoh: 0812xxxxxxxx).';
    }
    return null;
  }

  static String? validateStrongPassword(String password) {
    if (password.length < 8) {
      return 'Kata sandi minimal 8 karakter.';
    }
    if (!RegExp(r'[A-Z]').hasMatch(password)) {
      return 'Kata sandi wajib mengandung minimal 1 huruf besar (A-Z).';
    }
    if (!RegExp(r'[a-z]').hasMatch(password)) {
      return 'Kata sandi wajib mengandung minimal 1 huruf kecil (a-z).';
    }
    if (!RegExp(r'[0-9]').hasMatch(password)) {
      return 'Kata sandi wajib mengandung minimal 1 angka (0-9).';
    }
    return null;
  }

  static int passwordStrengthScore(String password) {
    int score = 0;
    if (password.length >= 8) score++;
    if (RegExp(r'[A-Z]').hasMatch(password)) score++;
    if (RegExp(r'[a-z]').hasMatch(password)) score++;
    if (RegExp(r'[0-9]').hasMatch(password)) score++;
    if (RegExp(r'[^a-zA-Z0-9]').hasMatch(password)) score++;
    return score;
  }

  static bool isEmailNotConfirmedError(Object error) {
    final msg = error.toString().toLowerCase();
    return msg.contains('email not confirmed') ||
        msg.contains('email_not_confirmed');
  }

  static String friendlyAuthError(Object error) {
    if (error is String) return error;
    final raw = error is AuthException ? error.message : error.toString();
    final lower = raw.toLowerCase();
    if (lower.contains('invalid login credentials')) {
      return 'Email atau kata sandi salah. Periksa kembali data Anda.';
    }
    if (lower.contains('email not confirmed') ||
        lower.contains('email_not_confirmed')) {
      return 'Email belum diverifikasi. Silakan cek kotak masuk/spam email Anda atau kirim ulang kode verifikasi.';
    }
    if (lower.contains('user already registered') ||
        lower.contains('already been registered')) {
      return 'Email ini sudah terdaftar. Silakan masuk atau gunakan fitur Lupa Kata Sandi.';
    }
    if (lower.contains('rate limit') || lower.contains('too many requests')) {
      return 'Terlalu banyak percobaan. Tunggu sebentar lalu coba lagi.';
    }
    if (lower.contains('weak password') || lower.contains('password should be')) {
      return 'Kata sandi terlalu lemah. Gunakan minimal 8 karakter dengan huruf besar, huruf kecil, dan angka.';
    }
    return raw;
  }
}
