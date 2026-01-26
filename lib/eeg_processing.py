"""
Real-time EEG signal processing module.

Provides three processing pipelines:
1. Raw - No processing (passthrough)
2. Standard - Traditional filtering (bandpass, notch, baseline removal)
3. GEDAI - Generalized Eigenvalue De-Artifacting Instrument

GEDAI Reference:
Based on "GEDAI: A Generalized Eigenvalue De-Artifacting Instrument for EEG"
https://www.biorxiv.org/content/10.1101/2025.10.04.680449v1
https://github.com/neurotuning/GEDAI-master
"""

import numpy as np
from typing import Optional, Tuple, List
from scipy import linalg
from scipy.signal import butter, filtfilt, iirnotch

try:
    from brainflow.data_filter import DataFilter
    BRAINFLOW_AVAILABLE = True
except ImportError:
    BRAINFLOW_AVAILABLE = False


class StandardFilter:
    """Traditional EEG filtering pipeline."""

    def __init__(
        self,
        sample_rate: float = 250.0,
        lowcut: float = 1.0,
        highcut: float = 45.0,
        notch_freq: float = 50.0,
        notch_q: float = 30.0,
        order: int = 4,
    ):
        """
        Initialize standard filter.

        Args:
            sample_rate: Sampling rate in Hz
            lowcut: High-pass cutoff frequency
            highcut: Low-pass cutoff frequency
            notch_freq: Notch filter center frequency (50/60 Hz for mains)
            notch_q: Notch filter quality factor
            order: Butterworth filter order
        """
        self.sample_rate = sample_rate
        self.lowcut = lowcut
        self.highcut = highcut
        self.notch_freq = notch_freq
        self.notch_q = notch_q
        self.order = order

        # Precompute filter coefficients
        self._compute_coefficients()

    def _compute_coefficients(self):
        """Precompute Butterworth and notch filter coefficients."""
        nyq = self.sample_rate / 2.0

        # Bandpass filter
        low = self.lowcut / nyq
        high = self.highcut / nyq
        # Clamp to valid range
        low = max(0.001, min(low, 0.99))
        high = max(low + 0.001, min(high, 0.999))
        self.b_bp, self.a_bp = butter(self.order, [low, high], btype='band')

        # Notch filter for mains interference
        if self.notch_freq > 0:
            self.b_notch, self.a_notch = iirnotch(
                self.notch_freq, self.notch_q, self.sample_rate
            )
        else:
            self.b_notch, self.a_notch = None, None

    def update_params(
        self,
        sample_rate: Optional[float] = None,
        lowcut: Optional[float] = None,
        highcut: Optional[float] = None,
        notch_freq: Optional[float] = None,
    ):
        """Update filter parameters and recompute coefficients."""
        changed = False
        if sample_rate is not None and sample_rate != self.sample_rate:
            self.sample_rate = sample_rate
            changed = True
        if lowcut is not None and lowcut != self.lowcut:
            self.lowcut = lowcut
            changed = True
        if highcut is not None and highcut != self.highcut:
            self.highcut = highcut
            changed = True
        if notch_freq is not None and notch_freq != self.notch_freq:
            self.notch_freq = notch_freq
            changed = True
        if changed:
            self._compute_coefficients()

    def process(self, data: np.ndarray) -> np.ndarray:
        """
        Apply standard filtering pipeline.

        Args:
            data: EEG data array, shape (n_channels, n_samples)

        Returns:
            Filtered data, same shape as input
        """
        if data.size == 0:
            return data

        # Ensure 2D
        was_1d = data.ndim == 1
        if was_1d:
            data = data.reshape(1, -1)

        # Need minimum samples for filtering
        min_samples = 3 * max(len(self.a_bp), len(self.b_bp))
        if data.shape[1] < min_samples:
            return data.flatten() if was_1d else data

        filtered = np.zeros_like(data)

        for ch in range(data.shape[0]):
            signal = data[ch].astype(np.float64)

            # Remove DC offset (baseline)
            signal = signal - np.mean(signal)

            # Apply bandpass filter
            try:
                signal = filtfilt(self.b_bp, self.a_bp, signal)
            except Exception:
                pass

            # Apply notch filter
            if self.b_notch is not None:
                try:
                    signal = filtfilt(self.b_notch, self.a_notch, signal)
                except Exception:
                    pass

            filtered[ch] = signal

        return filtered.flatten() if was_1d else filtered


class GEDAIFilter:
    """
    GEDAI: Generalized Eigenvalue De-Artifacting Instrument.

    Real-time implementation based on the GEDAI paper and official MATLAB code.
    https://github.com/neurotuning/GEDAI-master

    Key algorithm steps:
    1. Compute data covariance from EEG epoch
    2. Regularize reference covariance: ref_reg = (1-λ)*ref + λ*mean(eig(ref))*I
    3. Solve GEVD: data_cov @ v = λ * ref_cov @ v
    4. Use SENSAI to determine artifact threshold
    5. Project out artifact components, reconstruct clean signal

    The reference covariance represents the expected covariance structure
    of clean brain EEG signals based on forward model (leadfield).
    """

    def __init__(
        self,
        n_channels: int = 8,
        sample_rate: float = 250.0,
        threshold_mode: str = 'auto',  # 'auto-', 'auto', 'auto+'
        regularization_lambda: float = 0.05,  # λ from GEDAI paper
        reference_type: str = 'theoretical',
        noise_multiplier: Optional[float] = None,  # SENSAI noise weight
    ):
        """
        Initialize GEDAI filter.

        Args:
            n_channels: Number of EEG channels
            sample_rate: Sampling rate in Hz
            threshold_mode: Artifact threshold aggressiveness:
                - 'auto-': Conservative (noise_multiplier=6), preserves more signal
                - 'auto': Balanced (noise_multiplier=3)
                - 'auto+': Aggressive (noise_multiplier=1.5), removes more artifacts
            regularization_lambda: Regularization coefficient (0.05 in GEDAI paper)
            reference_type: Type of reference matrix:
                - 'identity_scaled': Scaled identity with spatial correlation
                - 'calibrated': Use calibration data to build reference
                - 'theoretical': Approximate forward model
            noise_multiplier: Override SENSAI noise multiplier (auto-sets from threshold_mode)
        """
        self.n_channels = n_channels
        self.sample_rate = sample_rate
        self.threshold_mode = threshold_mode
        self.regularization_lambda = regularization_lambda
        self.reference_type = reference_type

        # Set noise multiplier based on threshold mode (from GEDAI source)
        if noise_multiplier is not None:
            self.noise_multiplier = noise_multiplier
        elif threshold_mode == 'auto+':
            self.noise_multiplier = 1.5  # Aggressive
        elif threshold_mode == 'auto-':
            self.noise_multiplier = 6.0  # Conservative
        else:
            self.noise_multiplier = 3.0  # Balanced

        # Reference covariance matrix
        self._ref_cov = None
        self._ref_cov_reg = None  # Regularized version

        # Calibration data storage
        self._calibration_samples: List[np.ndarray] = []
        self._is_calibrated = False

        # SENSAI statistics for adaptive thresholding
        self._sensai_history: List[dict] = []
        self._max_history = 50

        # Cached eigendecomposition of reference (for SENSAI)
        self._ref_eigvals = None
        self._ref_eigvecs = None

        # Build initial reference
        self._build_reference_matrix()

    def _build_reference_matrix(self):
        """Build the reference covariance matrix with GEDAI-style regularization."""
        if self.reference_type == 'calibrated' and self._is_calibrated:
            # Use calibration data
            self._ref_cov = self._compute_calibrated_reference()
        elif self.reference_type == 'theoretical':
            # Theoretical forward model (simplified)
            self._ref_cov = self._compute_theoretical_reference()
        else:
            # Default: scaled identity with spatial smoothing
            self._ref_cov = self._compute_identity_scaled_reference()

        # GEDAI-style regularization:
        # ref_cov_reg = (1-λ)*ref_cov + λ*mean(eig(ref_cov))*I
        try:
            eigvals = linalg.eigvalsh(self._ref_cov)
            mean_eig = np.mean(eigvals)
            lam = self.regularization_lambda
            self._ref_cov_reg = (
                (1 - lam) * self._ref_cov +
                lam * mean_eig * np.eye(self.n_channels)
            )
        except Exception:
            # Fallback: simple regularization
            self._ref_cov_reg = self._ref_cov + 1e-6 * np.eye(self.n_channels)

        # Cache eigendecomposition of reference for SENSAI
        try:
            eigvals, eigvecs = linalg.eigh(self._ref_cov_reg)
            # Sort descending
            sort_idx = np.argsort(eigvals)[::-1]
            self._ref_eigvals = eigvals[sort_idx]
            self._ref_eigvecs = eigvecs[:, sort_idx]
        except Exception:
            self._ref_eigvals = np.ones(self.n_channels)
            self._ref_eigvecs = np.eye(self.n_channels)

    def _compute_identity_scaled_reference(self) -> np.ndarray:
        """
        Compute scaled identity reference with spatial correlation structure.

        This approximates the expected covariance of clean EEG by assuming:
        - Each channel contributes equally (identity diagonal)
        - Nearby channels have some correlation (off-diagonal smoothing)
        """
        # Start with identity
        ref = np.eye(self.n_channels)

        # Add spatial correlation (channels closer in index are more correlated)
        # This is a simplification - real EEG has complex spatial structure
        for i in range(self.n_channels):
            for j in range(self.n_channels):
                if i != j:
                    # Exponential decay with channel distance
                    distance = abs(i - j)
                    ref[i, j] = 0.3 * np.exp(-distance / 2.0)

        return ref

    def _compute_theoretical_reference(self) -> np.ndarray:
        """
        Compute theoretical reference based on forward model.

        For 8-channel Unicorn layout, we approximate the expected
        covariance structure from dipole sources in cortex.

        This is a simplified version - real GEDAI uses full BEM leadfield.
        """
        # Simplified: assume common sources create specific correlation patterns
        # Unicorn channels: Fz, C3, Cz, C4, Pz, PO7, Oz, PO8
        # Create approximate expected correlations based on anatomy

        ref = np.eye(self.n_channels)

        # Frontal-central correlation
        if self.n_channels >= 4:
            ref[0, 1] = ref[1, 0] = 0.4  # Fz-C3
            ref[0, 2] = ref[2, 0] = 0.5  # Fz-Cz
            ref[0, 3] = ref[3, 0] = 0.4  # Fz-C4

        # Central correlations
        if self.n_channels >= 4:
            ref[1, 2] = ref[2, 1] = 0.6  # C3-Cz
            ref[2, 3] = ref[3, 2] = 0.6  # Cz-C4
            ref[1, 3] = ref[3, 1] = 0.3  # C3-C4

        # Parietal-occipital correlations
        if self.n_channels >= 8:
            ref[4, 6] = ref[6, 4] = 0.5  # Pz-Oz
            ref[5, 6] = ref[6, 5] = 0.4  # PO7-Oz
            ref[6, 7] = ref[7, 6] = 0.4  # Oz-PO8
            ref[5, 7] = ref[7, 5] = 0.3  # PO7-PO8

        return ref

    def _compute_calibrated_reference(self) -> np.ndarray:
        """Compute reference from calibration data."""
        if not self._calibration_samples:
            return self._compute_identity_scaled_reference()

        # Concatenate all calibration epochs
        all_data = np.hstack(self._calibration_samples)

        # Compute covariance
        all_data = all_data - np.mean(all_data, axis=1, keepdims=True)
        cov = np.cov(all_data)

        if cov.ndim == 0:
            return self._compute_identity_scaled_reference()

        return cov

    def add_calibration_data(self, data: np.ndarray):
        """
        Add calibration data epoch.

        Call this during "clean" signal periods (e.g., eyes closed relaxed).

        Args:
            data: Clean EEG epoch, shape (n_channels, n_samples)
        """
        if data.ndim != 2 or data.shape[0] != self.n_channels:
            return

        self._calibration_samples.append(data.copy())

        # Keep last N epochs
        max_epochs = 20
        if len(self._calibration_samples) > max_epochs:
            self._calibration_samples = self._calibration_samples[-max_epochs:]

    def finish_calibration(self):
        """Finalize calibration and rebuild reference matrix."""
        if self._calibration_samples:
            self._is_calibrated = True
            self.reference_type = 'calibrated'
            self._build_reference_matrix()

    def reset_calibration(self):
        """Reset calibration data."""
        self._calibration_samples = []
        self._is_calibrated = False
        self.reference_type = 'identity_scaled'
        self._build_reference_matrix()

    def _compute_data_covariance(self, data: np.ndarray) -> np.ndarray:
        """Compute covariance matrix of data epoch."""
        # Remove mean
        centered = data - np.mean(data, axis=1, keepdims=True)

        # Compute covariance
        n_samples = centered.shape[1]
        if n_samples < 2:
            return np.eye(self.n_channels)

        cov = (centered @ centered.T) / (n_samples - 1)

        # Regularization
        cov += self.regularization * np.eye(self.n_channels)

        return cov

    def _compute_sensai(
        self,
        cleaned_data: np.ndarray,
        artifact_data: np.ndarray,
    ) -> dict:
        """
        Compute SENSAI (Signal & Noise Subspace Alignment Index).

        Based on GEDAI's SENSAI.m implementation:
        - Computes subspace similarity between data and reference
        - Returns scores for both signal and noise components

        Args:
            cleaned_data: Cleaned EEG data (n_channels, n_samples)
            artifact_data: Artifact/residual data (n_channels, n_samples)

        Returns:
            Dict with signal_similarity, noise_similarity, sensai_score
        """
        try:
            # Use top 3 principal components from reference (as in GEDAI)
            n_components = min(3, self.n_channels)
            ref_pcs = self._ref_eigvecs[:, :n_components]

            # Compute covariance of cleaned signal
            cleaned_centered = cleaned_data - np.mean(cleaned_data, axis=1, keepdims=True)
            if cleaned_centered.shape[1] > 1:
                clean_cov = np.cov(cleaned_centered)
                if clean_cov.ndim == 0:
                    clean_cov = np.array([[clean_cov]])
            else:
                clean_cov = np.eye(self.n_channels)

            # Compute covariance of artifact signal
            artifact_centered = artifact_data - np.mean(artifact_data, axis=1, keepdims=True)
            if artifact_centered.shape[1] > 1:
                artifact_cov = np.cov(artifact_centered)
                if artifact_cov.ndim == 0:
                    artifact_cov = np.array([[artifact_cov]])
            else:
                artifact_cov = np.eye(self.n_channels) * 0.01

            # Get principal components of cleaned data
            clean_eigvals, clean_eigvecs = linalg.eigh(clean_cov)
            sort_idx = np.argsort(clean_eigvals)[::-1]
            clean_pcs = clean_eigvecs[:, sort_idx[:n_components]]

            # Get principal components of artifact data
            artifact_eigvals, artifact_eigvecs = linalg.eigh(artifact_cov)
            sort_idx = np.argsort(artifact_eigvals)[::-1]
            artifact_pcs = artifact_eigvecs[:, sort_idx[:n_components]]

            # Compute subspace angles (principal angles between subspaces)
            # similarity = prod(cos(angles))
            def subspace_similarity(A, B):
                """Compute similarity as product of cosines of principal angles."""
                try:
                    # SVD of A'B gives cosines of principal angles
                    M = A.T @ B
                    _, s, _ = linalg.svd(M, full_matrices=False)
                    # s contains cos(angles), clamp to valid range
                    s = np.clip(s, 0, 1)
                    return np.prod(s) * 100  # Scale to 0-100
                except Exception:
                    return 50.0  # Neutral similarity on error

            signal_similarity = subspace_similarity(clean_pcs, ref_pcs)
            noise_similarity = subspace_similarity(artifact_pcs, ref_pcs)

            # SENSAI score: signal similarity penalized by noise contamination
            sensai_score = signal_similarity - self.noise_multiplier * noise_similarity

            return {
                'signal_similarity': signal_similarity,
                'noise_similarity': noise_similarity,
                'sensai_score': sensai_score,
            }

        except Exception as e:
            return {
                'signal_similarity': 50.0,
                'noise_similarity': 50.0,
                'sensai_score': 0.0,
                'error': str(e),
            }

    def _find_optimal_threshold(self, eigenvalues: np.ndarray) -> Tuple[float, int]:
        """
        Find optimal number of components to keep based on eigenvalue distribution.

        Uses a simple heuristic: find the "knee" in the eigenvalue curve.

        Returns:
            Tuple of (threshold_ratio, n_components_to_keep)
        """
        if len(eigenvalues) < 2:
            return 0.1, len(eigenvalues)

        # Normalize eigenvalues
        sorted_eigs = np.sort(np.abs(eigenvalues))[::-1]
        max_eig = sorted_eigs[0] if sorted_eigs[0] > 0 else 1.0
        normalized = sorted_eigs / max_eig

        # Find knee point using simple ratio method
        ratios = normalized[1:] / (normalized[:-1] + 1e-10)

        # Look for sharp drops in ratio
        for i, r in enumerate(ratios):
            if r < 0.3:  # Significant drop
                n_keep = i + 1
                threshold = normalized[n_keep] if n_keep < len(normalized) else 0.1
                return threshold, n_keep

        # Default: keep all but last component
        n_keep = max(1, len(eigenvalues) - 1)
        return 0.1, n_keep

    def process(self, data: np.ndarray) -> Tuple[np.ndarray, dict]:
        """
        Apply GEDAI artifact removal.

        Based on GEDAI algorithm:
        1. Compute data covariance
        2. Solve GEVD: data_cov @ v = λ * ref_cov_reg @ v
        3. Determine artifact threshold via eigenvalue analysis
        4. Project out artifact components
        5. Compute SENSAI score for quality assessment

        Args:
            data: EEG data array, shape (n_channels, n_samples)

        Returns:
            Tuple of:
                - Cleaned data, same shape as input
                - Info dict with eigenvalues, threshold, SENSAI scores, etc.
        """
        info = {
            'eigenvalues': None,
            'threshold': 0.3,
            'n_artifact_components': 0,
            'n_brain_components': self.n_channels,
            'is_calibrated': self._is_calibrated,
            'sensai': None,
            'threshold_mode': self.threshold_mode,
        }

        if data.size == 0:
            return data, info

        # Ensure correct shape
        was_1d = data.ndim == 1
        if was_1d:
            n_samples = data.shape[0] // self.n_channels
            if n_samples < 2:
                return data, info
            data = data.reshape(self.n_channels, -1)

        if data.shape[0] != self.n_channels:
            return data.flatten() if was_1d else data, info

        n_samples = data.shape[1]
        if n_samples < self.n_channels:
            return data.flatten() if was_1d else data, info

        try:
            # Step 1: Compute data covariance
            data_cov = self._compute_data_covariance(data)

            # Step 2: Generalized Eigenvalue Decomposition
            # Solve: data_cov @ v = λ * ref_cov_reg @ v
            # Uses Cholesky decomposition internally (as in GEDAI)
            try:
                eigenvalues, eigenvectors = linalg.eigh(data_cov, self._ref_cov_reg)
            except linalg.LinAlgError:
                # Fallback if matrices are not positive definite
                eigenvalues, eigenvectors = linalg.eig(
                    linalg.solve(self._ref_cov_reg, data_cov)
                )
                eigenvalues = np.real(eigenvalues)
                eigenvectors = np.real(eigenvectors)

            # Sort by eigenvalue (descending)
            sort_idx = np.argsort(eigenvalues)[::-1]
            eigenvalues = eigenvalues[sort_idx]
            eigenvectors = eigenvectors[:, sort_idx]

            info['eigenvalues'] = eigenvalues.tolist()

            # Step 3: Find optimal threshold
            threshold, n_keep = self._find_optimal_threshold(eigenvalues)
            info['threshold'] = float(threshold)

            # Step 4: Identify artifact components
            # High eigenvalues = brain signal (explains data variance relative to reference)
            # Low eigenvalues = artifacts (don't match reference structure)
            max_eig = np.max(np.abs(eigenvalues))
            if max_eig > 0:
                normalized_eigs = eigenvalues / max_eig
            else:
                normalized_eigs = np.ones_like(eigenvalues)

            # Mark components below threshold as artifacts
            is_brain = normalized_eigs >= threshold
            n_brain = np.sum(is_brain)
            n_artifacts = self.n_channels - n_brain

            # Ensure at least 1 and at most n_channels-1 brain components
            if n_brain == 0:
                is_brain[0] = True
                n_brain = 1
                n_artifacts = self.n_channels - 1
            elif n_brain == self.n_channels:
                is_brain[-1] = False
                n_brain = self.n_channels - 1
                n_artifacts = 1

            info['n_artifact_components'] = int(n_artifacts)
            info['n_brain_components'] = int(n_brain)

            # Step 5: Reconstruct signal keeping only brain components
            W = eigenvectors[:, is_brain]  # Spatial filter (brain components only)

            # Apply spatial filter
            # Project to component space, then back to channel space
            components = W.T @ data  # (n_brain, n_samples)
            cleaned = W @ components  # (n_channels, n_samples)

            # Compute artifact data for SENSAI
            artifact_data = data - cleaned

            # Step 6: Compute SENSAI score
            sensai = self._compute_sensai(cleaned, artifact_data)
            info['sensai'] = sensai

            # Store in history
            self._sensai_history.append({
                'eigenvalues': eigenvalues.copy(),
                'n_artifacts': n_artifacts,
                'sensai': sensai,
            })
            if len(self._sensai_history) > self._max_history:
                self._sensai_history.pop(0)

            return cleaned.flatten() if was_1d else cleaned, info

        except Exception as e:
            # On error, return original data
            info['error'] = str(e)
            return data.flatten() if was_1d else data, info

    def update_params(
        self,
        threshold_mode: Optional[str] = None,
        noise_multiplier: Optional[float] = None,
        n_channels: Optional[int] = None,
        regularization_lambda: Optional[float] = None,
    ):
        """Update GEDAI parameters."""
        rebuild_ref = False

        if threshold_mode is not None and threshold_mode != self.threshold_mode:
            self.threshold_mode = threshold_mode
            # Update noise multiplier based on mode
            if noise_multiplier is None:
                if threshold_mode == 'auto+':
                    self.noise_multiplier = 1.5
                elif threshold_mode == 'auto-':
                    self.noise_multiplier = 6.0
                else:
                    self.noise_multiplier = 3.0

        if noise_multiplier is not None:
            self.noise_multiplier = noise_multiplier

        if regularization_lambda is not None and regularization_lambda != self.regularization_lambda:
            self.regularization_lambda = regularization_lambda
            rebuild_ref = True

        if n_channels is not None and n_channels != self.n_channels:
            self.n_channels = n_channels
            rebuild_ref = True

        if rebuild_ref:
            self._build_reference_matrix()


class EEGProcessor:
    """
    Unified EEG processing pipeline combining all methods.

    Provides three parallel processing streams:
    - raw: Original signal (passthrough)
    - standard: Traditional filtering (bandpass + notch)
    - gedai: GEDAI artifact removal (applied after standard filtering)
    """

    def __init__(
        self,
        n_channels: int = 8,
        sample_rate: float = 250.0,
        # Standard filter params
        lowcut: float = 1.0,
        highcut: float = 45.0,
        notch_freq: float = 50.0,
        # GEDAI params
        gedai_threshold_mode: str = 'auto',  # 'auto-', 'auto', 'auto+'
        gedai_noise_multiplier: Optional[float] = None,
    ):
        """
        Initialize EEG processor.

        Args:
            n_channels: Number of EEG channels
            sample_rate: Sampling rate in Hz
            lowcut: High-pass cutoff for standard filter
            highcut: Low-pass cutoff for standard filter
            notch_freq: Notch frequency for mains removal
            gedai_threshold_mode: GEDAI aggressiveness ('auto-', 'auto', 'auto+')
            gedai_noise_multiplier: Override SENSAI noise multiplier
        """
        self.n_channels = n_channels
        self.sample_rate = sample_rate

        # Initialize filters
        self.standard_filter = StandardFilter(
            sample_rate=sample_rate,
            lowcut=lowcut,
            highcut=highcut,
            notch_freq=notch_freq,
        )

        self.gedai_filter = GEDAIFilter(
            n_channels=n_channels,
            sample_rate=sample_rate,
            threshold_mode=gedai_threshold_mode,
            noise_multiplier=gedai_noise_multiplier,
        )

    def process(self, data: np.ndarray) -> dict:
        """
        Process EEG data through all pipelines.

        Args:
            data: Raw EEG data, shape (n_channels, n_samples)

        Returns:
            Dict with:
                - 'raw': Original data (n_channels, n_samples)
                - 'standard': Standard filtered data
                - 'gedai': GEDAI cleaned data
                - 'gedai_info': GEDAI processing info (eigenvalues, SENSAI, etc.)
        """
        # Ensure 2D
        if data.ndim == 1:
            data = data.reshape(self.n_channels, -1)

        # Raw passthrough
        raw = data.copy()

        # Standard filtering
        standard = self.standard_filter.process(data.copy())

        # GEDAI processing (applied to standard filtered data for best results)
        gedai, gedai_info = self.gedai_filter.process(standard.copy())

        return {
            'raw': raw,
            'standard': standard,
            'gedai': gedai,
            'gedai_info': gedai_info,
        }

    def update_params(
        self,
        sample_rate: Optional[float] = None,
        lowcut: Optional[float] = None,
        highcut: Optional[float] = None,
        notch_freq: Optional[float] = None,
        gedai_threshold_mode: Optional[str] = None,
        gedai_noise_multiplier: Optional[float] = None,
    ):
        """Update processing parameters."""
        if sample_rate is not None:
            self.sample_rate = sample_rate

        self.standard_filter.update_params(
            sample_rate=sample_rate,
            lowcut=lowcut,
            highcut=highcut,
            notch_freq=notch_freq,
        )

        self.gedai_filter.update_params(
            threshold_mode=gedai_threshold_mode,
            noise_multiplier=gedai_noise_multiplier,
        )

    def add_calibration_data(self, data: np.ndarray):
        """Add clean calibration data for GEDAI."""
        self.gedai_filter.add_calibration_data(data)

    def finish_calibration(self):
        """Finalize GEDAI calibration."""
        self.gedai_filter.finish_calibration()

    def reset_calibration(self):
        """Reset GEDAI calibration."""
        self.gedai_filter.reset_calibration()
