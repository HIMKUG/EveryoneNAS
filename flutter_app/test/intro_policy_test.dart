import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lanvault_app/features/intro/intro_policy.dart';

void main() {
  late Directory root;
  late File file;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('enas_intro_');
    file = File('${root.path}/intro_prefs.json');
  });

  tearDown(() async {
    if (await file.exists()) await file.delete();
    await root.delete();
  });

  IntroPolicy fresh() {
    final policy = IntroPolicy(preferencesFile: file);
    addTearDown(policy.dispose);
    return policy;
  }

  test('five cold starts play once each, repeated checks consume no starts',
      () async {
    for (var n = 1; n <= 7; n++) {
      final app = fresh();
      final checks = await Future.wait([app.beginLaunch(), app.beginLaunch()]);
      expect(checks, [n <= 5, n <= 5]);
      expect(app.remaining, n < 5 ? 5 - n : 0);
      expect(await app.beginLaunch(), n <= 5);
    }
  });

  test('mode survives restart and switching modes never resets the five starts',
      () async {
    final first = fresh();
    expect(await first.beginLaunch(), isTrue);
    await first.setMode(IntroPlayback.never);
    for (var n = 2; n <= 5; n++) {
      final app = fresh();
      expect(await app.beginLaunch(), isFalse);
      expect(app.mode, IntroPlayback.never);
      if (n == 5) await app.setMode(IntroPlayback.always);
    }
    final sixth = fresh();
    expect(await sixth.beginLaunch(), isTrue);
    expect(sixth.mode, IntroPlayback.always);
    expect(await fresh().beginLaunch(), isTrue);
    await sixth.setMode(IntroPlayback.firstFive);
    expect(await fresh().beginLaunch(), isFalse);
  });

  test('unreadable launch history does not create an endless intro', () async {
    await file.writeAsString('{invalid');
    final app = fresh();
    expect(await app.beginLaunch(), isFalse);
    await app.setMode(IntroPlayback.always);
    expect(await fresh().beginLaunch(), isTrue);
  });

  test('failed save leaves the active choice intact', () async {
    await file.writeAsString('not a directory');
    final app = IntroPolicy(preferencesFile: File('${file.path}/blocked'));
    addTearDown(app.dispose);
    expect(await app.beginLaunch(), isFalse);
    await expectLater(
        app.setMode(IntroPlayback.always), throwsA(isA<IOException>()));
    expect(app.saving, isFalse);
    expect(app.mode, IntroPlayback.firstFive);
  });
}
