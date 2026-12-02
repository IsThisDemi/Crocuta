import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:crocuta/services/windows_microphones.dart';

/// The channel of the copy of the Windows plugin (third_party/
/// speech_to_text_windows), with a fake native side.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('speech_to_text_windows');
  final calls = <MethodCall>[];

  setUp(() {
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return switch (call.method) {
            'audioInputs' => [
              {
                'id': r'HKEY\AudioInput\TokenEnums\MMAudioIn\0',
                'name': 'Microphone (USB)',
                'default': true,
              },
              {
                'id': r'HKEY\AudioInput\TokenEnums\MMAudioIn\1',
                'name': 'Headset (Bluetooth)',
                'default': false,
              },
            ],
            'setAudioInput' => true,
            _ => null,
          };
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('the microphones, with the name and the system one', () async {
    final mics = await WindowsMicrophones.list();
    expect(mics.map((m) => m.name), [
      'Microphone (USB)',
      'Headset (Bluetooth)',
    ]);
    expect(mics.first.isDefault, isTrue);
    expect(mics.last.id, endsWith(r'MMAudioIn\1'));
  });

  test('choosing a microphone, or going back to the system one', () async {
    await WindowsMicrophones.use(r'HKEY\AudioInput\TokenEnums\MMAudioIn\1');
    await WindowsMicrophones.use(null);
    expect(calls.map((c) => c.method), ['setAudioInput', 'setAudioInput']);
    expect((calls.first.arguments as Map)['id'], endsWith(r'MMAudioIn\1'));
    // Empty: the system one.
    expect((calls.last.arguments as Map)['id'], '');
  });
}
