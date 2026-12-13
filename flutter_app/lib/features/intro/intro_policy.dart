import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

enum IntroPlayback { firstFive, never, always }

/// A launch is counted when the app starts, even if the user skips the film.
/// Rebuilding the shell or resuming the app cannot consume another launch.
class IntroPolicy extends ChangeNotifier {
  IntroPolicy({File? preferencesFile}) : _file = preferencesFile;

  static final instance = IntroPolicy();
  static const _android = MethodChannel('com.lanvault.app/keep_alive');
  static const _filename = 'intro_prefs.json';
  static const _limit = 5;

  File? _file;
  Future<bool>? _launch;
  IntroPlayback _mode = IntroPlayback.firstFive;
  int _starts = 0;
  bool _saving = false;

  IntroPlayback get mode => _mode;
  int get remaining => _limit - _starts;
  bool get saving => _saving;

  Future<bool> beginLaunch() => _launch ??= _recordLaunch();

  // Use the same private directory as AppearanceController. A separate file
  // avoids a theme update overwriting the number of starts.
  Future<File> _preferences() async {
    if (_file != null) return _file!;
    String? dir;
    if (!kIsWeb && Platform.isWindows) {
      final local = Platform.environment['LOCALAPPDATA'];
      if (local != null && local.isNotEmpty) {
        dir = '$local${Platform.pathSeparator}EveryoneNAS';
      }
    } else if (!kIsWeb && Platform.isAndroid) {
      dir = await _android.invokeMethod<String>('getFilesDir');
    }
    if (dir == null || dir.isEmpty) {
      throw const FileSystemException('未找到应用设置目录');
    }
    return _file = File('$dir${Platform.pathSeparator}$_filename');
  }

  Future<bool> _recordLaunch() async {
    try {
      final file = await _preferences().timeout(const Duration(seconds: 1));
      if (await file.exists()) {
        final data = jsonDecode(await file.readAsString());
        if (data is! Map<String, dynamic> ||
            data['starts'] is! int ||
            (data['starts'] as int) < 0) {
          throw const FormatException('启动记录无效');
        }
        _starts = (data['starts'] as int).clamp(0, _limit);
        _mode = IntroPlayback.values.firstWhere(
          (mode) => mode.name == data['mode'],
          orElse: () => IntroPlayback.firstFive,
        );
      }
      final eligible = _starts < _limit;
      if (eligible) {
        _starts++;
        await _write(file, _mode);
      }
      return _mode == IntroPlayback.always ||
          (_mode == IntroPlayback.firstFive && eligible);
    } on Object catch (error) {
      // Don't replay endlessly or prevent the app from opening when storage
      // is unavailable. The user can repair a bad file by choosing a mode.
      debugPrint('Skipping intro: $error');
      _starts = _limit;
      return false;
    }
  }

  Future<void> setMode(IntroPlayback next) async {
    if (_saving) return;
    _saving = true;
    notifyListeners();
    try {
      await _launch;
      final file = await _preferences().timeout(const Duration(seconds: 1));
      await _write(file, next);
      _mode = next;
    } finally {
      _saving = false;
      notifyListeners();
    }
  }

  Future<void> _write(File file, IntroPlayback mode) async {
    await file.parent.create(recursive: true);
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(
      jsonEncode({'starts': _starts, 'mode': mode.name}),
      flush: true,
    );
    await temp.rename(file.path);
  }
}
