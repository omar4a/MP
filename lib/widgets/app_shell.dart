import 'package:flutter/material.dart';
import '../core/theme.dart';

/// App shell with bottom navigation and consistent styling.
class AppShell extends StatelessWidget {
  const AppShell({
    super.key,
    required this.body,
    required this.currentIndex,
    required this.onTabChanged,
    this.title,
    this.actions,
  });

  final Widget body;
  final int currentIndex;
  final ValueChanged<int> onTabChanged;
  final String? title;
  final List<Widget>? actions;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: title != null ? AppBar(
        title: Row(
          children: [
            Container(
              width: 8, height: 8,
              decoration: const BoxDecoration(
                gradient: kGradientPrimary,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 10),
            Text(title!),
          ],
        ),
        actions: actions,
      ) : null,
      body: body,
      bottomNavigationBar: NavigationBar(
        selectedIndex: currentIndex,
        onDestinationSelected: onTabChanged,
        height: 65,
        destinations: const [
          NavigationDestination(icon: Icon(Icons.dashboard_rounded), label: 'Home'),
          NavigationDestination(icon: Icon(Icons.sensors_rounded), label: 'Signal'),
          NavigationDestination(icon: Icon(Icons.psychology_rounded), label: 'Mind'),
          NavigationDestination(icon: Icon(Icons.insights_rounded), label: 'Insights'),
          NavigationDestination(icon: Icon(Icons.settings_rounded), label: 'Settings'),
        ],
      ),
    );
  }
}
