import 'package:flutter/material.dart';
import '../core/theme.dart';
import 'glass_card.dart';

/// Graphical Self-Assessment Manikin (SAM) dialog to collect Valence & Arousal ratings.
class SamDialog extends StatefulWidget {
  const SamDialog({super.key});

  @override
  State<SamDialog> createState() => _SamDialogState();
}

class _SamDialogState extends State<SamDialog> {
  double _valence = 5.0; // Default Neutral (1-9 scale)
  double _arousal = 5.0; // Default Neutral (1-9 scale)

  // Valence labels & emojis (Sad -> Happy)
  String get _valenceEmoji {
    if (_valence < 2.5) return '😞';
    if (_valence < 4.5) return '😐';
    if (_valence < 6.5) return '🙂';
    if (_valence < 8.5) return '😌';
    return '😃';
  }

  String get _valenceLabel {
    if (_valence < 2.5) return 'Sad';
    if (_valence < 4.5) return 'Gloomy';
    if (_valence < 6.5) return 'Neutral';
    if (_valence < 8.5) return 'Pleasant';
    return 'Excited / Happy';
  }

  // Arousal labels & emojis (Calm -> Activated)
  String get _arousalEmoji {
    if (_arousal < 2.5) return '😴';
    if (_arousal < 4.5) return '😌';
    if (_arousal < 6.5) return '😐';
    if (_arousal < 8.5) return '😰';
    return '🤯';
  }

  String get _arousalLabel {
    if (_arousal < 2.5) return 'Sleepy / Tired';
    if (_arousal < 4.5) return 'Calm / Relaxed';
    if (_arousal < 6.5) return 'Neutral';
    if (_arousal < 8.5) return 'Anxious / Alert';
    return 'Highly Excited / Stressed';
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: GlassCard(
        child: Padding(
          padding: const EdgeInsets.all(16.0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header
              Text(
                'Self-Assessment Manikin (SAM)',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: kTextPrimary,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 6),
              const Text(
                'Please self-assess your emotional valence and arousal levels to label the session.',
                style: TextStyle(fontSize: 11, color: kTextMuted),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 24),

              // 1. Valence Section
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Valence (Pleasure)',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: kTextSecondary),
                  ),
                  Row(
                    children: [
                      Text(_valenceEmoji, style: const TextStyle(fontSize: 18)),
                      const SizedBox(width: 6),
                      Text(
                        _valenceLabel,
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: kAccentCyan),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 8),
              SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  activeTrackColor: kAccentCyan,
                  inactiveTrackColor: kBorderSubtle,
                  thumbColor: kAccentCyan,
                  overlayColor: kAccentCyan.withValues(alpha: 0.2),
                  valueIndicatorColor: kAccentCyan,
                  valueIndicatorTextStyle: const TextStyle(color: Colors.white, fontSize: 12),
                ),
                child: Slider(
                  value: _valence,
                  min: 1.0,
                  max: 9.0,
                  divisions: 8,
                  label: _valence.round().toString(),
                  onChanged: (val) => setState(() => _valence = val),
                ),
              ),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 12.0),
                key: ValueKey('valence_labels'),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('Unpleasant (1)', style: TextStyle(fontSize: 9, color: kTextMuted)),
                    Text('Neutral (5)', style: TextStyle(fontSize: 9, color: kTextMuted)),
                    Text('Pleasant (9)', style: TextStyle(fontSize: 9, color: kTextMuted)),
                  ],
                ),
              ),
              const SizedBox(height: 24),

              // 2. Arousal Section
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Arousal (Excitement)',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: kTextSecondary),
                  ),
                  Row(
                    children: [
                      Text(_arousalEmoji, style: const TextStyle(fontSize: 18)),
                      const SizedBox(width: 6),
                      Text(
                        _arousalLabel,
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: kAccentPurple),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 8),
              SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  activeTrackColor: kAccentPurple,
                  inactiveTrackColor: kBorderSubtle,
                  thumbColor: kAccentPurple,
                  overlayColor: kAccentPurple.withValues(alpha: 0.2),
                  valueIndicatorColor: kAccentPurple,
                  valueIndicatorTextStyle: const TextStyle(color: Colors.white, fontSize: 12),
                ),
                child: Slider(
                  value: _arousal,
                  min: 1.0,
                  max: 9.0,
                  divisions: 8,
                  label: _arousal.round().toString(),
                  onChanged: (val) => setState(() => _arousal = val),
                ),
              ),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 12.0),
                key: ValueKey('arousal_labels'),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('Calm/Dull (1)', style: TextStyle(fontSize: 9, color: kTextMuted)),
                    Text('Neutral (5)', style: TextStyle(fontSize: 9, color: kTextMuted)),
                    Text('Excited (9)', style: TextStyle(fontSize: 9, color: kTextMuted)),
                  ],
                ),
              ),
              const SizedBox(height: 28),

              // Action Buttons
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.of(context).pop(),
                      style: OutlinedButton.styleFrom(
                        side: const BorderSide(color: kBorderSubtle),
                        foregroundColor: kTextSecondary,
                      ),
                      child: const Text('Cancel'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ElevatedButton(
                      onPressed: () {
                        Navigator.of(context).pop({
                          'valence': _valence.round(),
                          'arousal': _arousal.round(),
                        });
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: kAccentCyan,
                        foregroundColor: Colors.white,
                      ),
                      child: const Text('Submit'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
