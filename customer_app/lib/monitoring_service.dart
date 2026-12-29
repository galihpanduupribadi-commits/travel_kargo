import 'package:flutter/foundation.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Konfigurasi error & performance monitoring via Sentry (free tier).
/// Aktif otomatis saat build/run menyertakan:
///   --dart-define=SENTRY_DSN=https://<key>@o<org>.ingest.sentry.io/<project>
/// Jika SENTRY_DSN kosong, aplikasi tetap berjalan normal tanpa error.
class MonitoringService {
  MonitoringService._();
  static final MonitoringService instance = MonitoringService._();

  static const String sentryDsn = String.fromEnvironment(
    'SENTRY_DSN',
    defaultValue: '',
  );
  static const String appEnv = String.fromEnvironment(
    'APP_ENV',
    defaultValue: 'production',
  );

  bool get isEnabled => sentryDsn.trim().isNotEmpty;

  Future<void> runAppGuarded(
    Future<void> Function() appRunner, {
    required String appName,
  }) async {
    if (!isEnabled) {
      debugPrint('[$appName] Sentry DSN belum diisi (--dart-define=SENTRY_DSN=...), berjalan tanpa Sentry.');
      await appRunner();
      return;
    }

    await SentryFlutter.init(
      (options) {
        options.dsn = sentryDsn.trim();
        options.environment = appEnv;
        options.tracesSampleRate = 0.2;
        options.sendDefaultPii = false;
      },
      appRunner: appRunner,
    );
  }

  void bindAuthListener() {
    if (!isEnabled) return;
    final auth = Supabase.instance.client.auth;
    syncUser(auth.currentUser);
    auth.onAuthStateChange.listen((data) {
      syncUser(data.session?.user);
    });
  }

  void syncUser(User? user) {
    if (!isEnabled) return;
    Sentry.configureScope((scope) {
      if (user == null) {
        scope.setUser(null);
      } else {
        scope.setUser(SentryUser(id: user.id, email: user.email));
      }
    });
  }

  Future<void> captureException(
    Object error,
    StackTrace? stackTrace, {
    String? hint,
  }) async {
    debugPrint('[Monitoring] ${hint ?? 'Error'}: $error');
    if (!isEnabled) return;
    await Sentry.captureException(error, stackTrace: stackTrace);
  }
}
