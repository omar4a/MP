import 'package:flutter/material.dart';
import '../routes.dart';

class AppScaffold extends StatelessWidget {
  final Widget body;
  final int currentIndex;
  final String title;
  final List<Widget>? actions;

  const AppScaffold({
    super.key,
    required this.body,
    required this.currentIndex,
    required this.title,
    this.actions,
  });

  void _onTap(BuildContext context, int index) {
    switch (index) {
      case 0:
        Navigator.pushReplacementNamed(context, Routes.dashboard);
        break;
      case 1:
        Navigator.pushReplacementNamed(context, Routes.eegMonitor);
        break;
      case 2:
        Navigator.pushReplacementNamed(context, Routes.data);
        break;
      case 3:
        Navigator.pushReplacementNamed(context, Routes.controlPanel);
        break;
      case 4:
        Navigator.pushReplacementNamed(context, Routes.analytics);
        break;
      case 5:
        Navigator.pushReplacementNamed(context, Routes.alerts);
        break;
      case 6:
        Navigator.pushReplacementNamed(context, Routes.settings);
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: Padding(
          padding: const EdgeInsets.all(8.0),
          child: Image.asset('assets/logo.png'),
        ),
        title: Text(title),
        actions: actions,
      ),
      body: body,
      bottomNavigationBar: NavigationBar(
        selectedIndex: currentIndex,
        onDestinationSelected: (i) => _onTap(context, i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.dashboard), label: 'Dashboard'),
          NavigationDestination(icon: Icon(Icons.monitor_heart), label: 'EEG'),
          NavigationDestination(icon: Icon(Icons.auto_fix_high), label: 'DATA'),
          NavigationDestination(icon: Icon(Icons.play_circle), label: 'Control'),
          NavigationDestination(icon: Icon(Icons.bar_chart), label: 'Analytics'),
          NavigationDestination(icon: Icon(Icons.notifications), label: 'Alerts'),
          NavigationDestination(icon: Icon(Icons.settings), label: 'Settings'),
        ],
      ),
    );
  }
}
