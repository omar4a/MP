import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'firebase_service.dart';

/// Service managing cloud telemetry data and synchronization with Firestore.
class TelemetryService {
  FirebaseFirestore get _db => FirebaseFirestore.instance;

  /// Upload a session summary to Firestore.
  Future<void> uploadSessionSummary({
    required String uid,
    required double avgWorkload,
    required String dominantEmotion,
    required int durationSeconds,
    required DateTime timestamp,
    int? labeledValence,
    int? labeledArousal,
  }) async {
    if (!FirebaseService.isFirebaseEnabled) return;

    try {
      final docRef = _db.collection('users').doc(uid).collection('sessions').doc();
      await docRef.set({
        'avgWorkload': avgWorkload,
        'dominantEmotion': dominantEmotion,
        'durationSeconds': durationSeconds,
        'timestamp': Timestamp.fromDate(timestamp),
        if (labeledValence != null) 'labeledValence': labeledValence,
        if (labeledArousal != null) 'labeledArousal': labeledArousal,
      });
      debugPrint('Session summary uploaded to Firestore successfully.');
    } catch (e) {
      debugPrint('Failed to upload session summary: $e');
    }
  }

  /// Upload the ASR calibration matrix (8x8 double matrix) to Firestore.
  Future<void> uploadCalibrationData({
    required String uid,
    required List<List<double>> rInvSqrt,
    double? workloadMu,
    double? workloadSigma,
  }) async {
    if (!FirebaseService.isFirebaseEnabled) return;

    try {
      // Flatten 8x8 matrix to 64 element list for easy storage
      List<double> flatMatrix = [];
      for (var row in rInvSqrt) {
        flatMatrix.addAll(row);
      }

      final docRef = _db.collection('users').doc(uid).collection('calibration').doc('asr');
      await docRef.set({
        'rInvSqrt': flatMatrix,
        if (workloadMu != null) 'workloadMu': workloadMu,
        if (workloadSigma != null) 'workloadSigma': workloadSigma,
        'updatedAt': FieldValue.serverTimestamp(),
      });
      debugPrint('ASR calibration matrix uploaded to Firestore successfully.');
    } catch (e) {
      debugPrint('Failed to upload calibration matrix: $e');
    }
  }

  /// Download the ASR calibration matrix and workload calibration from Firestore.
  /// Returns a map containing 'rInvSqrt' (`List<List<double>>`) and optional 'workloadMu' (double?) and 'workloadSigma' (double?), or null if not found/error.
  Future<Map<String, dynamic>?> downloadCalibrationData({
    required String uid,
  }) async {
    if (!FirebaseService.isFirebaseEnabled) return null;

    try {
      final docRef = _db.collection('users').doc(uid).collection('calibration').doc('asr');
      final doc = await docRef.get();
      if (!doc.exists) return null;

      final data = doc.data();
      if (data == null || data['rInvSqrt'] == null) return null;

      List<dynamic> flatMatrixDynamic = data['rInvSqrt'] as List<dynamic>;
      List<double> flatMatrix = flatMatrixDynamic.map((v) => (v as num).toDouble()).toList();

      if (flatMatrix.length != 64) {
        debugPrint('Downloaded calibration matrix has invalid length: ${flatMatrix.length}');
        return null;
      }

      // Reshape back to 8x8 matrix
      List<List<double>> rInvSqrt = List.generate(8, (r) {
        return List.generate(8, (c) => flatMatrix[r * 8 + c]);
      });

      debugPrint('ASR calibration matrix downloaded from Firestore successfully.');
      return {
        'rInvSqrt': rInvSqrt,
        'workloadMu': data['workloadMu'] != null ? (data['workloadMu'] as num).toDouble() : null,
        'workloadSigma': data['workloadSigma'] != null ? (data['workloadSigma'] as num).toDouble() : null,
      };
    } catch (e) {
      debugPrint('Failed to download calibration matrix: $e');
      return null;
    }
  }

  /// Fetch user's historical sessions from Firestore (up to last 100).
  Future<List<Map<String, dynamic>>> fetchSessionHistory({
    required String uid,
  }) async {
    if (!FirebaseService.isFirebaseEnabled) return [];

    try {
      final querySnapshot = await _db
          .collection('users')
          .doc(uid)
          .collection('sessions')
          .orderBy('timestamp', descending: true)
          .limit(100)
          .get();

      return querySnapshot.docs.map((doc) {
        final data = doc.data();
        data['id'] = doc.id;
        return data;
      }).toList();
    } catch (e) {
      debugPrint('Failed to fetch session history: $e');
      return [];
    }
  }
}
