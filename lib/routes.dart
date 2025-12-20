import 'package:flutter/material.dart';
import 'screens/splash_screen.dart';
import 'screens/login_screen.dart';
import 'screens/register_screen.dart';
import 'screens/password_recovery_screen.dart';
import 'screens/dashboard_screen.dart';
import 'screens/eeg_monitor_screen.dart';
import 'screens/control_panel_screen.dart';
import 'screens/calibration_screen.dart';
import 'screens/neurofeedback_screen.dart';
import 'screens/analytics_screen.dart';
import 'screens/alerts_screen.dart';
import 'screens/settings_screen.dart';

class Routes {
  static const splash = '/';
  static const login = '/login';
  static const register = '/register';
  static const recover = '/recover';
  static const dashboard = '/dashboard';
  static const eegMonitor = '/eeg-monitor';
  static const controlPanel = '/control-panel';
  static const calibration = '/calibration';
  static const neurofeedback = '/neurofeedback';
  static const analytics = '/analytics';
  static const settings = '/settings';
  static const alerts = '/alerts';

  static Map<String, WidgetBuilder> get map => {
    splash: (context) => const SplashScreen(),
    login: (context) => const LoginScreen(),
    register: (context) => const RegisterScreen(),
    recover: (context) => const PasswordRecoveryScreen(),
    dashboard: (context) => const DashboardScreen(),
    eegMonitor: (context) => const EEGMonitorScreen(),
    controlPanel: (context) => const ControlPanelScreen(),
    calibration: (context) => const CalibrationScreen(),
    neurofeedback: (context) => const NeurofeedbackScreen(),
    analytics: (context) => const AnalyticsScreen(),
    settings: (context) => const SettingsScreen(),
    alerts: (context) => const AlertsScreen()
  };
}
