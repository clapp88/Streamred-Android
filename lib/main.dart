import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'services/api_service.dart';
import 'services/push_service.dart';
import 'screens/splash_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp();
  FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
  runApp(const StreamRedApp());
}

class StreamRedApp extends StatelessWidget {
  const StreamRedApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: (_) => ApiService()..loadToken(),
      child: Consumer<ApiService>(
        builder: (context, api, _) {
          WakelockPlus.enable();
          return MaterialApp(
            navigatorKey: appNavigatorKey,
            title: '88 Streams',
            debugShowCheckedModeBanner: false,
            theme: ThemeData(
              brightness: Brightness.dark,
              colorScheme: const ColorScheme.dark(
                  primary: Colors.red, surface: Color(0xFF18181B)),
              scaffoldBackgroundColor: const Color(0xFF0E0E10),
              appBarTheme: const AppBarTheme(
                  backgroundColor: Color(0xFF18181B), elevation: 0),
              bottomNavigationBarTheme: const BottomNavigationBarThemeData(
                backgroundColor: Color(0xFF18181B),
                selectedItemColor: Colors.red,
                unselectedItemColor: Colors.grey,
              ),
            ),
            home: const SplashScreen(),
          );
        },
      ),
    );
  }
}
