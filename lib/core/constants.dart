/// Application-wide constants for MindMetric.
library;

/// Channel labels for the Unicorn Hybrid Black 10-20 montage.
const List<String> kChannelLabels = [
  'Fz', 'C3', 'Cz', 'C4', 'Pz', 'PO7', 'Oz', 'PO8',
];

/// Normalized (0..1) electrode positions on a top-down head diagram.
const Map<String, (double, double)> kElectrodePositions = {
  'Fz':  (0.50, 0.18),
  'C3':  (0.28, 0.38),
  'Cz':  (0.50, 0.36),
  'C4':  (0.72, 0.38),
  'Pz':  (0.50, 0.58),
  'PO7': (0.32, 0.76),
  'Oz':  (0.50, 0.82),
  'PO8': (0.68, 0.76),
};

/// Number of EEG channels on the Unicorn Hybrid Black.
const int kChannelCount = 8;

/// Hardware sampling rate of the Unicorn Hybrid Black.
const int kSampleRate = 250;

/// EEG frequency band definitions (Hz).
const Map<String, (double, double)> kFrequencyBands = {
  'delta': (0.5, 4.0),
  'theta': (4.0, 8.0),
  'alpha': (8.0, 13.0),
  'beta':  (13.0, 30.0),
  'gamma': (30.0, 45.0),
};

/// Display window for live waveforms (seconds).
const double kDisplayWindowSeconds = 5.0;

/// Signal quality polling interval.
const Duration kQualityUpdateInterval = Duration(milliseconds: 100);
