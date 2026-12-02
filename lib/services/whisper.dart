import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

/// Whisper (OpenAI, licenza MIT), la versione "small" quantizzata di
/// onnx-community: il riconoscimento vocale su Windows e Linux.
///
/// Il dettato di Windows (SAPI) conosce solo l'inglese, e in italiano
/// scriveva parole a caso; su Linux il sistema non ne ha uno. Whisper capisce
/// l'italiano con dentro i titoli in inglese, gira sul dispositivo e
/// l'audio non esce da li'. Non ascolta mentre parli: la frase si registra
/// e si trascrive alla fine, in circa mezzo secondo.
///
/// Qui c'e' quello che non dipende da ONNX Runtime, per i test: lo
/// spettrogramma che la rete si aspetta, il tokenizer e la ricerca della
/// frase passo per passo. La rete sta in whisper_net.dart.
const whisperSampleRate = 16000;

/// I campioni di 30 s: Whisper guarda sempre una finestra intera.
const _windowSamples = 30 * whisperSampleRate;
const _fftSize = 400;
const _hop = 160;
const _frames = _windowSamples ~/ _hop; // 3000

/// Lo spettrogramma mel logaritmico di [audio] (mono, 16 kHz, -1..1),
/// [mels] righe per 3000 colonne, come WhisperFeatureExtractor: finestra
/// di Hann da 400 campioni ogni 160, filtri mel "slaney".
///
/// Le colonne dopo la fine dell'audio sono silenzio e non si calcolano: con
/// una frase di cinque secondi si risparmia l'ottanta per cento del lavoro.
Float32List whisperLogMel(Float32List audio, {int mels = 80}) {
  final n = math.min(audio.length, _windowSamples);
  final filters = _melFilters(mels);
  const bins = _fftSize ~/ 2 + 1;
  final cosT = Float64List(_fftSize), sinT = Float64List(_fftSize);
  final window = Float64List(_fftSize);
  for (var i = 0; i < _fftSize; i++) {
    cosT[i] = math.cos(2 * math.pi * i / _fftSize);
    sinT[i] = math.sin(2 * math.pi * i / _fftSize);
    window[i] = 0.5 - 0.5 * cosT[i];
  }
  // Il campione j del segnale allungato di 200 per parte, riflesso
  // all'inizio; dopo l'audio solo zeri (la frase e' molto piu' corta di
  // 30 s).
  double at(int j) {
    final k = j - _fftSize ~/ 2;
    final idx = k < 0 ? -k : k;
    return idx < n ? audio[idx] : 0.0;
  }

  final used = math.min(_frames, (n + _fftSize ~/ 2) ~/ _hop + 1);
  final mel = Float64List(mels * _frames); // zeri: il silenzio
  final frame = Float64List(_fftSize);
  final power = Float64List(bins);
  for (var t = 0; t < used; t++) {
    for (var i = 0; i < _fftSize; i++) {
      frame[i] = at(t * _hop + i) * window[i];
    }
    for (var k = 0; k < bins; k++) {
      var re = 0.0, im = 0.0, p = 0;
      for (var i = 0; i < _fftSize; i++) {
        re += frame[i] * cosT[p];
        im -= frame[i] * sinT[p];
        p += k;
        if (p >= _fftSize) p -= _fftSize;
      }
      power[k] = re * re + im * im;
    }
    for (var m = 0; m < mels; m++) {
      var s = 0.0;
      final row = m * bins;
      for (var k = 0; k < bins; k++) {
        final w = filters[row + k];
        if (w != 0) s += w * power[k];
      }
      mel[m * _frames + t] = s;
    }
  }
  var top = double.negativeInfinity;
  final logs = Float64List(mel.length);
  for (var i = 0; i < mel.length; i++) {
    final l = math.log(math.max(mel[i], 1e-10)) / math.ln10;
    logs[i] = l;
    if (l > top) top = l;
  }
  final out = Float32List(mel.length);
  for (var i = 0; i < mel.length; i++) {
    out[i] = (math.max(logs[i], top - 8) + 4) / 4;
  }
  return out;
}

double _hzToMel(double f) {
  const fSp = 200.0 / 3, minLogHz = 1000.0, minLogMel = minLogHz / fSp;
  final logStep = math.log(6.4) / 27;
  return f >= minLogHz ? minLogMel + math.log(f / minLogHz) / logStep : f / fSp;
}

double _melToHz(double m) {
  const fSp = 200.0 / 3, minLogHz = 1000.0, minLogMel = minLogHz / fSp;
  final logStep = math.log(6.4) / 27;
  return m >= minLogMel
      ? minLogHz * math.exp(logStep * (m - minLogMel))
      : fSp * m;
}

/// I filtri mel triangolari, normalizzati "slaney" come in librosa.
Float64List _melFilters(int mels) {
  const bins = _fftSize ~/ 2 + 1;
  final fft = [
    for (var k = 0; k < bins; k++) k * whisperSampleRate / 2 / (bins - 1),
  ];
  final lo = _hzToMel(0), hi = _hzToMel(whisperSampleRate / 2);
  final pts = [
    for (var i = 0; i < mels + 2; i++)
      _melToHz(lo + (hi - lo) * i / (mels + 1)),
  ];
  final w = Float64List(mels * bins);
  for (var m = 0; m < mels; m++) {
    final enorm = 2 / (pts[m + 2] - pts[m]);
    for (var k = 0; k < bins; k++) {
      final lower = (fft[k] - pts[m]) / (pts[m + 1] - pts[m]);
      final upper = (pts[m + 2] - fft[k]) / (pts[m + 2] - pts[m + 1]);
      w[m * bins + k] = math.max(0, math.min(lower, upper)) * enorm;
    }
  }
  return w;
}

/// Il tokenizer di Whisper (BPE a byte, quello di GPT-2), da
/// tokenizer.json: per scrivere il suggerimento con i nomi e leggere la
/// frase.
class WhisperTokenizer {
  final Map<String, int> _vocab;
  final List<String?> _tokens;
  final Map<String, int> _ranks;
  final Map<String, List<int>> _cache = {};

  WhisperTokenizer._(this._vocab, this._tokens, this._ranks);

  factory WhisperTokenizer.fromJson(String source) {
    final json = jsonDecode(source) as Map<String, dynamic>;
    final model = json['model'] as Map<String, dynamic>;
    final vocab = <String, int>{
      for (final e in (model['vocab'] as Map<String, dynamic>).entries)
        e.key: e.value as int,
    };
    for (final a in (json['added_tokens'] as List).cast<Map>()) {
      vocab[a['content'] as String] = a['id'] as int;
    }
    final size = vocab.values.fold(0, math.max) + 1;
    final tokens = List<String?>.filled(size, null);
    vocab.forEach((k, v) => tokens[v] = k);
    final merges = model['merges'] as List;
    final ranks = <String, int>{
      for (var i = 0; i < merges.length; i++)
        merges[i] is String
                ? merges[i] as String
                : (merges[i] as List).join(' '):
            i,
    };
    return WhisperTokenizer._(vocab, tokens, ranks);
  }

  /// L'id di un token speciale (`<|it|>`), o null.
  int? special(String token) => _vocab[token];

  int get endOfText => _vocab['<|endoftext|>']!;

  /// I byte come caratteri stampabili, come in GPT-2.
  static final List<String> _byteChars = () {
    final bs = <int>[
      for (var b = 0x21; b <= 0x7e; b++) b,
      for (var b = 0xa1; b <= 0xac; b++) b,
      for (var b = 0xae; b <= 0xff; b++) b,
    ];
    final chars = List<String>.filled(256, '');
    for (final b in bs) {
      chars[b] = String.fromCharCode(b);
    }
    var extra = 0;
    for (var b = 0; b < 256; b++) {
      if (!bs.contains(b)) chars[b] = String.fromCharCode(256 + extra++);
    }
    return chars;
  }();

  static final Map<String, int> _charBytes = {
    for (var b = 0; b < 256; b++) _byteChars[b]: b,
  };

  static final _pieces = RegExp(
    r"""'s|'t|'re|'ve|'m|'ll|'d| ?\p{L}+| ?\p{N}+| ?[^\s\p{L}\p{N}]+|\s+(?!\S)|\s+""",
    unicode: true,
  );

  List<int> encode(String text) => [
    for (final m in _pieces.allMatches(text)) ..._encodePiece(m.group(0)!),
  ];

  List<int> _encodePiece(String piece) => _cache[piece] ??= () {
    var word = [for (final b in utf8.encode(piece)) _byteChars[b]];
    while (word.length > 1) {
      int? best;
      var bestAt = -1;
      for (var i = 0; i < word.length - 1; i++) {
        final r = _ranks['${word[i]} ${word[i + 1]}'];
        if (r != null && (best == null || r < best)) {
          best = r;
          bestAt = i;
        }
      }
      if (best == null) break;
      final a = word[bestAt], b = word[bestAt + 1];
      final merged = <String>[];
      for (var i = 0; i < word.length; i++) {
        if (i < word.length - 1 && word[i] == a && word[i + 1] == b) {
          merged.add(a + b);
          i++;
        } else {
          merged.add(word[i]);
        }
      }
      word = merged;
    }
    return [for (final w in word) _vocab[w]!];
  }();

  /// Il testo dei token, senza quelli speciali.
  String decode(Iterable<int> ids) {
    final bytes = <int>[];
    for (final id in ids) {
      if (id >= endOfText || id >= _tokens.length) continue;
      for (final ch in (_tokens[id] ?? '').split('')) {
        final b = _charBytes[ch];
        if (b != null) bytes.add(b);
      }
    }
    return utf8.decode(bytes, allowMalformed: true);
  }
}

/// I numeri di generation_config.json che servono alla ricerca.
class WhisperConfig {
  final Set<int> suppress;
  final Set<int> beginSuppress;

  const WhisperConfig(this.suppress, this.beginSuppress);

  factory WhisperConfig.fromJson(String source) {
    final json = jsonDecode(source) as Map<String, dynamic>;
    return WhisperConfig(
      {...(json['suppress_tokens'] as List? ?? const []).cast<int>()},
      {...(json['begin_suppress_tokens'] as List? ?? const []).cast<int>()},
    );
  }
}

/// Un passo del decoder: i token nuovi dentro, i logit dell'ultimo fuori.
/// Il primo passo calcola anche l'attenzione sull'audio, che poi resta.
typedef WhisperStep = Float32List Function(List<int> tokens);

/// Le frasi che Whisper inventa sul silenzio o sul rumore, imparate dai
/// sottotitoli: se la trascrizione e' solo questo, non si e' detto niente.
final _hallucination = RegExp(
  r'sottotitol|amara\.org|grazie (a tutti )?per (la visione|l.attenzione)'
  r'|thanks? (you )?for watching|subtitles by|iscriviti al canale',
  caseSensitive: false,
);

/// La frase, con ricerca golosa: a ogni passo il token piu' probabile.
///
/// [prompt] sono parole da far conoscere alla rete prima della frase (i
/// nomi degli artisti della libreria): Whisper le scrive giuste invece di
/// "sfera e basta". [language] il codice della lingua (`it`), o null per
/// lasciarla scegliere a Whisper.
String whisperDecode(
  WhisperStep step,
  WhisperTokenizer tok,
  WhisperConfig cfg, {
  String? language,
  String prompt = '',
  int maxTokens = 80,
}) {
  final sot = tok.special('<|startoftranscript|>')!;
  final transcribe = tok.special('<|transcribe|>')!;
  final noTimestamps = tok.special('<|notimestamps|>')!;
  final prev = tok.special('<|startofprev|>');
  final eot = tok.endOfText;

  var promptIds = prompt.trim().isEmpty || prev == null
      ? const <int>[]
      : tok.encode(' ${prompt.trim()}');
  // Al massimo meta' del contesto, come fa Whisper: gli ultimi token.
  if (promptIds.length > 223) {
    promptIds = promptIds.sublist(promptIds.length - 223);
  }
  var logits = step([
    if (promptIds.isNotEmpty) ...[prev!, ...promptIds],
    sot,
  ]);

  var lang = language == null ? null : tok.special('<|$language|>');
  if (lang == null) {
    // La lingua piu' probabile tra quelle di Whisper.
    var best = double.negativeInfinity;
    for (var id = sot + 1; id < transcribe - 1; id++) {
      if (logits[id] > best) {
        best = logits[id];
        lang = id;
      }
    }
  }
  logits = step([lang!, transcribe, noTimestamps]);

  final out = <int>[];
  for (var i = 0; i < maxTokens; i++) {
    var best = -1;
    var bestScore = double.negativeInfinity;
    for (var id = 0; id < logits.length; id++) {
      // Niente segni dei tempi, niente token speciali tranne la fine.
      if (id > noTimestamps || (id > eot && id <= noTimestamps)) continue;
      if (cfg.suppress.contains(id)) continue;
      if (i == 0 && cfg.beginSuppress.contains(id)) continue;
      if (logits[id] > bestScore) {
        bestScore = logits[id];
        best = id;
      }
    }
    if (best < 0 || best == eot) break;
    out.add(best);
    // La stessa sequenza che si ripete: la rete e' in un giro, basta.
    if (_looping(out)) break;
    logits = step([best]);
  }
  final text = tok.decode(out).trim();
  if (_hallucination.hasMatch(text)) {
    debugPrint('voce: whisper ha inventato "$text", scartato');
    return '';
  }
  return text;
}

bool _looping(List<int> ids) {
  for (var len = 1; len <= 6; len++) {
    if (ids.length < len * 4) break;
    var same = true;
    for (var r = 1; r < 4 && same; r++) {
      for (var k = 0; k < len; k++) {
        if (ids[ids.length - 1 - k] != ids[ids.length - 1 - k - r * len]) {
          same = false;
          break;
        }
      }
    }
    if (same) return true;
  }
  return false;
}

/// Dove sta il modello: data/whisper accanto all'app (lo copia la build,
/// dopo tool/fetch_models), o null se manca.
String? whisperModelDir() {
  if (kIsWeb || !(Platform.isWindows || Platform.isLinux)) return null;
  final sep = Platform.pathSeparator;
  final dir = [
    File(Platform.resolvedExecutable).parent.path,
    'data',
    'whisper',
  ].join(sep);
  const files = [
    'encoder.onnx',
    'decoder.onnx',
    'tokenizer.json',
    'generation_config.json',
  ];
  return files.every((f) => File('$dir$sep$f').existsSync()) ? dir : null;
}
