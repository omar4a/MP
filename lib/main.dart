import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:firebase_auth/firebase_auth.dart';

import 'core/theme.dart';
import 'services/firebase_service.dart';
import 'services/device_service.dart';
import 'services/auth_service.dart';
import 'services/telemetry_service.dart';
import 'state/app_state.dart';
import 'widgets/app_shell.dart';
import 'screens/home_screen.dart';
import 'screens/signal_screen.dart';
import 'screens/mind_screen.dart';
import 'screens/insights_screen.dart';
import 'screens/settings_screen.dart';
import 'screens/auth_screen.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Force dark status bar for immersive feel
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
    systemNavigationBarColor: kSurfaceCard,
    systemNavigationBarIconBrightness: Brightness.light,
  ));

  // Initialize Firebase project core
  await FirebaseService.initialize();

  final deviceService = DeviceService();
  final telemetryService = TelemetryService();
  final authService = AuthService();

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: deviceService),
        Provider.value(value: telemetryService),
        ChangeNotifierProvider.value(value: authService),
        ChangeNotifierProvider(
          create: (_) => AppState(
            deviceService: deviceService,
            authService: authService,
            telemetryService: telemetryService,
          ),
        ),
      ],
      child: const MindMetricApp(),
    ),
  );
}

class MindMetricApp extends StatelessWidget {
  const MindMetricApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'MindMetric',
      theme: buildMindMetricTheme(),
      debugShowCheckedModeBanner: false,
      home: const _AuthGate(),
    );
  }
}

class _AuthGate extends StatelessWidget {
  const _AuthGate();

  @override
  Widget build(BuildContext context) {
    final authService = Provider.of<AuthService>(context);
    return StreamBuilder<User?>(
      stream: authService.authStateChanges,
      builder: (context, snapshot) {
        // If Firebase is initialized and user is logged in, show main screen
        if (snapshot.hasData && snapshot.data != null) {
          return const _MainNavigation();
        }
        // Otherwise, redirect to the Auth Screen
        return const AuthScreen();
      },
    );
  }
}

class _MainNavigation extends StatefulWidget {
  const _MainNavigation();

  @override
  State<_MainNavigation> createState() => _MainNavigationState();
}

class _MainNavigationState extends State<_MainNavigation> {
  int _currentIndex = 0;

  static const _titles = ['MindMetric', 'Signal Quality', 'Mind State', 'Insights', 'Settings'];

  static const _screens = <Widget>[
    HomeScreen(),
    SignalScreen(),
    MindScreen(),
    InsightsScreen(),
    SettingsScreen(),
  ];

  @override
  Widget build(BuildContext context) {
    return AppShell(
      title: _titles[_currentIndex],
      currentIndex: _currentIndex,
      onTabChanged: (index) => setState(() => _currentIndex = index),
      body: AnimatedSwitcher(
        duration: const Duration(milliseconds: 250),
        child: _screens[_currentIndex],
      ),
    );
  }
}
