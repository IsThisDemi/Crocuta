# speech_to_text_windows, con le modifiche di Crocuta

Copia di [speech_to_text_windows 1.0.1](https://pub.dev/packages/speech_to_text_windows)
(BSD 3-Clause, vedi LICENSE), collegata da `dependency_overrides` in
`pubspec.yaml`. Le modifiche, segnate `Crocuta:` nel codice, stanno tutte in
`windows/speech_to_text_windows_plugin.{h,cpp}`:

- `audioInputs`: i microfoni che SAPI vede (id del token, nome, se e' quello
  di sistema), per sceglierlo nelle Impostazioni.
- `setAudioInput {id}`: il microfono da usare; vuoto per quello di sistema.
  Se il microfono scelto non c'e' piu', si usa quello di sistema.
- L'interesse per le ipotesi e per l'inizio e la fine del suono: senza,
  SAPI manda solo il risultato finale.
- `CoInitializeEx` nel thread che legge gli eventi.
- `captureStart`, `captureRead`, `captureStop`: l'audio grezzo del
  microfono scelto, mono a 16 kHz e 16 bit, per Whisper
  (lib/services/whisper_speech.dart). Un thread legge il microfono e
  accumula; Dart svuota ogni decimo di secondo.
