import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import '../library/files.dart';

const capabilities = {
  'catalog.read': '读取选中文件的名称、大小、类型及修改时间',
  'file.read': '按编号读取选中文件内容',
  'tags.propose': '提交标签建议，等待用户确认'
};

class PluginManifest {
  PluginManifest._(this.id, this.name, this.version, this.permissions);
  final String id, name, version;
  final Set<String> permissions;
  factory PluginManifest.parse(String text) {
    if (text.length > 16384) throw const FormatException('清单超过 16 KiB');
    final json = jsonDecode(text) as Json;
    if (json['api'] != 1 ||
        json['id'] is! String ||
        !RegExp(r'^[a-z0-9][a-z0-9.-]{2,80}$').hasMatch(json['id'])) {
      throw const FormatException('插件编号或 API 版本无效');
    }
    for (final key in ['name', 'version']) {
      if (json[key] is! String ||
          (json[key] as String).trim().isEmpty ||
          json[key].length > 80) {
        throw const FormatException('插件名称或版本无效');
      }
    }
    final perms = Set<String>.from(json['permissions'] as List);
    if (!perms.contains('catalog.read') ||
        !capabilities.keys.toSet().containsAll(perms)) {
      throw const FormatException('插件申请了不支持的权限');
    }
    return PluginManifest._(json['id'], json['name'], json['version'], perms);
  }
}

class TagProposal {
  TagProposal(this.entry, this.tags);
  final Entry entry;
  final String tags;
}

class PluginGrant {
  PluginGrant(this.plugin, List<Entry> files)
      : entries = List.unmodifiable(files);
  final PluginManifest plugin;
  final List<Entry> entries;
  final secret = token(32);
  final expires = DateTime.now().add(const Duration(hours: 1));
  final suggestions = <TagProposal>[];
  bool revoked = false;
  bool get valid => !revoked && DateTime.now().isBefore(expires);
}

class PluginHost extends ChangeNotifier {
  final _grants = <String, PluginGrant>{};
  List<PluginGrant> get active => List.unmodifiable(_grants.values);
  HttpServer? _http;
  Timer? _timer;
  String get endpoint => 'http://127.0.0.1:${_http!.port}/v1';
  Future<PluginGrant> authorize(
      PluginManifest plugin, List<Entry> entries) async {
    if (entries.isEmpty || entries.any((e) => e.remote)) {
      throw StateError('请先选择本机文件');
    }
    if (_http == null) {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      if (_http != null) {
        await server.close(force: true);
      } else {
        _http = server;
        server.listen(_handle);
      }
    }
    final grant = PluginGrant(plugin, entries);
    _grants[grant.secret] = grant;
    _timer ??= Timer.periodic(const Duration(minutes: 1), (_) {
      for (final g in active) {
        if (!g.valid) revoke(g);
      }
    });
    notifyListeners();
    return grant;
  }

  void revoke(PluginGrant grant) {
    grant.revoked = true;
    _grants.remove(grant.secret);
    if (_grants.isEmpty) close();
    notifyListeners();
  }

  void close() {
    _timer?.cancel();
    _timer = null;
    for (final grant in _grants.values) {
      grant.revoked = true;
    }
    _grants.clear();
    _http?.close(force: true);
    _http = null;
  }

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    try {
      res.headers.set('Cache-Control', 'no-store');
      res.headers.set('X-Content-Type-Options', 'nosniff');
      if (req.connectionInfo?.remoteAddress.isLoopback != true ||
          req.headers.host != '127.0.0.1' ||
          req.headers.value('Origin') != null) {
        res.statusCode = 403;
        return;
      }
      final auth = req.headers.value('Authorization') ?? '';
      final g = auth.startsWith('Bearer ') ? _grants[auth.substring(7)] : null;
      if (g == null || !g.valid) {
        res.statusCode = 401;
        return;
      }
      void json(Object obj) {
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode(obj));
      }

      if (req.method == 'GET' && req.uri.path == '/v1/catalog') {
        json({
          'api': 1,
          'plugin': g.plugin.id,
          'expires': g.expires.toUtc().toIso8601String(),
          'files': [
            for (final (i, e) in g.entries.indexed)
              {
                'id': i,
                'name': e.title,
                'bytes': e.size,
                'mtime_ms': e.stamp,
                'category': e.category
              }
          ]
        });
        return;
      }
      final parts = req.uri.pathSegments;
      if (parts.length != 3 ||
          parts.first != 'v1' ||
          !{'files', 'tags'}.contains(parts[1])) {
        res.statusCode = 404;
        return;
      }
      final i = int.tryParse(parts[2]) ?? -1;
      if (i < 0 || i >= g.entries.length) {
        res.statusCode = 404;
        return;
      }
      final e = g.entries[i];
      if (req.method == 'GET' &&
          parts[1] == 'files' &&
          g.plugin.permissions.contains('file.read')) {
        final file = await e.checked();
        res.headers.contentType = ContentType.binary;
        res.contentLength = e.size;
        await res.addStream(file.openRead().takeWhile((_) => g.valid));
        return;
      }
      if (req.method == 'POST' &&
          parts[1] == 'tags' &&
          g.plugin.permissions.contains('tags.propose')) {
        if (req.contentLength < 1 || req.contentLength > 4096) {
          res.statusCode = 413;
          return;
        }
        final data = jsonDecode(await utf8.decoder
            .bind(req)
            .join()
            .timeout(const Duration(seconds: 6)));
        final tags = (data['tags'] as String).trim();
        if (tags.isEmpty || tags.length > 180) {
          res.statusCode = 400;
          return;
        }
        await e.checked();
        if (!g.valid || g.suggestions.length >= 100) {
          res.statusCode = 403;
          return;
        }
        g.suggestions.removeWhere((p) => p.entry == e);
        g.suggestions.add(TagProposal(e, tags));
        notifyListeners();
        res.statusCode = 202;
        json({'state': 'pending'});
        return;
      }
      res.statusCode = 403;
    } on FileSystemException {
      try {
        res.statusCode = 409;
      } catch (_) {}
    } catch (_) {
      try {
        res.statusCode = 400;
      } catch (_) {}
    } finally {
      try {
        await res.close();
      } catch (_) {}
    }
  }
}
