import 'package:flutter_test/flutter_test.dart';

import 'package:crocuta/services/voice_command.dart';

void main() {
  VoiceCommand p(String s) => parseVoiceCommand(s);

  test('a track, with or without an artist', () {
    expect(
      p('Metti Hope di XXXTentacion'),
      const PlayQuery('hope', artist: 'xxxtentacion'),
    );
    expect(p('fammi sentire la canzone Passion'), const PlayQuery('passion'));
    expect(p('Riproduci TUMMY.'), const PlayQuery('tummy'));
    expect(
      p('Hope di XXXTentacion'),
      const PlayQuery('hope', artist: 'xxxtentacion'),
    );
    // The last "di" separates title and artist.
    expect(
      p('metti Il cielo di Milano di Lazza'),
      const PlayQuery('cielo di milano', artist: 'lazza'),
    );
    expect(p('play Taste by Tyga'), const PlayQuery('taste', artist: 'tyga'));
  });

  test('the app name and courtesy words do not matter', () {
    expect(p('Ehi Crocuta metti Hope per favore'), const PlayQuery('hope'));
    expect(p('ok crocuta pausa'), const Control(PlayerAction.pause));
  });

  test('an artist', () {
    expect(p('metti qualcosa di Yeat'), const PlayArtist('yeat'));
    expect(p('suona musica di Anna'), const PlayArtist('anna'));
    expect(p('fammi sentire le canzoni di Lazza'), const PlayArtist('lazza'));
  });

  test('favorites, playlist, radio', () {
    expect(p('metti i miei preferiti'), const Control(PlayerAction.favorites));
    expect(p('riproduci i preferiti'), const Control(PlayerAction.favorites));
    expect(p('metti la playlist Palestra'), const PlayPlaylist('palestra'));
    expect(p('la mia playlist chiamata Notte'), const PlayPlaylist('notte'));
    expect(p('avvia la radio di TUMMY'), const StartRadio('tummy'));
    expect(p('metti qualcosa simile a Hope'), const StartRadio('hope'));
  });

  test('the player commands', () {
    expect(p('pausa'), const Control(PlayerAction.pause));
    expect(p('metti in pausa'), const Control(PlayerAction.pause));
    expect(p('prossima'), const Control(PlayerAction.next));
    expect(p('salta questa'), const Control(PlayerAction.next));
    expect(p('torna indietro'), const Control(PlayerAction.previous));
    expect(p('alza il volume'), const Control(PlayerAction.louder));
    expect(p('più piano'), const Control(PlayerAction.quieter));
    expect(p('mi piace'), const Control(PlayerAction.like));
    expect(p('riprendi'), const Control(PlayerAction.resume));
    expect(p('play'), const Control(PlayerAction.resume));
  });

  test('a title that ends like a command stays a title', () {
    expect(p("metti Don't Stop"), const PlayQuery('don t stop'));
    expect(p('play Next to Me'), const PlayQuery('next to me'));
  });

  test('nothing sensible', () {
    expect(p(''), isA<NotUnderstood>());
    expect(p('ehi crocuta'), isA<NotUnderstood>());
  });
}
