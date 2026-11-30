import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:crocuta/services/subject_lift.dart';
import 'package:crocuta/widgets/lifted_subject.dart';
import 'package:crocuta/widgets/spot_controls.dart';

/// Un PNG col solo soggetto, come lo salva SubjectLifter.swift: un
/// rettangolo pieno al centro, trasparente attorno.
const _png =
    'iVBORw0KGgoAAAANSUhEUgAAAEAAAABACAYAAACqaXHeAAAAf0lEQVR4nO3PsQ3AQADCQL/33zmRskKKL8yJGgHMzMxM1flb8Hy55/z8IHESJ3ESJ3ESJ3ESJ3ESJ3ESJ3ESJ3ESJ3ESJ3ESJ3ESJ3ESJ3ESJ3ESJ3ESJ3ESJ3ESJ3ESJ3ESJ3ESJ3ESJ3ESJ3ESJ3ESJ3ESJ3ESJ3ES5+0Bt719xAJwIa/uBQAAAABJRU5ErkJggg==';

File _subjectPng(Directory dir) =>
    File('${dir.path}/s.png')..writeAsBytesSync(base64Decode(_png));

Widget _cover(File? subject) => ProviderScope(
  overrides: [subjectProvider.overrideWith((ref, url) async => subject)],
  child: MaterialApp(
    home: Center(
      child: SpotCover(
        url: 'https://example.com/a.jpg',
        size: 200,
        satellites: 0,
        liftUrl: 'https://example.com/a.jpg',
        child: const ColoredBox(color: Colors.blue),
      ),
    ),
  ),
);

void main() {
  testWidgets('col soggetto: la macchia si ritira e il soggetto ci sta sopra', (
    tester,
  ) async {
    final dir = Directory.systemTemp.createTempSync('crocuta_lift');
    addTearDown(() => dir.deleteSync(recursive: true));
    await tester.pumpWidget(_cover(_subjectPng(dir)));
    // Il PNG si legge e si prepara col tempo vero, fuori da quello finto
    // dei test; poi qualche fotogramma per la dissolvenza.
    for (var i = 0; i < 30; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.byType(LiftedSubject), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(LiftedSubject),
        matching: find.byType(CustomPaint),
      ),
      findsWidgets,
    );
    // La macchia rientra dal bordo (10% per lato): il soggetto, grande
    // quanto la copertina, puo' uscirne.
    final spot = tester.getRect(find.byType(OverflowBox).first);
    expect(spot.width, closeTo(160, 0.5));
    expect(tester.takeException(), isNull);
  });

  testWidgets('senza soggetto la copertina resta piatta', (tester) async {
    await tester.pumpWidget(_cover(null));
    await tester.pump(const Duration(seconds: 1));
    expect(
      find.descendant(
        of: find.byType(LiftedSubject),
        matching: find.byType(CustomPaint),
      ),
      findsNothing,
    );
  });

  test(
    'una sagoma gia\' in cache torna subito (e due richieste insieme)',
    () async {
      final dir = Directory.systemTemp.createTempSync('crocuta_cache');
      addTearDown(() => dir.deleteSync(recursive: true));
      SubjectLift.debugDirectory = dir;
      const url = 'https://example.com/cover.jpg';
      final key = sha1.convert(utf8.encode(url)).toString();
      File('${dir.path}/$key.png').writeAsBytesSync(base64Decode(_png));
      // Prima non finiva mai: il Future aspettava se stesso.
      final both = await Future.wait([
        SubjectLift.of(url),
        SubjectLift.of(url),
      ]).timeout(const Duration(seconds: 2));
      expect(both.first?.path, endsWith('$key.png'));
      expect(both.last?.path, both.first?.path);
      // E una terza, a richiesta finita, ancora.
      final again = await SubjectLift.of(
        url,
      ).timeout(const Duration(seconds: 2));
      expect(again?.path, both.first?.path);
    },
  );
}
