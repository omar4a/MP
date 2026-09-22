#include <jni.h>
#include <string>
#include "asr.h"

ASR asr_engine;

extern "C" JNIEXPORT void JNICALL
Java_com_neurotech_mind_1metric_BrainFlowPlugin_calibrateASR(
        JNIEnv* env,
        jobject /* this */,
        jdoubleArray flat_data,
        jint channels,
        jint samples) {
    
    jdouble* data_ptr = env->GetDoubleArrayElements(flat_data, nullptr);
    
    // Map to Eigen matrix (column-major by default in Eigen)
    // We assume Java passes data as [ch0_sample0, ch0_sample1..., ch1_sample0...]
    // which corresponds to RowMajor in Eigen, so we need to map and transpose
    // Or if Java passes row-by-row, it's RowMajor.
    // Let's assume Java passes row-major: channels x samples
    MatrixXd calib_data(channels, samples);
    for (int c = 0; c < channels; ++c) {
        for (int s = 0; s < samples; ++s) {
            calib_data(c, s) = data_ptr[c * samples + s];
        }
    }

    env->ReleaseDoubleArrayElements(flat_data, data_ptr, JNI_ABORT);

    // Call calibrate
    asr_engine.calibrate(calib_data, 20.0);
}

extern "C" JNIEXPORT jdoubleArray JNICALL
Java_com_neurotech_mind_1metric_BrainFlowPlugin_processASR(
        JNIEnv* env,
        jobject /* this */,
        jdoubleArray flat_window,
        jint channels,
        jint samples) {

    if (!asr_engine.is_calibrated()) {
        return flat_window; // return as is
    }

    jdouble* data_ptr = env->GetDoubleArrayElements(flat_window, nullptr);
    
    MatrixXd window(channels, samples);
    for (int c = 0; c < channels; ++c) {
        for (int s = 0; s < samples; ++s) {
            window(c, s) = data_ptr[c * samples + s];
        }
    }

    env->ReleaseDoubleArrayElements(flat_window, data_ptr, JNI_ABORT);

    MatrixXd clean_window = asr_engine.process(window);

    jdoubleArray result = env->NewDoubleArray(channels * samples);
    jdouble* result_ptr = env->GetDoubleArrayElements(result, nullptr);

    for (int c = 0; c < channels; ++c) {
        for (int s = 0; s < samples; ++s) {
            result_ptr[c * samples + s] = clean_window(c, s);
        }
    }

    env->ReleaseDoubleArrayElements(result, result_ptr, 0);
    return result;
}

extern "C" JNIEXPORT jboolean JNICALL
Java_com_neurotech_mind_1metric_BrainFlowPlugin_isASRCalibrated(
        JNIEnv* env,
        jobject /* this */) {
    return asr_engine.is_calibrated() ? JNI_TRUE : JNI_FALSE;
}

extern "C" JNIEXPORT void JNICALL
Java_com_neurotech_mind_1metric_BrainFlowPlugin_resetASR(
        JNIEnv* env,
        jobject /* this */) {
    asr_engine = ASR(); // reset
}
