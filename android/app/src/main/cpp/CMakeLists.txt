# Native Artifact Subspace Reconstruction (ASR) module, loaded from BrainFlowPlugin.java
# via System.loadLibrary("asr_native"). Reconstructed from the working build configuration.
cmake_minimum_required(VERSION 3.22.1)
project(asr_native CXX)

set(CMAKE_CXX_STANDARD 14)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

add_library(asr_native SHARED
    native-lib.cpp
    asr.cpp)

# Eigen 3.4 (header-only) is expected in ./eigen - see README "Build".
target_include_directories(asr_native PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/eigen)

find_library(log-lib log)
target_link_libraries(asr_native ${log-lib})
