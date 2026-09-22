// ignore_for_file: non_constant_identifier_names
import 'dart:math' as math;

/// Matrix and linear algebra utilities in pure Dart.
class MatrixUtils {
  /// Matrix-matrix multiplication: C = A * B.
  static List<List<double>> matmul(List<List<double>> A, List<List<double>> B) {
    int rowsA = A.length;
    int colsA = A[0].length;
    int colsB = B[0].length;

    List<List<double>> C = List.generate(rowsA, (_) => List.filled(colsB, 0.0));
    for (int i = 0; i < rowsA; i++) {
      for (int k = 0; k < colsA; k++) {
        double valA = A[i][k];
        for (int j = 0; j < colsB; j++) {
          C[i][j] += valA * B[k][j];
        }
      }
    }
    return C;
  }

  /// Matrix-vector multiplication: y = A * x.
  static List<double> matmulVec(List<List<double>> A, List<double> x) {
    int rows = A.length;
    int cols = A[0].length;
    List<double> y = List.filled(rows, 0.0);
    for (int i = 0; i < rows; i++) {
      double sum = 0.0;
      for (int j = 0; j < cols; j++) {
        sum += A[i][j] * x[j];
      }
      y[i] = sum;
    }
    return y;
  }

  /// Transpose of a matrix.
  static List<List<double>> transpose(List<List<double>> A) {
    int rows = A.length;
    int cols = A[0].length;
    List<List<double>> AT = List.generate(cols, (_) => List.filled(rows, 0.0));
    for (int i = 0; i < rows; i++) {
      for (int j = 0; j < cols; j++) {
        AT[j][i] = A[i][j];
      }
    }
    return AT;
  }

  /// Computes the covariance matrix for a channel-by-sample matrix X (shape: channels x samples).
  ///
  /// Formula: Cov(X) = 1/(N-1) * (X - mu) * (X - mu)^T
  static List<List<double>> computeCovariance(List<List<double>> X) {
    int channels = X.length;
    int samples = X[0].length;

    // Calculate channel means
    List<double> means = List.filled(channels, 0.0);
    for (int c = 0; c < channels; c++) {
      double sum = 0.0;
      for (int s = 0; s < samples; s++) {
        sum += X[c][s];
      }
      means[c] = sum / samples;
    }

    // Calculate covariance
    List<List<double>> cov = List.generate(channels, (_) => List.filled(channels, 0.0));
    for (int i = 0; i < channels; i++) {
      for (int j = i; j < channels; j++) {
        double sum = 0.0;
        for (int s = 0; s < samples; s++) {
          sum += (X[i][s] - means[i]) * (X[j][s] - means[j]);
        }
        double val = sum / (samples - 1);
        cov[i][j] = val;
        cov[j][i] = val;
      }
    }
    return cov;
  }

  /// Symmetric Matrix Jacobi Eigenvalue Decomposition.
  ///
  /// Computes eigenvalues and eigenvectors for a real symmetric matrix A.
  /// Returns a map: {'eigenvalues': `List<double>`, 'eigenvectors': `List<List<double>>`}.
  static Map<String, dynamic> jacobiEigen(
    List<List<double>> A, {
    int maxIterations = 100,
    double tolerance = 1e-9,
  }) {
    int n = A.length;
    List<List<double>> V = List.generate(n, (i) => List.generate(n, (j) => i == j ? 1.0 : 0.0));
    List<List<double>> ARot = List.generate(n, (i) => List.from(A[i]));

    for (int iter = 0; iter < maxIterations; iter++) {
      // Find the largest off-diagonal element
      int p = 0, q = 1;
      double maxVal = ARot[0][1].abs();
      for (int i = 0; i < n; i++) {
        for (int j = i + 1; j < n; j++) {
          if (ARot[i][j].abs() > maxVal) {
            maxVal = ARot[i][j].abs();
            p = i;
            q = j;
          }
        }
      }

      // Convergence check
      if (maxVal < tolerance) break;

      double ap = ARot[p][p];
      double aq = ARot[q][q];
      double apq = ARot[p][q];

      double tau = (aq - ap) / (2.0 * apq);
      double t;
      if (tau >= 0) {
        t = 1.0 / (tau + math.sqrt(1.0 + tau * tau));
      } else {
        t = -1.0 / (-tau + math.sqrt(1.0 + tau * tau));
      }

      double c = 1.0 / math.sqrt(1.0 + t * t);
      double s = t * c;

      // Rotate A matrix
      List<List<double>> ANext = List.generate(n, (i) => List.from(ARot[i]));
      for (int i = 0; i < n; i++) {
        if (i != p && i != q) {
          ANext[i][p] = c * ARot[i][p] - s * ARot[i][q];
          ANext[p][i] = ANext[i][p];
          ANext[i][q] = c * ARot[i][q] + s * ARot[i][p];
          ANext[q][i] = ANext[i][q];
        }
      }

      ANext[p][p] = c * c * ap - 2.0 * s * c * apq + s * s * aq;
      ANext[q][q] = s * s * ap + 2.0 * s * c * apq + c * c * aq;
      ANext[p][q] = 0.0;
      ANext[q][p] = 0.0;

      ARot = ANext;

      // Update eigenvectors V
      List<List<double>> VNext = List.generate(n, (i) => List.from(V[i]));
      for (int i = 0; i < n; i++) {
        VNext[i][p] = c * V[i][p] - s * V[i][q];
        VNext[i][q] = c * V[i][q] + s * V[i][p];
      }
      V = VNext;
    }

    List<double> eigenvalues = List.generate(n, (i) => ARot[i][i]);
    return {
      'eigenvalues': eigenvalues,
      'eigenvectors': V,
    };
  }

  /// Computes the inverse square root matrix: A^{-1/2} = V * Lambda^{-1/2} * V^T.
  static List<List<double>> inverseSquareRoot(List<List<double>> A) {
    int n = A.length;
    var eigen = jacobiEigen(A);
    List<double> vals = eigen['eigenvalues'];
    List<List<double>> V = eigen['eigenvectors'];

    List<List<double>> LambdaInvSqrt = List.generate(n, (i) => List.filled(n, 0.0));
    for (int i = 0; i < n; i++) {
      // Use pseudo-inverse thresholding to handle singular dimensions (e.g. from CAR)
      if (vals[i] > 1e-5) {
        LambdaInvSqrt[i][i] = 1.0 / math.sqrt(vals[i]);
      } else {
        LambdaInvSqrt[i][i] = 0.0;
      }
    }

    List<List<double>> temp = matmul(V, LambdaInvSqrt);
    List<List<double>> res = matmul(temp, transpose(V));
    return res;
  }
}
