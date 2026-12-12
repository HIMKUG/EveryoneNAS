import 'dart:io';
import 'dart:math';
import 'package:lanvault_app/features/library/files.dart';

void main() {
  for (final n in [1000, 10000]) {
    final rng = Random(4242);
    final hashes = {
      for (int i = 0; i < n; i++)
        '$i': List.generate(16, (_) => rng.nextInt(16).toRadixString(16)).join()
    };
    for (int i = 0; i < 10; i++) {
      hashes['copy$i'] = hashes['$i']!;
    }
    final sw = Stopwatch()..start();
    final hit = similarKeys(hashes);
    stdout.writeln(['bucket', hashes.length, hit.length, sw.elapsedMilliseconds]);
    if (n == 1000) {
      final rows = hashes.entries.toList();
      sw.reset();
      final direct = <String>{};
      for (int i = 0; i < rows.length; i++) {
        for (int j = 0; j < i; j++) {
          if (distance(rows[i].value, rows[j].value) <= 4) {
            direct
              ..add(rows[i].key)
              ..add(rows[j].key);
          }
        }
      }
      stdout.writeln([
        'pairwise',
        rows.length,
        direct.length,
        sw.elapsedMilliseconds,
        hit.containsAll(direct) && direct.containsAll(hit)
      ]);
    }
  }
}
