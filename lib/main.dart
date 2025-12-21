import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:provider/provider.dart';
import 'routes.dart';
import 'theme.dart';
import 'firebase_options.dart';
import 'services/app_navigator.dart';
import 'services/notification_service.dart';
import 'services/speech_service.dart';
import 'providers/local_data_provider.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(
    options: DefaultFirebaseOptions.currentPlatform,
  );
  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider(
          create: (_) {
            final provider = LocalDataProvider();
            provider.initialize();
            return provider;
          },
        ),
      ],
      child: const EEGApp(),
    ),
  );
}

class EEGApp extends StatefulWidget {
  const EEGApp({super.key, this.initializeServices = true});

  final bool initializeServices;

  @override
  State<EEGApp> createState() => _EEGAppState();
}

class _EEGAppState extends State<EEGApp> {
  @override
  void initState() {
    super.initState();
    if (widget.initializeServices) {
      NotificationService.instance.initialize();
      SpeechService.instance.initialize();
    }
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
