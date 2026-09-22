import 'package:flutter_test/flutter_test.dart';
import 'package:mind_metric/core/models.dart';

void main() {
  group('SessionSummary Serialization Tests', () {
    test('SessionSummary properties and toMap() parity', () {
      final timestamp = DateTime(2026, 6, 21, 12, 0, 0);
      final summary = SessionSummary(
        avgWorkload: 0.85,
        dominantEmotion: 'Relaxed',
        durationSeconds: 120,
        timestamp: timestamp,
        labeledValence: 7,
        labeledArousal: 3,
      );

      expect(summary.avgWorkload, 0.85);
      expect(summary.dominantEmotion, 'Relaxed');
      expect(summary.durationSeconds, 120);
      expect(summary.timestamp, timestamp);
      expect(summary.labeledValence, 7);
      expect(summary.labeledArousal, 3);

      final map = summary.toMap();
      expect(map['avgWorkload'], 0.85);
      expect(map['dominantEmotion'], 'Relaxed');
      expect(map['durationSeconds'], 120);
      expect(map['timestamp'], timestamp.toIso8601String());
      expect(map['labeledValence'], 7);
      expect(map['labeledArousal'], 3);
    });

    test('SessionSummary toMap() handles optional null labels correctly', () {
      final timestamp = DateTime(2026, 6, 21, 12, 0, 0);
      final summary = SessionSummary(
        avgWorkload: -0.23,
        dominantEmotion: 'Sad',
        durationSeconds: 45,
        timestamp: timestamp,
      );

      final map = summary.toMap();
      expect(map.containsKey('labeledValence'), isFalse);
      expect(map.containsKey('labeledArousal'), isFalse);
      expect(map['avgWorkload'], -0.23);
      expect(map['dominantEmotion'], 'Sad');
    });
  });

  group('ASR Calibration Flattening Verification', () {
    test('ASR matrix flat-mapping and reconstruction logic parity', () {
      // 8x8 matrix mock
      final List<List<double>> originalMatrix = List.generate(8, (r) {
        return List.generate(8, (c) => (r * 8 + c).toDouble());
      });

      // Flatten
      List<double> flatMatrix = [];
      for (var row in originalMatrix) {
        flatMatrix.addAll(row);
      }

      expect(flatMatrix.length, 64);
      for (int i = 0; i < 64; i++) {
        expect(flatMatrix[i], i.toDouble());
      }

      // Reshape back
      List<List<double>> reconstructedMatrix = List.generate(8, (r) {
        return List.generate(8, (c) => flatMatrix[r * 8 + c]);
      });

      expect(reconstructedMatrix.length, 8);
      for (int r = 0; r < 8; r++) {
        expect(reconstructedMatrix[r].length, 8);
        for (int c = 0; c < 8; c++) {
          expect(reconstructedMatrix[r][c], originalMatrix[r][c]);
        }
      }
    });
  });
}
