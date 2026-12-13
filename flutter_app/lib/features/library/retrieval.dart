import 'dart:math';

/// Offsets refer to Dart UTF-16 strings, so the excerpt can be found exactly.
typedef Passage = ({String file, int start, String text, double score});
final _words = RegExp(r'[a-zA-Z0-9_]+|[\u3400-\u9fff]+');

Set<String> terms(String s) {
  final result = <String>{};
  for (final m in _words.allMatches(s.toLowerCase())) {
    final t = m[0]!;
    if (t.codeUnitAt(0) < 0x3400 || t.length == 1) {
      result.add(t);
    } else {
      for (int i = 1; i < t.length; i++) {
        result.add(t.substring(i - 1, i + 1));
      }
    }
  }
  return result;
}

List<Passage> retrieve(Map<String, String> documents, String question,
    {bool summarize = false}) {
  final words = terms(question);
  final rows =
      <({String file, int start, String text, Map<String, int> hits})>[];
  final count = <String, int>{};
  for (final doc in documents.entries) {
    final text = doc.value;
    for (int start = 0; start < text.length; start += 720) {
      int end = min(start + 820, text.length);
      if (start > 0 && text.codeUnitAt(start) & 0xfc00 == 0xdc00) start++;
      if (end < text.length && text.codeUnitAt(end) & 0xfc00 == 0xdc00) end--;
      final chunk = text.substring(start, end);
      final lower = chunk.toLowerCase();
      final hits = <String, int>{};
      if (!summarize) {
        final keys = terms(chunk);
        for (final word in words) {
          if (!keys.contains(word)) continue;
          hits[word] = word.allMatches(lower).length;
          count[word] = (count[word] ?? 0) + 1;
        }
      }
      rows.add((file: doc.key, start: start, text: chunk, hits: hits));
      if (end >= text.length || summarize) break;
    }
  }
  final scored = <Passage>[];
  for (final row in rows) {
    double score = 0;
    for (final hit in row.hits.entries) {
      final idf = log(
          1 + (rows.length - count[hit.key]! + 0.5) / (count[hit.key]! + 0.5));
      score += idf *
          hit.value *
          2.2 /
          (hit.value + 1.2 * (.25 + .75 * row.text.length / 820));
    }
    if (score == 0 && !summarize) continue;
    scored
        .add((file: row.file, start: row.start, text: row.text, score: score));
  }
  scored.sort((a, b) {
    final byScore = b.score.compareTo(a.score);
    if (byScore != 0) return byScore;
    return a.file == b.file
        ? a.start.compareTo(b.start)
        : a.file.compareTo(b.file);
  });
  final result = <Passage>[];
  final taken = <String, int>{};
  for (final item in scored) {
    if ((taken[item.file] ?? 0) >= 2) continue;
    taken[item.file] = (taken[item.file] ?? 0) + 1;
    result.add(item);
    if (result.length >= 8) break;
  }
  return result;
}
