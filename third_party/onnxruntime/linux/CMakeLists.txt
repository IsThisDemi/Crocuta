# ONNX Runtime per Linux: nessun codice da compilare, solo la libreria
# precompilata di Microsoft (1.30, x64 o arm64), che tool/build_linux.sh
# scarica qui con l'impronta controllata e che finisce nella cartella lib
# accanto all'eseguibile.
cmake_minimum_required(VERSION 3.10)

set(PROJECT_NAME "onnxruntime")
project(${PROJECT_NAME} LANGUAGES CXX)

set(onnxruntime_bundled_libraries
  "${CMAKE_CURRENT_SOURCE_DIR}/libonnxruntime.so.1"
  PARENT_SCOPE
)
