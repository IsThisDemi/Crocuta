import 'package:flutter_test/flutter_test.dart';

import 'package:crocuta/services/app_update.dart';

void main() {
  test('le versioni si confrontano per numeri, non per testo', () {
    expect(isNewerVersion('1.5.0', '1.4.0'), isTrue);
    expect(isNewerVersion('1.10.0', '1.9.3'), isTrue);
    expect(isNewerVersion('v2.0', '1.99.99'), isTrue);
    expect(isNewerVersion('1.4.0', '1.4.0'), isFalse);
    // Il numero di build non fa una versione nuova: la 1.4.0 ripubblicata
    // non si propone a chi ce l'ha gia'.
    expect(isNewerVersion('1.4.0', '1.4.0+6'), isFalse);
    expect(isNewerVersion('1.4.0', '1.5.0'), isFalse);
    expect(isNewerVersion('1.4.1', '1.4'), isTrue);
    expect(versionParts('v1.4.0-beta2'), [1, 4, 0]);
  });

  test("l'impronta di un file in SHA256SUMS", () {
    final a = 'a' * 64, b = 'B' * 64;
    final sums =
        '$a  Crocuta-1.5.0-android-arm64.apk\n'
        '$b *Crocuta-1.5.0-iphone.ipa\n';
    expect(checksumFor(sums, 'Crocuta-1.5.0-android-arm64.apk'), a);
    expect(checksumFor(sums, 'Crocuta-1.5.0-iphone.ipa'), b.toLowerCase());
    expect(checksumFor(sums, 'altro.apk'), isNull);
  });

  test('una release da GitHub: versione, APK e note in breve', () {
    final r = AppRelease.fromJson({
      'tag_name': 'v1.5.0',
      'html_url': 'https://github.com/IsThisDemi/Crocuta/releases/tag/v1.5.0',
      'body':
          '## Crocuta 1.5.0\n\n**Controls everywhere**\n- Your [lock screen](x) '
          'shows the song\n- Updates in the app\n- One\n- Two\n',
      'assets': [
        {
          'name': 'Crocuta-1.5.0-android-arm64.apk',
          'browser_download_url': 'https://example.com/a.apk',
        },
        {
          'name': 'SHA256SUMS.txt',
          'browser_download_url': 'https://example.com/s.txt',
        },
      ],
    })!;
    expect(r.version, '1.5.0');
    expect(r.highlights(), ['Controls everywhere']);
    expect(r.androidApk, 'Crocuta-1.5.0-android-arm64.apk');
    expect(
      r.summary,
      'Controls everywhere\nYour lock screen shows the song\n'
      'Updates in the app\nOne',
    );
  });

  test('bozze e anteprime non sono aggiornamenti', () {
    expect(
      AppRelease.fromJson({
        'tag_name': 'v9.0.0',
        'html_url': 'x',
        'prerelease': true,
      }),
      isNull,
    );
  });
}
