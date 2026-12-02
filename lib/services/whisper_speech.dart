import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data' show BytesBuilder;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'whisper.dart';
import 'whisper_net.dart';

/// Speech recognition with Whisper, on Windows and Linux: records the
/// phrase, works out by itself when you have finished speaking and
/// transcribes it.
///
/// Recording: on Windows from the speech_to_text_windows plugin (the
/// microphone chosen in Settings, see CROCUTA.md), on Linux with
/// `parec` or `arecord`, from the system microphone.
class WhisperSpeech {
  final String modelDir;

  WhisperSpeech(this.modelDir);

  static String? _dir = whisperModelDir();

  /// Whether the model is there (the build puts it next to the app).
  static bool get isSupported => _dir != null;

  static WhisperSpeech? create() {
    final dir = _dir;
    return dir == null ? null : WhisperSpeech(dir);
  }

  @visibleForTesting
  static set debugModelDir(String? dir) => _dir = dir;

  _WhisperWorker? _worker;
  _Recorder? _recorder;
  Timer? _poll;
  final _samples = <Float32List>[];
  int _sampleCount = 0;

  // Voice detection, on the energy of each tenth of a second.
  double _floor = 0;
  int _chunks = 0;
  bool _spoke = false;
  bool _ended = false;
  bool _reading = false;
  int _quietSince = 0;
  int _voiced = 0;

  late void Function(double level) _onLevel;
  late void Function() _onEnd;
  late void Function(String message) _onError;
  String? _language;
  String _prompt = '';

  void init({
    required void Function(double level) onLevel,
    required void Function() onEnd,
    required void Function(String message) onError,
  }) {
    _onLevel = onLevel;
    _onEnd = onEnd;
    _onError = onError;
  }

  /// Starts recording. [language] is the code (`it`); [prompt] the names to
  /// make Whisper aware of.
  Future<void> start({String? language, String prompt = ''}) async {
    await _stopRecorder();
    _language = language;
    _prompt = prompt;
    _samples.clear();
    _sampleCount = 0;
    _floor = 0;
    _chunks = 0;
    _spoke = false;
    _ended = false;
    _quietSince = 0;
    _voiced = 0;
    // The network loads while you speak: by the end it is already ready.
    (_worker ??= _WhisperWorker(modelDir)).warmUp();
    final recorder = Platform.isWindows ? _WindowsRecorder() : _LinuxRecorder();
    await recorder.start();
    _recorder = recorder;
    _poll = Timer.periodic(const Duration(milliseconds: 100), (_) => _read());
  }

  Future<void> _read() async {
    final recorder = _recorder;
    if (recorder == null || _reading) return;
    _reading = true;
    try {
      _add(await recorder.read());
    } catch (e) {
      _onError('$e');
    } finally {
      _reading = false;
    }
  }

  void _add(Float32List chunk) {
    if (chunk.isEmpty) return;
    _samples.add(chunk);
    _sampleCount += chunk.length;
    // One level per tenth of a second, even if more arrive.
    const step = whisperSampleRate ~/ 10;
    for (var at = 0; at + step <= chunk.length; at += step) {
      _listenTo(_rms(chunk, at, step));
    }
  }

  /// The background noise from the first tenths, then the voice is whatever
  /// exceeds it by a lot. After the voice, a second of quiet closes the
  /// phrase; seven seconds without voice, no phrase.
  void _listenTo(double rms) {
    _chunks++;
    if (_chunks <= 3) {
      _floor = _floor == 0 ? rms : math.min(_floor, rms);
    }
    final threshold = math.max(0.012, _floor * 3);
    final voice = rms > threshold;
    _onLevel((rms / (threshold * 4)).clamp(0.0, 1.0));
    if (voice) {
      _voiced++;
      if (_voiced >= 2) _spoke = true;
      _quietSince = _chunks;
    } else if (!_spoke) {
      _voiced = 0;
    }
    if (_ended) return;
    if ((_spoke && _chunks - _quietSince >= 10) || (!_spoke && _chunks >= 70)) {
      _ended = true;
      _onEnd();
    }
  }

  static double _rms(Float32List x, int from, int n) {
    var s = 0.0;
    for (var i = from; i < from + n; i++) {
      s += x[i] * x[i];
    }
    return math.sqrt(s / n);
  }

  /// Stops recording and transcribes; empty if nobody spoke.
  Future<String> stop() async {
    final recorder = _recorder;
    if (recorder != null) _add(await recorder.stop());
    await _stopRecorder();
    if (!_spoke || _sampleCount < whisperSampleRate ~/ 4) {
      debugPrint('voice: no phrase heard');
      return '';
    }
    final audio = Float32List(math.min(_sampleCount, 30 * whisperSampleRate));
    var at = 0;
    for (final c in _samples) {
      final n = math.min(c.length, audio.length - at);
      audio.setRange(at, at + n, c);
      at += n;
      if (at >= audio.length) break;
    }
    _samples.clear();
    final clock = Stopwatch()..start();
    final text = await _worker!.transcribe(audio, _language, _prompt);
    debugPrint(
      'voice: whisper in ${clock.elapsedMilliseconds} ms '
      '(${(audio.length / whisperSampleRate).toStringAsFixed(1)} s of audio)',
    );
    return text;
  }

  Future<void> cancel() async {
    await _recorder?.stop();
    await _stopRecorder();
    _samples.clear();
  }

  Future<void> _stopRecorder() async {
    _poll?.cancel();
    _poll = null;
    _recorder = null;
  }
}

/// From 16-bit little-endian PCM bytes to samples -1..1.
Float32List _pcm16(Uint8List bytes) {
  final n = bytes.length ~/ 2;
  final data = ByteData.sublistView(bytes);
  final out = Float32List(n);
  for (var i = 0; i < n; i++) {
    out[i] = data.getInt16(i * 2, Endian.little) / 32768;
  }
  return out;
}

abstract class _Recorder {
  Future<void> start();
  Future<Float32List> read();
  Future<Float32List> stop();
}

/// The Windows plugin, on its channel: captureStart/Read/Stop.
class _WindowsRecorder implements _Recorder {
  static const _channel = MethodChannel('speech_to_text_windows');

  @override
  Future<void> start() => _channel.invokeMethod('captureStart');

  @override
  Future<Float32List> read() async => _pcm16(
    await _channel.invokeMethod<Uint8List>('captureRead') ?? Uint8List(0),
  );

  @override
  Future<Float32List> stop() async => _pcm16(
    await _channel.invokeMethod<Uint8List>('captureStop') ?? Uint8List(0),
  );
}

/// Linux: PulseAudio or PipeWire with `parec`, otherwise ALSA with `arecord`.
class _LinuxRecorder implements _Recorder {
  Process? _process;
  final _buffer = BytesBuilder(copy: false);

  static const _tools = [
    (
      'parec',
      [
        '--raw',
        '--format=s16le',
        '--rate=16000',
        '--channels=1',
        '--latency-msec=100',
      ],
    ),
    ('arecord', ['-q', '-t', 'raw', '-f', 'S16_LE', '-r', '16000', '-c', '1']),
  ];

  /// Whether there is a program to record with.
  static bool get available => _tools.any((t) => _which(t.$1));

  static bool _which(String tool) {
    try {
      return Process.runSync('which', [tool]).exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> start() async {
    for (final (tool, args) in _tools) {
      if (!_which(tool)) continue;
      final p = await Process.start(tool, args);
      p.stdout.listen(_buffer.add);
      p.stderr.drain<void>();
      _process = p;
      return;
    }
    throw StateError('Neither parec nor arecord to record with');
  }

  Float32List _take() {
    final bytes = _buffer.takeBytes();
    final even = bytes.length - bytes.length % 2;
    if (even != bytes.length) _buffer.add(bytes.sublist(even));
    return _pcm16(Uint8List.sublistView(bytes, 0, even));
  }

  @override
  Future<Float32List> read() async => _take();

  @override
  Future<Float32List> stop() async {
    _process?.kill();
    _process = null;
    return _take();
  }
}

/// Whether recording is possible on Linux.
bool get linuxCanRecord => _LinuxRecorder.available;

/// The Whisper isolate: the network loads at the first phrase (or when
/// listening starts) and is freed after two minutes without work.
class _WhisperWorker {
  final Future<SendPort> _port;

  _WhisperWorker(String dir) : _port = _start(dir);

  static Future<SendPort> _start(String dir) async {
    final inbox = ReceivePort();
    await Isolate.spawn(_whisperMain, (inbox.sendPort, dir));
    return await inbox.first as SendPort;
  }

  void warmUp() => unawaited(_port.then((p) => p.send(null)));

  Future<String> transcribe(
    Float32List audio,
    String? language,
    String prompt,
  ) async {
    final port = await _port;
    final reply = ReceivePort();
    port.send((
      TransferableTypedData.fromList([audio]),
      language,
      prompt,
      reply.sendPort,
    ));
    final msg = await reply.first as (String?, String?);
    reply.close();
    if (msg.$2 != null) throw StateError(msg.$2!);
    return msg.$1 ?? '';
  }
}

void _whisperMain((SendPort, String) args) {
  final (main, dir) = args;
  WhisperNet? net;
  Timer? idle;
  final inbox = ReceivePort();
  main.send(inbox.sendPort);
  void scheduleRelease() {
    idle?.cancel();
    idle = Timer(const Duration(minutes: 2), () {
      net?.release();
      net = null;
    });
  }

  inbox.listen((msg) {
    idle?.cancel();
    try {
      final current = net ??= WhisperNet.load(dir);
      if (msg == null) return; // load only
      final (data, language, prompt, reply) =
          msg as (TransferableTypedData, String?, String, SendPort);
      try {
        final audio = data.materialize().asFloat32List();
        reply.send((
          current.transcribe(audio, language: language, prompt: prompt),
          null,
        ));
      } catch (e) {
        reply.send((null, '$e'));
      }
    } catch (e) {
      if (msg is (TransferableTypedData, String?, String, SendPort)) {
        msg.$4.send((null, 'Whisper not loaded: $e'));
      }
    } finally {
      scheduleRelease();
    }
  });
}
