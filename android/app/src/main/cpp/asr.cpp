#include "asr.h"
#include <iostream>

ASR::ASR() : calibrated(false), variance_cutoff(20.0) {}

void ASR::calibrate(const MatrixXd& data, double cutoff) {
    variance_cutoff = cutoff;
    int channels = data.rows();
    int samples = data.cols();

    if (samples <= 1) return;

    // 1. De-mean data to compute covariance
    MatrixXd centered = data.colwise() - data.rowwise().mean();

    // 2. Compute covariance matrix
    MatrixXd cov = (centered * centered.transpose()) / double(samples - 1);

    // 3. Eigendecomposition
    SelfAdjointEigenSolver<MatrixXd> solver(cov);
    VectorXd D = solver.eigenvalues();
    MatrixXd V = solver.eigenvectors();

    // Ensure eigenvalues are positive
    D = D.cwiseMax(1e-8);

    // 4. Compute Mixing Matrix: M = V * sqrt(D)
    M = V * D.cwiseSqrt().asDiagonal();
    
    // 5. Compute Inverse Mixing Matrix
    M_inv = D.cwiseInverse().cwiseSqrt().asDiagonal() * V.transpose();

    calibrated = true;
}

MatrixXd ASR::process(const MatrixXd& window) {
    if (!calibrated) return window;

    int channels = window.rows();
    int samples = window.cols();

    if (samples <= 1) return window;

    // De-mean window
    VectorXd mean_vec = window.rowwise().mean();
    MatrixXd centered = window.colwise() - mean_vec;

    // Window covariance
    MatrixXd cov = (centered * centered.transpose()) / double(samples - 1);

    // Transform to PCA space using baseline mixing matrix
    MatrixXd cov_pca = M_inv * cov * M_inv.transpose();

    // Eigendecomposition in PCA space
    SelfAdjointEigenSolver<MatrixXd> solver(cov_pca);
    VectorXd D_x = solver.eigenvalues();
    MatrixXd V_x = solver.eigenvectors();

    // Find artifacts (eigenvalues > cutoff)
    MatrixXd P = MatrixXd::Identity(channels, channels);
    bool has_artifact = false;
    for (int i = 0; i < channels; ++i) {
        if (D_x(i) > variance_cutoff) {
            P(i, i) = 0.0; // Reject this component
            has_artifact = true;
        }
    }

    if (!has_artifact) {
        return window; // No reconstruction needed
    }

    // Reconstruct signal
    // Reconstruction matrix: M * V_x * P * V_x^-1 * M^-1
    MatrixXd V_x_inv = V_x.inverse();
    MatrixXd reconstruction_matrix = M * V_x * P * V_x_inv * M_inv;

    // Apply to centered data and re-add mean
    MatrixXd clean_centered = reconstruction_matrix * centered;
    MatrixXd clean_window = clean_centered.colwise() + mean_vec;

    return clean_window;
}
