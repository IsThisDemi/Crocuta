// ignore_for_file: implementation_imports
import 'dart:ffi' as ffi;
import 'dart:io' show File, Platform;

import 'package:flutter/foundation.dart';

import 'package:ffi/ffi.dart';
import 'package:onnxruntime/onnxruntime.dart';
import 'package:onnxruntime/src/bindings/onnxruntime_bindings_generated.dart'
    as bg;

import 'beat_net.dart';
import 'stem_separator.dart';

/// The separation model on ONNX Runtime.
///
/// Tensors are written and read directly in native memory. The package
/// converts them into nested Dart lists, one per dimension: with three
/// million values per block the conversion cost more than the network, and
/// a flat Float32List was even mistaken for a double.
///
/// To be used in an isolate: ONNX Runtime must be initialised in the one
/// it runs in, and a block takes a few hundred milliseconds of computation
/// that on the UI thread would be jank.
class OnnxSpectrogramNet implements SpectrogramNet {
  final OrtSession _session;
  final MdxConfig cfg;
  final String _input;

  OnnxSpectrogramNet._(this._session, this.cfg)
    : _input = _session.inputNames.first;

  /// Loads the model from its bytes.
  factory OnnxSpectrogramNet.fromBytes(
    Uint8List model, [
    MdxConfig cfg = MdxConfig.vocFt,
    String? coremlUnits,
    int? threads,
  ]) {
    OrtEnv.instance.init();
    final options = OrtSessionOptions()
      // About half the cores, for what CoreML leaves to the CPU and for
      // Windows, where the network runs entirely there: the track plays
      // meanwhile and the UI keeps moving.
      ..setIntraOpNumThreads(
        threads ?? (Platform.numberOfProcessors ~/ 2).clamp(2, 8),
      )
      // One block at a time, always: with the dimension left free CoreML
      // rejected the model ("unbounded dimension") and the separation ran
      // entirely on the CPU, often too late for the mix.
      ..addFreeDimensionOverrideByName('batch_size', 1);
    // On Mac and iPhone the model runs with CoreML, on the GPU: with ONNX
    // Runtime 1.30 it is four to five times faster than the CPU (M5 Pro,
    // 30 s of audio: 2.1 s instead of 9.9), with the exact same vocals. The
    // Neural Engine alone, for this model, is as slow as the CPU: "ALL"
    // leaves the choice to CoreML, and it picks the GPU.
    final units =
        coremlUnits ?? (Platform.isMacOS || Platform.isIOS ? 'ALL' : null);
    if (units != null) {
      try {
        options.appendProvider('CoreML', {
          'ModelFormat': 'MLProgram',
          'MLComputeUnits': units,
        });
      } catch (e) {
        // A system without suitable CoreML: the same separation, on the CPU.
        debugPrint('stem: CoreML not available ($e), using the CPU');
      }
    }
    return OnnxSpectrogramNet._(OrtSession.fromBuffer(model, options), cfg);
  }

  @override
  Float32List run(Float32List spec) {
    final shape = [1, 4, cfg.dimF, cfg.dimT];
    final count = spec.length;
    final data = calloc<ffi.Float>(count);
    data.asTypedList(count).setAll(0, spec);
    final input = _tensor(data, count, shape);
    final runOptions = OrtRunOptions();
    try {
      final outputs = _session.run(runOptions, {_input: input});
      final out = outputs.first!;
      try {
        final pp = calloc<ffi.Pointer<ffi.Void>>();
        final status = OrtEnv.instance.ortApiPtr.ref.GetTensorMutableData
            .asFunction<
              bg.OrtStatusPtr Function(
                ffi.Pointer<bg.OrtValue>,
                ffi.Pointer<ffi.Pointer<ffi.Void>>,
              )
            >()(out.ptr, pp);
        OrtStatus.checkOrtStatus(status);
        final result = Float32List.fromList(
          pp.value.cast<ffi.Float>().asTypedList(count),
        );
        calloc.free(pp);
        return result;
      } finally {
        for (final o in outputs) {
          o?.release();
        }
      }
    } finally {
      runOptions.release();
      // It also releases [data]: the tensor owns it.
      input.release();
    }
  }

  static OrtValueTensor _tensor(
    ffi.Pointer<ffi.Float> data,
    int count,
    List<int> shape,
  ) {
    final api = OrtEnv.instance.ortApiPtr.ref;
    final shapePtr = calloc<ffi.Int64>(shape.length);
    shapePtr.asTypedList(shape.length).setAll(0, shape);
    final infoPtr = calloc<ffi.Pointer<bg.OrtMemoryInfo>>();
    var status =
        api.AllocatorGetInfo.asFunction<
          bg.OrtStatusPtr Function(
            ffi.Pointer<bg.OrtAllocator>,
            ffi.Pointer<ffi.Pointer<bg.OrtMemoryInfo>>,
          )
        >()(OrtAllocator.instance.ptr, infoPtr);
    OrtStatus.checkOrtStatus(status);
    final valuePtr = calloc<ffi.Pointer<bg.OrtValue>>();
    status =
        api.CreateTensorWithDataAsOrtValue.asFunction<
          bg.OrtStatusPtr Function(
            ffi.Pointer<bg.OrtMemoryInfo>,
            ffi.Pointer<ffi.Void>,
            int,
            ffi.Pointer<ffi.Int64>,
            int,
            int,
            ffi.Pointer<ffi.Pointer<bg.OrtValue>>,
          )
        >()(
          infoPtr.value,
          data.cast(),
          count * 4,
          shapePtr,
          shape.length,
          ONNXTensorElementDataType.float.value,
          valuePtr,
        );
    OrtStatus.checkOrtStatus(status);
    final tensor = OrtValueTensor(valuePtr.value, data.cast());
    calloc.free(shapePtr);
    calloc.free(infoPtr);
    calloc.free(valuePtr);
    return tensor;
  }

  void release() => _session.release();
}

/// Beat This! on ONNX Runtime: one spectrogram block at a time.
///
/// The frames dimension is fixed at [frames]: in the model it is free, and
/// CoreML rejects an input with no limit. On the Mac it runs with CoreML;
/// elsewhere, and if CoreML does not work, on the CPU: a thirty-second
/// block in about three tenths of a second.
class OnnxBeatNet implements BeatLogitsNet {
  final OrtSession _session;

  @override
  final int frames;

  OnnxBeatNet._(this._session, this.frames);

  /// [coreml] false on iPhone: compiling this model for CoreML has a memory
  /// peak that, added to the rest of the app, made iOS close Crocuta. On
  /// the CPU a track costs a few seconds.
  factory OnnxBeatNet.fromBytes(
    Uint8List model, {
    int frames = beatNetChunk,
    bool coreml = true,
  }) {
    OrtEnv.instance.init();
    final options = OrtSessionOptions()
      ..setIntraOpNumThreads((Platform.numberOfProcessors ~/ 2).clamp(2, 8))
      ..addFreeDimensionOverrideByName('frames', frames);
    if (coreml && (Platform.isMacOS || Platform.isIOS)) {
      try {
        options.appendProvider('CoreML', {
          'ModelFormat': 'MLProgram',
          'MLComputeUnits': 'ALL',
        });
      } catch (e) {
        debugPrint('beats: CoreML not available ($e), using the CPU');
      }
    }
    return OnnxBeatNet._(OrtSession.fromBuffer(model, options), frames);
  }

  @override
  ({Float32List beat, Float32List downbeat}) run(Float32List spect) {
    final count = spect.length;
    final data = calloc<ffi.Float>(count);
    data.asTypedList(count).setAll(0, spect);
    final input = OnnxSpectrogramNet._tensor(data, count, [
      1,
      frames,
      count ~/ frames,
    ]);
    final runOptions = OrtRunOptions();
    try {
      final outputs = _session.run(runOptions, {'spectrogram': input});
      try {
        Float32List read(OrtValue? v) {
          final pp = calloc<ffi.Pointer<ffi.Void>>();
          final status = OrtEnv.instance.ortApiPtr.ref.GetTensorMutableData
              .asFunction<
                bg.OrtStatusPtr Function(
                  ffi.Pointer<bg.OrtValue>,
                  ffi.Pointer<ffi.Pointer<ffi.Void>>,
                )
              >()(v!.ptr, pp);
          OrtStatus.checkOrtStatus(status);
          final r = Float32List.fromList(
            pp.value.cast<ffi.Float>().asTypedList(frames),
          );
          calloc.free(pp);
          return r;
        }

        return (beat: read(outputs[0]), downbeat: read(outputs[1]));
      } finally {
        for (final o in outputs) {
          o?.release();
        }
      }
    } finally {
      runOptions.release();
      input.release();
    }
  }

  void release() => _session.release();
}

/// The network that cuts out a cover's subject (IS-Net, see
/// subject_net.dart), where the system does not do it: Windows. On the CPU,
/// with few threads: one cover at a time, and only once, while the music
/// plays.
class OnnxSubjectNet {
  final OrtSession _session;
  final String _input;

  OnnxSubjectNet._(this._session) : _input = _session.inputNames.first;

  factory OnnxSubjectNet.fromFile(String path) {
    OrtEnv.instance.init();
    final options = OrtSessionOptions()
      ..setIntraOpNumThreads((Platform.numberOfProcessors ~/ 2).clamp(2, 4));
    // From the bytes and not from the path: the package passes it to ONNX
    // Runtime in UTF-8, and on Windows ONNX Runtime wants it in UTF-16. The
    // path arrived mangled, "File doesn't exist", and no cover was cut
    // out.
    return OnnxSubjectNet._(
      OrtSession.fromBuffer(File(path).readAsBytesSync(), options),
    );
  }

  /// From subjectNetInput to how much each pixel is subject, [side]
  /// squared.
  Float32List run(Float32List input, int side) {
    final count = input.length;
    final data = calloc<ffi.Float>(count);
    data.asTypedList(count).setAll(0, input);
    final tensor = OnnxSpectrogramNet._tensor(data, count, [1, 3, side, side]);
    final runOptions = OrtRunOptions();
    try {
      final outputs = _session.run(runOptions, {_input: tensor});
      try {
        final pp = calloc<ffi.Pointer<ffi.Void>>();
        final status = OrtEnv.instance.ortApiPtr.ref.GetTensorMutableData
            .asFunction<
              bg.OrtStatusPtr Function(
                ffi.Pointer<bg.OrtValue>,
                ffi.Pointer<ffi.Pointer<ffi.Void>>,
              )
            >()(outputs.first!.ptr, pp);
        OrtStatus.checkOrtStatus(status);
        final result = Float32List.fromList(
          pp.value.cast<ffi.Float>().asTypedList(side * side),
        );
        calloc.free(pp);
        return result;
      } finally {
        for (final o in outputs) {
          o?.release();
        }
      }
    } finally {
      runOptions.release();
      tensor.release();
    }
  }

  void release() => _session.release();
}
