import 'dart:ffi';
import 'dart:io';
import 'package:onnxruntime/src/bindings/onnxruntime_bindings_generated.dart';

final DynamicLibrary _dylib = () {
  if (Platform.isAndroid) {
    return DynamicLibrary.open('libonnxruntime.so');
  }

  if (Platform.isIOS) {
    return DynamicLibrary.process();
  }

  if (Platform.isMacOS) {
    return DynamicLibrary.open('libonnxruntime.1.30.0.dylib');
  }

  if (Platform.isWindows) {
    return DynamicLibrary.open('onnxruntime.dll');
  }

  if (Platform.isLinux) {
    // ONNX Runtime 1.30, in the lib folder next to the executable (it is
    // downloaded by tool/build_linux.sh): with the full path, because the
    // loader looks for the bare name in the system folders.
    final bundled =
        '${File(Platform.resolvedExecutable).parent.path}/lib/libonnxruntime.so.1';
    return DynamicLibrary.open(
      File(bundled).existsSync() ? bundled : 'libonnxruntime.so.1',
    );
  }

  throw UnsupportedError('Unknown platform: ${Platform.operatingSystem}');
}();

/// OnnxRuntime Bindings
final onnxRuntimeBinding = OnnxRuntimeBindings(_dylib);
