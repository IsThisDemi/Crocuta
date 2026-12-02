import 'dart:io' show Platform;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers.dart';

/// A microphone as Windows speech recognition (SAPI) sees it: the id of
/// its token, the name, and whether it's the system one.
typedef Microphone = ({String id, String name, bool isDefault});

/// The microphones for the voice assistant on Windows, and which to use.
///
/// Windows recognition always listened to the system input, and with the
/// wrong microphone it heard nothing. The choice goes through the copy of
/// the plugin in third_party/speech_to_text_windows (see CROCUTA.md), on
/// its own channel.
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

  /// The microphone to use; null for the system one.
  static Future<void> use(String? id) =>
      _channel.invokeMethod('setAudioInput', {'id': id ?? ''});
}

/// The microphone chosen in Settings: null for the system one.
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
