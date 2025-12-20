import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'routes.dart';
import 'theme.dart';
import 'firebase_options.dart';
import 'services/app_navigator.dart';
import 'services/notification_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(
    options: DefaultFirebaseOptions.currentPlatform,
  );
  runApp(const EEGApp());
}

class EEGApp extends StatefulWidget {
  const EEGApp({super.key});

  @override
  State<EEGApp> createState() => _EEGAppState();
}

class _EEGAppState extends State<EEGApp> {
  @override
  void initState() {
    super.initState();
    NotificationService.instance.initialize();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Mind Meter',
      theme: buildAppTheme(),
      initialRoute: Routes.splash,
      routes: Routes.map,
      navigatorKey: AppNavigator.key,
      navigatorObservers: [AppNavigator.observer],
      debugShowCheckedModeBanner: false,
    );
  }
}
