# speech_to_text_windows, with Crocuta's changes

A copy of [speech_to_text_windows 1.0.1](https://pub.dev/packages/speech_to_text_windows)
(BSD 3-Clause, see LICENSE), linked through `dependency_overrides` in
`pubspec.yaml`. The changes, marked `Crocuta:` in the code, are all in
`windows/speech_to_text_windows_plugin.{h,cpp}`:

- `audioInputs`: the microphones SAPI sees (token id, name, whether it's the
  system one), to pick one in Settings.
- `setAudioInput {id}`: the microphone to use; empty for the system one.
  If the chosen microphone is gone, the system one is used.
- Interest in hypotheses and in the start and end of sound: without it,
  SAPI only sends the final result.
- `CoInitializeEx` in the thread that reads the events.
- `captureStart`, `captureRead`, `captureStop`: the raw audio of the
  chosen microphone, mono at 16 kHz and 16 bit, for Whisper
  (lib/services/whisper_speech.dart). A thread reads the microphone and
  accumulates; Dart drains it every tenth of a second.
