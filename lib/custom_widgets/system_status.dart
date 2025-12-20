import 'package:flutter/material.dart';

class SystemStatus extends StatelessWidget {
  final bool isStreaming;
  final String? label;
  final String? subtitle;

  const SystemStatus({
    super.key,
    required this.isStreaming,
    this.label,
    this.subtitle,
  });

  String get _label => label ?? (isStreaming ? 'Streaming' : 'Offline');

  IconData get _icon =>
      isStreaming ? Icons.cloud_done : Icons.cloud_off;

  Color _color(BuildContext context) =>
      isStreaming ? Colors.green : Colors.grey;

  @override
  Widget build(BuildContext context) {
    final color = _color(context);
    return Card(
      color: color.withOpacity(0.1),
      child: ListTile(
        leading: Icon(_icon, color: color),
        title: Text(
          'System Status: $_label',
          style: TextStyle(
            fontWeight: FontWeight.bold,
            color: color,
          ),
        ),
        subtitle: subtitle == null ? null : Text(subtitle!),
      ),
    );
  }
}
