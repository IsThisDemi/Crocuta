import 'dart:convert';
import 'dart:typed_data';

import 'package:crocuta/services/whisper.dart';
import 'package:flutter_test/flutter_test.dart';

/// A tiny tokenizer shaped like Whisper's: bytes as characters (the space
/// is "Ġ"), a few merges, the special tokens after.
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
    test('merges the pieces and goes back to text', () {
      final tok = tinyTokenizer();
      final ids = tok.encode('ciao me');
      expect(ids.length, 2); // "ciao" and " me"
      expect(tok.decode(ids), 'ciao me');
    });

    test('special tokens do not end up in the text', () {
      final tok = tinyTokenizer();
      expect(
        tok.decode([tok.special('<|it|>')!, ...tok.encode('ciao')]),
        'ciao',
      );
    });
  });

  group('phrase search', () {
    test('language, task and then the tokens up to the end', () {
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
      // The hint before the start, then language and task.
      expect(calls.first.first, tok.special('<|startofprev|>'));
      expect(calls.first.last, tok.special('<|startoftranscript|>'));
      expect(calls[1], [
        tok.special('<|it|>'),
        tok.special('<|transcribe|>'),
        tok.special('<|notimestamps|>'),
      ]);
    });

    test('stops if the network goes in circles', () {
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

    test('no phrase if the network ends right away', () {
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

  test('spectrogram: 80 x 3000, silence all the same', () {
    final audio = Float32List(16000);
    for (var i = 0; i < audio.length; i++) {
      audio[i] = 0.3 * (i % 40 < 20 ? 1 : -1);
    }
    final mel = whisperLogMel(audio);
    expect(mel.length, 80 * 3000);
    // After the end of the audio, every column is the minimum.
    final tail = mel[10 * 3000 + 2999];
    expect(mel[40 * 3000 + 2500], tail);
    expect(mel.reduce((a, b) => a > b ? a : b), greaterThan(tail));
  });
}
