// ignore_for_file: implementation_imports
import 'dart:ffi' as ffi;
import 'dart:io' show File, Platform;

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:onnxruntime/onnxruntime.dart';
import 'package:onnxruntime/src/bindings/onnxruntime_bindings_generated.dart'
    as bg;

import 'whisper.dart';

/// Whisper on ONNX Runtime: the encoder and the decoder with the memory of
/// the steps already done (onnx-community's "merged" model).
///
/// To be used in an isolate, like the other nets: a sentence is a few
/// tenths of a second of full compute.
class WhisperNet {
  final OrtSession _encoder;
  final OrtSession _decoder;
  final WhisperTokenizer tokenizer;
  final WhisperConfig config;

  /// The measures of Whisper "small": 80 mel filters, 12 attention heads
  /// of 64. Another model (the "large" ones have 128 and 20) would change them.
  static const _mels = 80, _heads = 12, _headDim = 64;

  WhisperNet._(this._encoder, this._decoder, this.tokenizer, this.config);

  factory WhisperNet.load(String dir) {
    OrtEnv.instance.init();
    final sep = Platform.pathSeparator;
    OrtSessionOptions options() => OrtSessionOptions()
      ..setIntraOpNumThreads((Platform.numberOfProcessors ~/ 2).clamp(2, 8));
    // From bytes and not from the path: on Windows the package passes it to ONNX
    // Runtime in the wrong encoding (see OnnxSubjectNet).
    final encoder = OrtSession.fromBuffer(
      File('$dir${sep}encoder.onnx').readAsBytesSync(),
      options(),
    );
    final decoder = OrtSession.fromBuffer(
      File('$dir${sep}decoder.onnx').readAsBytesSync(),
      options(),
    );
    return WhisperNet._(
      encoder,
      decoder,
      WhisperTokenizer.fromJson(
        File('$dir${sep}tokenizer.json').readAsStringSync(),
      ),
      WhisperConfig.fromJson(
        File('$dir${sep}generation_config.json').readAsStringSync(),
      ),
    );
  }

  /// The sentence in [audio] (mono, 16 kHz).
  String transcribe(Float32List audio, {String? language, String prompt = ''}) {
    final feats = whisperLogMel(audio, mels: _mels);
    final input = _tensor(feats, [1, _mels, feats.length ~/ _mels]);
    final runOptions = OrtRunOptions();
    List<OrtValue?> encoded;
    try {
      encoded = _encoder.run(runOptions, {_encoder.inputNames.first: input});
    } finally {
      input.release();
    }
    final hidden = encoded.first!;
    final session = _DecoderSession(_decoder, hidden);
    try {
      return whisperDecode(
        session.step,
        tokenizer,
        config,
        language: language,
        prompt: prompt,
      );
    } finally {
      session.release();
      for (final o in encoded) {
        o?.release();
      }
      runOptions.release();
    }
  }

  void release() {
    _encoder.release();
    _decoder.release();
  }
}

/// The decoder steps over a sentence: it keeps the memory (the attention
/// keys and values) from one step to the next, without copying it.
class _DecoderSession {
  final OrtSession _decoder;
  final OrtValue _hidden;
  final Map<String, OrtValue> _past = {};
  final _runOptions = OrtRunOptions();
  bool _first = true;

  _DecoderSession(this._decoder, this._hidden) {
    // Before the first step the memory is empty: length zero.
    for (final name in _decoder.inputNames) {
      if (name.startsWith('past_key_values.')) {
        _past[name] = _tensor(Float32List(0), [
          1,
          WhisperNet._heads,
          0,
          WhisperNet._headDim,
        ]);
      }
    }
  }

  Float32List step(List<int> tokens) {
    final ids = _int64Tensor(tokens);
    final branch = _boolTensor(!_first);
    final inputs = <String, OrtValue>{
      'input_ids': ids,
      'encoder_hidden_states': _hidden,
      'use_cache_branch': branch,
      ..._past,
    };
    final names = _decoder.outputNames;
    final outputs = _decoder.run(_runOptions, inputs);
    ids.release();
    branch.release();
    try {
      final logits = outputs[names.indexOf('logits')]!;
      final count = _elementCount(logits);
      final vocab = count ~/ tokens.length;
      final data = _data(logits);
      final last = Float32List.fromList(
        data.asTypedList(count).sublist(count - vocab),
      );
      for (var i = 0; i < names.length; i++) {
        final name = names[i];
        if (!name.startsWith('present.')) continue;
        final past = name.replaceFirst('present.', 'past_key_values.');
        // The audio memory is computed at the first step and then stays: in the
        // later steps the decoder returns it unchanged, and it is thrown away.
        if (!_first && name.contains('.encoder.')) {
          outputs[i]?.release();
          outputs[i] = null;
          continue;
        }
        _past.remove(past)?.release();
        _past[past] = outputs[i]!;
        outputs[i] = null;
      }
      _first = false;
      return last;
    } finally {
      for (final o in outputs) {
        o?.release();
      }
    }
  }

  void release() {
    for (final v in _past.values) {
      v.release();
    }
    _past.clear();
    _runOptions.release();
  }
}

bg.OrtApi get _api => OrtEnv.instance.ortApiPtr.ref;

ffi.Pointer<ffi.Float> _data(OrtValue value) {
  final pp = calloc<ffi.Pointer<ffi.Void>>();
  try {
    final status =
        _api.GetTensorMutableData.asFunction<
          bg.OrtStatusPtr Function(
            ffi.Pointer<bg.OrtValue>,
            ffi.Pointer<ffi.Pointer<ffi.Void>>,
          )
        >()(value.ptr, pp);
    OrtStatus.checkOrtStatus(status);
    return pp.value.cast<ffi.Float>();
  } finally {
    calloc.free(pp);
  }
}

int _elementCount(OrtValue value) {
  final info = calloc<ffi.Pointer<bg.OrtTensorTypeAndShapeInfo>>();
  final count = calloc<ffi.Size>();
  try {
    var status =
        _api.GetTensorTypeAndShape.asFunction<
          bg.OrtStatusPtr Function(
            ffi.Pointer<bg.OrtValue>,
            ffi.Pointer<ffi.Pointer<bg.OrtTensorTypeAndShapeInfo>>,
          )
        >()(value.ptr, info);
    OrtStatus.checkOrtStatus(status);
    status =
        _api.GetTensorShapeElementCount.asFunction<
          bg.OrtStatusPtr Function(
            ffi.Pointer<bg.OrtTensorTypeAndShapeInfo>,
            ffi.Pointer<ffi.Size>,
          )
        >()(info.value, count);
    OrtStatus.checkOrtStatus(status);
    _api.ReleaseTensorTypeAndShapeInfo.asFunction<
      void Function(ffi.Pointer<bg.OrtTensorTypeAndShapeInfo>)
    >()(info.value);
    return count.value;
  } finally {
    calloc.free(info);
    calloc.free(count);
  }
}

OrtValueTensor _tensor(Float32List values, List<int> shape) {
  // At least one memory element, even for the empty memory of the first
  // step.
  final data = calloc<ffi.Float>(values.isEmpty ? 1 : values.length);
  data.asTypedList(values.length).setAll(0, values);
  return _wrap(
    data.cast(),
    values.length * 4,
    shape,
    ONNXTensorElementDataType.float,
  );
}

OrtValueTensor _int64Tensor(List<int> values) {
  final data = calloc<ffi.Int64>(values.length);
  data.asTypedList(values.length).setAll(0, values);
  return _wrap(data.cast(), values.length * 8, [
    1,
    values.length,
  ], ONNXTensorElementDataType.int64);
}

OrtValueTensor _boolTensor(bool value) {
  final data = calloc<ffi.Bool>(1);
  data.value = value;
  return _wrap(data.cast(), 1, [1], ONNXTensorElementDataType.bool);
}

/// A tensor over [data], which is handed to it: its release frees it.
OrtValueTensor _wrap(
  ffi.Pointer<ffi.Void> data,
  int bytes,
  List<int> shape,
  ONNXTensorElementDataType type,
) {
  final shapePtr = calloc<ffi.Int64>(shape.length);
  shapePtr.asTypedList(shape.length).setAll(0, shape);
  final infoPtr = calloc<ffi.Pointer<bg.OrtMemoryInfo>>();
  final valuePtr = calloc<ffi.Pointer<bg.OrtValue>>();
  try {
    var status =
        _api.AllocatorGetInfo.asFunction<
          bg.OrtStatusPtr Function(
            ffi.Pointer<bg.OrtAllocator>,
            ffi.Pointer<ffi.Pointer<bg.OrtMemoryInfo>>,
          )
        >()(OrtAllocator.instance.ptr, infoPtr);
    OrtStatus.checkOrtStatus(status);
    status =
        _api.CreateTensorWithDataAsOrtValue.asFunction<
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
          data,
          bytes,
          shapePtr,
          shape.length,
          type.value,
          valuePtr,
        );
    OrtStatus.checkOrtStatus(status);
    return OrtValueTensor(valuePtr.value, data);
  } finally {
    calloc.free(shapePtr);
    calloc.free(infoPtr);
    calloc.free(valuePtr);
  }
}
