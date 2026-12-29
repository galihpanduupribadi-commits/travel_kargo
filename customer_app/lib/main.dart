import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'app_theme.dart';
import 'auth_screen.dart';
import 'chat_notifier.dart';
import 'corporate_b2b_screen.dart';
import 'home_screen.dart';
import 'order_tracking_screen.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await Supabase.initialize(
    url: 'https://vjvvobgqzktuuvqubtvs.supabase.co',
    publishableKey: 'sb_publishable_lCkFhMtiJvfzZldP-gSr7g_DDqOWswG',
  );
  ChatNotifier.instance.init();

  runApp(const CustomerApp());
}

class CustomerApp extends StatelessWidget {
  const CustomerApp({super.key});

  @override
  Widget build(BuildContext context) {
    final queryParams = Uri.base.queryParameters;
    final hasPublicTrack = (queryParams['track'] ?? '').trim().isNotEmpty;
    final session = Supabase.instance.client.auth.currentSession;
    CorporateB2BState.instance.syncFromUser(session?.user);
    final isCorporate = CorporateB2BState.instance.isCorporateAccount;

    return MaterialApp(
      navigatorKey: ChatNotifier.instance.navigatorKey,
      scaffoldMessengerKey: ChatNotifier.instance.scaffoldMessengerKey,
      debugShowCheckedModeBanner: false,
      title: 'Travel & Kargo',
      theme: buildAppTheme(),
      home: hasPublicTrack
          ? OrderTrackingScreen.fromQueryParams(queryParams)
          : (session != null
              ? (isCorporate
                  ? const CorporateB2BScreen(isStandalonePortal: true)
                  : const HomeScreen())
              : const AuthScreen()),
    );
  }
}