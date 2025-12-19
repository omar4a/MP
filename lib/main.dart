import 'package:flutter/material.dart';
import 'routes.dart';
import 'theme.dart';

void main() {
  runApp(const EEGApp());
}

class EEGApp extends StatelessWidget {
  const EEGApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Mind Meter',
      theme: buildAppTheme(),
      initialRoute: Routes.splash,
      routes: Routes.map,
      debugShowCheckedModeBanner: false,
    );
  }
}