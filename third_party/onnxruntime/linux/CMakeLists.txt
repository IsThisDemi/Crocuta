# ONNX Runtime for Linux: no code to compile, just Microsoft's prebuilt
# library (1.30, x64 or arm64), which tool/build_linux.sh downloads here
# with the checksum verified and which ends up in the lib folder next to
# the executable.
cmake_minimum_required(VERSION 3.10)

set(PROJECT_NAME "onnxruntime")
project(${PROJECT_NAME} LANGUAGES CXX)

set(onnxruntime_bundled_libraries
  "${CMAKE_CURRENT_SOURCE_DIR}/libonnxruntime.so.1"
  PARENT_SCOPE
)
