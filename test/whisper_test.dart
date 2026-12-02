import 'dart:convert';
import 'dart:typed_data';

import 'package:crocuta/services/whisper.dart';
import 'package:flutter_test/flutter_test.dart';

/// Un tokenizer minuscolo con la forma di quello di Whisper: i byte come
/// caratteri (lo spazio e' "Ġ"), qualche fusione, i token speciali dopo.
WhisperTokenizer tinyTokenizer() {
  final vocab = <String, int>{};
  for (final c in 'abcdefghijklmnopqrstuvwxyzĠ'.split('')) {
    vocab[c] = vocab.length;
  }
  final merges = ['c i', 'ci a', 'cia o', 'Ġ m', 'Ġm e'];
  for (final m in merges) {
    vocab[m.replaceAll(' ', '')] = vocab.length;
  }
  final specials = [
    '<|endoftext|>',
    '<|startoftranscript|>',
    '<|en|>',
    '<|it|>',
    '<|translate|>',
    '<|transcribe|>',
    '<|startoflm|>',
    '<|startofprev|>',
    '<|nocaptions|>',
    '<|notimestamps|>',
  ];
  final added = [
    for (final s in specials)
      {'id': vocab.length + specials.indexOf(s), 'content': s},
  ];
  return WhisperTokenizer.fromJson(
    jsonEncode({
      'model': {'type': 'BPE', 'vocab': vocab, 'merges': merges},
      'added_tokens': added,
    }),
  );
}

void main() {
  group('tokenizer', () {
    test('fonde i pezzi e torna al testo', () {
      final tok = tinyTokenizer();
      final ids = tok.encode('ciao me');
      expect(ids.length, 2); // "ciao" e " me"
      expect(tok.decode(ids), 'ciao me');
    });

    test('i token speciali non finiscono nel testo', () {
      final tok = tinyTokenizer();
      expect(
        tok.decode([tok.special('<|it|>')!, ...tok.encode('ciao')]),
        'ciao',
      );
    });
  });

  group('ricerca della frase', () {
    test('lingua, compito e poi i token fino alla fine', () {
      final tok = tinyTokenizer();
      final cfg = const WhisperConfig({}, {});
      final calls = <List<int>>[];
      final answer = [...tok.encode('ciao me'), tok.endOfText];
      var next = 0;
      final text = whisperDecode(
        (tokens) {
          calls.add(tokens);
          final logits = Float32List(tok.special('<|notimestamps|>')! + 5);
          if (calls.length >= 2) logits[answer[next++]] = 10;
          return logits;
        },
        tok,
        cfg,
        language: 'it',
        prompt: 'me',
      );
      expect(text, 'ciao me');
      // Il suggerimento prima dell'inizio, poi lingua e compito.
      expect(calls.first.first, tok.special('<|startofprev|>'));
      expect(calls.first.last, tok.special('<|startoftranscript|>'));
      expect(calls[1], [
        tok.special('<|it|>'),
        tok.special('<|transcribe|>'),
        tok.special('<|notimestamps|>'),
      ]);
    });

    test('si ferma se la rete gira in tondo', () {
      final tok = tinyTokenizer();
      final a = tok.encode('a').single;
      var steps = 0;
      whisperDecode(
        (tokens) {
          steps++;
          return Float32List(tok.special('<|notimestamps|>')! + 1)..[a] = 5;
        },
        tok,
        const WhisperConfig({}, {}),
        language: 'it',
        maxTokens: 80,
      );
      expect(steps, lessThan(10));
    });

    test('niente frase se la rete finisce subito', () {
      final tok = tinyTokenizer();
      final text = whisperDecode(
        (_) =>
            Float32List(tok.special('<|notimestamps|>')! + 1)
              ..[tok.endOfText] = 1,
        tok,
        const WhisperConfig({}, {}),
        language: 'it',
      );
      expect(text, '');
    });
  });

  test('spettrogramma: 80 x 3000, il silenzio tutto uguale', () {
    final audio = Float32List(16000);
    for (var i = 0; i < audio.length; i++) {
      audio[i] = 0.3 * (i % 40 < 20 ? 1 : -1);
    }
    final mel = whisperLogMel(audio);
    expect(mel.length, 80 * 3000);
    // Dopo la fine dell'audio, ogni colonna e' il minimo.
    final tail = mel[10 * 3000 + 2999];
    expect(mel[40 * 3000 + 2500], tail);
    expect(mel.reduce((a, b) => a > b ? a : b), greaterThan(tail));
  });
}
