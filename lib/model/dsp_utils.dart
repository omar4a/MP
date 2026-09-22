import 'dart:math' as math;

/// Digital Signal Processing utilities for EEG.
class DspUtils {
  /// Butterworth 4th-order 4-45Hz bandpass filter coefficients (for fs=250Hz).
  static const List<double> bBandpass = [
    0.024761499121632616,
    0.0,
    -0.09904599648653047,
    0.0,
    0.1485689947297957,
    0.0,
    -0.09904599648653047,
    0.0,
    0.024761499121632616
  ];

  static const List<double> aBandpass = [
    1.0,
    -5.017770466754917,
    11.128714965330335,
    -14.514762439300668,
    12.370545624465004,
    -7.0807631092852095,
    2.63214214055699,
    -0.5766847670405328,
    0.05863455038232092
  ];

  /// 50Hz Notch filter coefficients (Q=30, fs=250Hz).
  static const List<double> bNotch = [
    0.9794827609814495,
    -0.6053536376811252,
    0.9794827609814495
  ];

  static const List<double> aNotch = [
    1.0,
    -0.6053536376811252,
    0.958965521962899
  ];

  /// Applies Common Average Reference (CAR) to a raw EEG epoch.
  /// Input: channels x samples. Modifies the input or returns a new list.
  /// Dynamically interpolates bad/noisy channels using symmetric counterparts.
  static List<List<double>> averageReference(List<List<double>> rawData) {
    int channels = rawData.length;
    int samples = rawData[0].length;
    List<List<double>> output = List.generate(channels, (_) => List.filled(samples, 0.0));

    // Identify bad/noisy channels based on window AC RMS
    List<bool> isGood = List.filled(channels, true);
    int goodCount = 0;

    for (int c = 0; c < channels; c++) {
      double sum = 0.0;
      for (int s = 0; s < samples; s++) {
        sum += rawData[c][s];
      }
      double mean = sum / samples;

      double varSum = 0.0;
      for (int s = 0; s < samples; s++) {
        double diff = rawData[c][s] - mean;
        varSum += diff * diff;
      }
      double acRms = math.sqrt(varSum / samples);

      // Exclude channels with excessive noise (AC RMS > 65 uV)
      if (acRms > 65.0) {
        isGood[c] = false;
      } else {
        goodCount++;
      }
    }

    // Fallback: if we don't have at least 3 clean channels, include all channels
    if (goodCount < 3) {
      isGood = List.filled(channels, true);
      goodCount = channels;
    }

    // Create clean raw data copy and interpolate bad channels using clean counterparts
    List<List<double>> cleanRaw = List.generate(channels, (c) => List.from(rawData[c]));
    if (!isGood[0] && isGood[2]) cleanRaw[0] = List.from(cleanRaw[2]); // Fz -> Cz
    if (!isGood[1] && isGood[3]) cleanRaw[1] = List.from(cleanRaw[3]); // C3 -> C4
    if (!isGood[2] && isGood[0]) cleanRaw[2] = List.from(cleanRaw[0]); // Cz -> Fz
    if (!isGood[3] && isGood[1]) cleanRaw[3] = List.from(cleanRaw[1]); // C4 -> C3
    if (!isGood[4] && isGood[2]) cleanRaw[4] = List.from(cleanRaw[2]); // Pz -> Cz
    if (!isGood[5] && isGood[7]) cleanRaw[5] = List.from(cleanRaw[7]); // PO7 -> PO8
    if (!isGood[6] && isGood[4]) cleanRaw[6] = List.from(cleanRaw[4]); // Oz -> Pz
    if (!isGood[7] && isGood[5]) cleanRaw[7] = List.from(cleanRaw[5]); // PO8 -> PO7

    for (int s = 0; s < samples; s++) {
      double sum = 0.0;
      for (int c = 0; c < channels; c++) {
        sum += cleanRaw[c][s];
      }
      double avg = sum / channels;
      for (int c = 0; c < channels; c++) {
        output[c][s] = cleanRaw[c][s] - avg;
      }
    }
    return output;
  }

  /// Direct Form II IIR Filter.
  /// Filters a 1D sequence x using numerator b and denominator a coefficients.
  static List<double> iirFilter(List<double> x, List<double> b, List<double> a) {
    int N = x.length;
    List<double> y = List.filled(N, 0.0);
    int ord = math.max(b.length, a.length);
    List<double> w = List.filled(ord, 0.0);

    for (int n = 0; n < N; n++) {
      double wn = x[n];
      for (int j = 1; j < a.length; j++) {
        wn -= a[j] * w[j];
      }
      wn /= a[0];

      double yn = 0.0;
      for (int i = 0; i < b.length; i++) {
        yn += b[i] * (i == 0 ? wn : w[i]);
      }

      // Shift delay states
      for (int i = ord - 1; i > 1; i--) {
        w[i] = w[i - 1];
      }
      if (ord > 1) {
        w[1] = wn;
      }

      y[n] = yn;
    }
    return y;
  }

  /// Applies Bandpass (4-45Hz) and Notch (50Hz) filters to 8-channel EEG data.
  static List<List<double>> applyFilters(List<List<double>> data) {
    int channels = data.length;
    List<List<double>> filtered = List.generate(channels, (_) => []);
    for (int c = 0; c < channels; c++) {
      // 1. Bandpass filter
      List<double> bp = iirFilter(data[c], bBandpass, aBandpass);
      // 2. Notch filter
      filtered[c] = iirFilter(bp, bNotch, aNotch);
    }
    return filtered;
  }

  /// Resamples a channel's data from 250Hz to 128Hz using linear interpolation.
  /// Input: raw samples (1000 samples for 4 seconds).
  /// Output: target samples (512 samples for 4 seconds).
  static List<double> resampleChannel(List<double> channelData, int targetLen) {
    int origLen = channelData.length;
    List<double> resampled = List.filled(targetLen, 0.0);
    for (int i = 0; i < targetLen; i++) {
      double t = i * (origLen - 1) / (targetLen - 1);
      int idx = t.floor();
      double frac = t - idx;
      if (idx >= origLen - 1) {
        resampled[i] = channelData[origLen - 1];
      } else {
        resampled[i] = channelData[idx] * (1.0 - frac) + channelData[idx + 1] * frac;
      }
    }
    return resampled;
  }

  /// Resamples 8-channel EEG matrix from 250Hz to 128Hz.
  static List<List<double>> resampleEpoch(List<List<double>> epochData, int targetLen) {
    int channels = epochData.length;
    List<List<double>> resampled = List.generate(channels, (_) => []);
    for (int c = 0; c < channels; c++) {
      resampled[c] = resampleChannel(epochData[c], targetLen);
    }
    return resampled;
  }

  /// Z-scores each channel independently.
  static List<List<double>> zScoreEpoch(List<List<double>> epochData) {
    int channels = epochData.length;
    int samples = epochData[0].length;
    List<List<double>> zData = List.generate(channels, (_) => List.filled(samples, 0.0));

    for (int c = 0; c < channels; c++) {
      double sum = 0.0;
      for (int s = 0; s < samples; s++) {
        sum += epochData[c][s];
      }
      double mean = sum / samples;

      double sumSq = 0.0;
      for (int s = 0; s < samples; s++) {
        double diff = epochData[c][s] - mean;
        sumSq += diff * diff;
      }
      // Use standard deviation (population std dev matching numpy ddof=0)
      double variance = sumSq / samples;
      double std = math.sqrt(variance);
      if (std == 0) std = 1e-6;

      for (int s = 0; s < samples; s++) {
        zData[c][s] = (epochData[c][s] - mean) / std;
      }
    }
    return zData;
  }
}
