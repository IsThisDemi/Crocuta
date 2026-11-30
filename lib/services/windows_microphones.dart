import 'dart:io' show Platform;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers.dart';

/// Un microfono come lo vede il riconoscimento vocale di Windows (SAPI):
/// l'id del suo token, il nome, e se e' quello di sistema.
typedef Microphone = ({String id, String name, bool isDefault});

/// I microfoni per l'assistente vocale su Windows, e quale usare.
///
/// Il riconoscimento di Windows ascoltava sempre l'ingresso di sistema, e
/// con un microfono sbagliato non sentiva niente. La scelta passa dalla
/// copia del plugin in third_party/speech_to_text_windows (vedi
/// CROCUTA.md), sul suo stesso canale.
class WindowsMicrophones {
  static const _channel = MethodChannel('speech_to_text_windows');

  static bool get isSupported => Platform.isWindows;

  static Future<List<Microphone>> list() async {
    final raw = await _channel.invokeListMethod<Object?>('audioInputs');
    return [
      for (final m in raw ?? const <Object?>[])
        if (m is Map)
          (
            id: '${m['id']}',
            name: '${m['name']}',
            isDefault: m['default'] == true,
          ),
    ];
  }

  /// Il microfono da usare; null per quello di sistema.
  static Future<void> use(String? id) =>
      _channel.invokeMethod('setAudioInput', {'id': id ?? ''});
}

/// Il microfono scelto nelle Impostazioni: null quello di sistema.
typedef MicrophoneChoice = ({String? id, String? name});

final voiceMicrophoneProvider =
    NotifierProvider<VoiceMicrophoneController, MicrophoneChoice>(
      VoiceMicrophoneController.new,
    );

class VoiceMicrophoneController extends Notifier<MicrophoneChoice> {
  @override
  MicrophoneChoice build() {
    final storage = ref.read(storageServiceProvider);
    return (id: storage.voiceMicrophoneId, name: storage.voiceMicrophoneName);
  }

  Future<void> set(Microphone? mic) async {
    state = (id: mic?.id, name: mic?.name);
    await ref
        .read(storageServiceProvider)
        .setVoiceMicrophone(id: mic?.id, name: mic?.name);
    if (WindowsMicrophones.isSupported) {
      await WindowsMicrophones.use(mic?.id);
    }
  }
}
