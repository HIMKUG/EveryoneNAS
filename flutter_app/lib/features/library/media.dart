part of 'library_screen.dart';

extension _Media on _LibraryScreenState {
  Future<String> recognizeText(Entry e) async {
    final file = await e.checked();
    if (Platform.isWindows) {
      final root = Platform.environment['SystemRoot'] ?? r'C:\Windows';
      final program = p.join(
          root, 'System32', 'WindowsPowerShell', 'v1.0', 'powershell.exe');
      final script = await rootBundle.loadString('assets/helpers/ocr.ps1');
      final process = await Process.start(program, [
        '-NoProfile',
        '-NonInteractive',
        '-WindowStyle',
        'Hidden',
        '-Command',
        script
      ], environment: {
        'EVERYONENAS_OCR_FILE': file.path
      });
      final out = utf8.decoder.bind(process.stdout).join();
      final err = process.stderr.drain<void>();
      final code = await process.exitCode.timeout(const Duration(seconds: 45),
          onTimeout: () {
        process.kill();
        return -1;
      });
      await err;
      final text = await out;
      if (code == 0) {
        return text.replaceAll(
            RegExp(r'(?<=[\u3400-\u9fff]) +(?=[\u3400-\u9fff])'), '');
      }
    }
    return convert(
        file.path, 'tesseract', [file.path, 'stdout', '-l', 'chi_sim+eng']);
  }

  Future<Uint8List> _requestBytes(Uri uri, int maxBytes) async {
    final http = HttpClient()..connectionTimeout = const Duration(seconds: 12);
    try {
      final req = await http.getUrl(uri);
      req.followRedirects = false;
      final res = await req.close().timeout(const Duration(seconds: 20));
      if (res.statusCode != 200) {
        throw HttpException('${uri.host} 返回 ${res.statusCode}');
      }
      final buf = BytesBuilder(copy: false);
      await for (final bytes in res.timeout(const Duration(seconds: 45))) {
        if (buf.length + bytes.length > maxBytes) {
          throw const FormatException('响应超过预期大小');
        }
        buf.add(bytes);
      }
      return buf.takeBytes();
    } finally {
      http.close(force: true);
    }
  }

  Future<void> matchPosters() async {
    final catalog = {
      for (final f in lib.files)
        if (!f.remote) f.path.toLowerCase(): f
    };
    int n = 0;
    for (final e in catalog.values
        .where((f) => videos.contains(f.ext) || sounds.contains(f.ext))) {
      final stem = p.withoutExtension(e.path).toLowerCase();
      final parent = p.dirname(stem);
      for (final base in [
        '$stem-poster',
        stem,
        p.join(parent, 'poster'),
        p.join(parent, 'cover'),
        p.join(parent, 'folder')
      ]) {
        final image = catalog['$base.jpg'] ??
            catalog['$base.png'] ??
            catalog['$base.webp'];
        if (image != null) {
          lib.details(e)['poster'] = image.path;
          n++;
          break;
        }
      }
    }
    await lib.save();
    report('已匹配 $n 个本地封面。支持同名图片、poster、cover 和 folder。');
  }

  Future<void> tvMetadata(Entry e) async {
    final input = await form('匹配剧集资料', {'剧名': e.series},
        note: '向 TVmaze 发送上面的剧名。选择匹配结果后，会下载剧集海报。不会上传视频。', ok: '搜索');
    if (input == null) return;
    final uri =
        Uri.https('api.tvmaze.com', '/search/shows', {'q': input.first});
    final matches =
        jsonDecode(utf8.decode(await _requestBytes(uri, 3000000))) as List;
    final labels = [
      for (final m in matches)
        '${m["show"]["name"]} · ${m["show"]["premiered"] ?? "未知年份"}'
    ];
    final item = await choose('选择匹配的 TVmaze 剧集', labels);
    if (item == null) return;
    final show = matches[labels.indexOf(item)]['show'];
    final cover = Uri.tryParse(show['image']?['medium'] ?? '');
    if (cover != null &&
        cover.scheme == 'https' &&
        cover.host == 'static.tvmaze.com') {
      final bytes = await _requestBytes(cover, 4000000);
      final file = File(p.join(lib.home!.path, 'covers', '${show['id']}.jpg'));
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes);
      lib.details(e)['poster'] = file.path;
    }
    lib.details(e).addAll({
      'title': '${show['name']} · ${e.title}',
      'credit': 'TVmaze · CC BY-SA · ${show["url"]}',
      'summary':
          (show['summary'] ?? '').toString().replaceAll(RegExp('<[^>]+>'), '')
    });
    await lib.save();
    report('已匹配 $item · TVmaze');
  }
}
