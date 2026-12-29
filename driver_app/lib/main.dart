import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'app_theme.dart';
import 'chat_notifier.dart';
import 'driver_auth_screen.dart';
import 'driver_home_screen.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await Supabase.initialize(
    url: 'https://vjvvobgqzktuuvqubtvs.supabase.co',
    publishableKey: 'sb_publishable_lCkFhMtiJvfzZldP-gSr7g_DDqOWswG',
  );
  ChatNotifier.instance.init();

  runApp(const DriverApp());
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
      title: 'Mitra Travel & Kargo',
      theme: buildAppTheme(),
      home: session != null ? const DriverHomeScreen() : const DriverAuthScreen(),
    );
  }
}