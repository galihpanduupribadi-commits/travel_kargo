import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'app_theme.dart';
import 'chat_notifier.dart';
import 'driver_auth_screen.dart';
import 'driver_home_screen.dart';
import 'monitoring_service.dart';
import 'push_notification_service.dart';
import 'supabase_config.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await Supabase.initialize(
    url: SupabaseConfig.url,
    publishableKey: SupabaseConfig.publishableKey,
  );
  ChatNotifier.instance.init();

  await MonitoringService.instance.runAppGuarded(
    () async {
      MonitoringService.instance.bindAuthListener();
      await PushNotificationService.instance.init();
      runApp(const DriverApp());
    },
    appName: 'Laju Mitra',
  );
}

class DriverApp extends StatelessWidget {
  const DriverApp({super.key});

  @override
  Widget build(BuildContext context) {
    final session = Supabase.instance.client.auth.currentSession;

    return MaterialApp(
      navigatorKey: ChatNotifier.instance.navigatorKey,
      scaffoldMessengerKey: ChatNotifier.instance.scaffoldMessengerKey,
      debugShowCheckedModeBanner: false,
      title: 'Laju Mitra',
      theme: buildAppTheme(),
      home: session != null ? const DriverHomeScreen() : const DriverAuthScreen(),
    );
  }
}