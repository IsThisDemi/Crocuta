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
    // ONNX Runtime 1.30, nella cartella lib accanto all'eseguibile (la
    // scarica tool/build_linux.sh): col percorso intero, perche' il nome
    // da solo il caricatore lo cerca nelle cartelle di sistema.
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
