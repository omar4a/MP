import 'dart:math' as math;

/// Feature extraction from 128Hz resampled EEG.
class FeatureExtractor {
  static const List<String> channelNames = ["Fz", "C3", "Cz", "C4", "Pz", "PO7", "Oz", "PO8"];
  static const List<String> bandNames = ["Delta", "Theta", "Alpha", "Beta", "Gamma"];

  static const Map<String, List<double>> freqBands = {
    "Delta": [1.0, 4.0],
    "Theta": [4.0, 8.0],
    "Alpha": [8.0, 14.0],
    "Beta": [14.0, 31.0],
    "Gamma": [31.0, 45.0],
  };

  /// 1D Cooley-Tukey Radix-2 FFT (in-place).
  static void fft(List<double> real, List<double> imag) {
    int n = real.length;
    if ((n & (n - 1)) != 0) throw ArgumentError("FFT length must be a power of 2");

    // Bit-reversal permutation
    int j = 0;
    for (int i = 0; i < n; i++) {
      if (i < j) {
        double tempReal = real[i];
        real[i] = real[j];
        real[j] = tempReal;
        double tempImag = imag[i];
        imag[i] = imag[j];
        imag[j] = tempImag;
      }
      int bit = n >> 1;
      while ((j & bit) != 0) {
        j ^= bit;
        bit >>= 1;
      }
      j ^= bit;
    }

    // Decimation in time
    for (int len = 2; len <= n; len <<= 1) {
      double angle = -2.0 * math.pi / len;
      double wlenReal = math.cos(angle);
      double wlenImag = math.sin(angle);
      int halfLen = len >> 1;
      for (int i = 0; i < n; i += len) {
        double wReal = 1.0;
        double wImag = 0.0;
        for (int k = 0; k < halfLen; k++) {
          int u = i + k;
          int v = i + k + halfLen;
          double tReal = real[v] * wReal - imag[v] * wImag;
          double tImag = real[v] * wImag + imag[v] * wReal;
          real[v] = real[u] - tReal;
          imag[v] = imag[u] - tImag;
          real[u] += tReal;
          imag[u] += tImag;

          double nextWReal = wReal * wlenReal - wImag * wlenImag;
          wImag = wReal * wlenImag + wImag * wlenReal;
          wReal = nextWReal;
        }
      }
    }
  }

  /// Computes Welch PSD for a single channel of 128Hz EEG.
  /// Input: 512 samples (4 seconds at 128Hz).
  /// Output: PSD array of length 65 (representing frequencies 0 to 64 Hz).
  static List<double> welchPsd(List<double> data, {double fs = 128.0}) {
    int nSamples = data.length;
    int segLen = 128;
    int overlap = 64;
    int nfft = 128;
    int nOut = (nfft ~/ 2) + 1; // 65 bins

    // Design periodic Hann window matching SciPy
    List<double> window = List.generate(segLen, (i) {
      return 0.5 - 0.5 * math.cos(2.0 * math.pi * i / segLen);
    });

    double winPowerSum = 0.0;
    for (var w in window) {
      winPowerSum += w * w;
    }

    List<double> psdSum = List.filled(nOut, 0.0);
    int nSegs = 0;

    // Slide window
    for (int start = 0; start <= nSamples - segLen; start += overlap) {
      double segSum = 0.0;
      for (int i = 0; i < segLen; i++) {
        segSum += data[start + i];
      }
      double segMean = segSum / segLen;

      List<double> real = List.generate(segLen, (i) => (data[start + i] - segMean) * window[i]);
      List<double> imag = List.filled(segLen, 0.0);

      fft(real, imag);

      // Compute one-sided periodogram: |X|^2 / (fs * Sum(w^2))
      double norm = fs * winPowerSum;
      for (int k = 0; k < nOut; k++) {
        double magSq = real[k] * real[k] + imag[k] * imag[k];
        double val = magSq / norm;
        if (k > 0 && k < nOut - 1) {
          val *= 2.0; // One-sided double scaling
        }
        psdSum[k] += val;
      }
      nSegs++;
    }

    // Average across segments
    for (int k = 0; k < nOut; k++) {
      psdSum[k] /= nSegs;
    }
    return psdSum;
  }

  /// Integrates a power spectrum over a specific frequency band using trapezoidal rule.
  static double integrateBand(List<double> psd, double lo, double hi) {
    int idxLo = lo.ceil();
    int idxHi = hi.floor();
    if (idxLo > idxHi) return 0.0;

    double sum = 0.0;
    for (int i = idxLo; i < idxHi; i++) {
      sum += 0.5 * (psd[i] + psd[i + 1]);
    }
    return sum;
  }

  /// Computes Differential Entropy (DE) from band power: DE = 0.5 * ln(2 * pi * e * power)
  static double computeDe(double power) {
    const double e = math.e;
    const double pi = math.pi;
    double val = power + 1e-12;
    return 0.5 * math.log(2.0 * pi * e * val);
  }

  /// Extracts the 60-element feature vector from a 512-sample resampled 8-channel EEG window.
  /// Features:
  /// - 40 DE features (8 channels x 5 bands)
  /// - 20 DASM/RASM features (2 pairs x 5 bands x 2 feature types)
  static List<double> extractFeatures(List<List<double>> resampledData) {
    int nChannels = resampledData.length;
    List<List<double>> psds = List.generate(nChannels, (c) => welchPsd(resampledData[c]));

    // Compute powers and DE features
    // Shape: channels x bands
    List<List<double>> deMatrix = List.generate(nChannels, (_) => List.filled(bandNames.length, 0.0));
    for (int c = 0; c < nChannels; c++) {
      for (int b = 0; b < bandNames.length; b++) {
        String bandName = bandNames[b];
        var limits = freqBands[bandName]!;
        double power = integrateBand(psds[c], limits[0], limits[1]);
        deMatrix[c][b] = computeDe(power);
      }
    }

    List<double> features = [];

    // 1. Add 40 DE features (ordered by channel then band)
    for (int c = 0; c < nChannels; c++) {
      for (int b = 0; b < bandNames.length; b++) {
        features.add(deMatrix[c][b]);
      }
    }

    // 2. Add 20 Asymmetry features (DASM & RASM for C3_C4 and PO7_PO8 pairs)
    // Pair map: pair name -> [left_channel_idx, right_channel_idx]
    const Map<String, List<int>> pairs = {
      "C3_C4": [1, 3], // C3=1, C4=3
      "PO7_PO8": [5, 7], // PO7=5, PO8=7
    };

    for (var pairName in ["PO7_PO8", "C3_C4"]) {
      var indices = pairs[pairName]!;
      int leftIdx = indices[0];
      int rightIdx = indices[1];

      for (int b = 0; b < bandNames.length; b++) {
        double deLeft = deMatrix[leftIdx][b];
        double deRight = deMatrix[rightIdx][b];

        double dasm = deLeft - deRight;
        double rasm = deLeft / (deRight == 0.0 ? 1e-12 : deRight);

        features.add(dasm);
        features.add(rasm);
      }
    }

    return features;
  }
}
