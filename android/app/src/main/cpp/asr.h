#ifndef ASR_H
#define ASR_H

#include <Eigen/Dense>
#include <vector>

using namespace Eigen;

class ASR {
public:
    ASR();
    
    // Calibrate the ASR model using a baseline period of clean EEG data
    // data: C x N matrix (C=channels, N=samples)
    // cutoff: variance multiplier threshold (default: 20.0)
    void calibrate(const MatrixXd& data, double cutoff = 20.0);

    // Process a window of EEG data and reconstruct artifacts
    // window: C x W matrix (C=channels, W=samples)
    // Returns: C x W matrix of cleaned data
    MatrixXd process(const MatrixXd& window);

    bool is_calibrated() const { return calibrated; }

private:
    bool calibrated;
    double variance_cutoff;
    
    // Baseline state matrices
    MatrixXd M;       // Mixing matrix
    MatrixXd M_inv;   // Inverse of mixing matrix
};

#endif // ASR_H
