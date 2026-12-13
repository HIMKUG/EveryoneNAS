import 'dart:async';
import 'package:flutter/foundation.dart';
import 'rclone.dart';

enum TransferStage { waiting, active, retrying, cancelled, failed, done }

class CloudWork {
  CloudWork(this.spec, this.engine);
  final CloudTransfer spec;
  final Rclone engine;
  final cancel = CloudCancel();
  TransferStage stage = TransferStage.waiting;
  CloudProgress? progress;
  DateTime? retryAt;
  int attempts = 0;
  String? issue;
  bool get finished => const {
        TransferStage.done,
        TransferStage.failed,
        TransferStage.cancelled
      }.contains(stage);
  String get label => switch (stage) {
        TransferStage.waiting => '等待中',
        TransferStage.active =>
          attempts == 1 ? '传输中' : '正在重试 · 第 ${attempts - 1} 次',
        TransferStage.retrying =>
          '${(retryAt!.difference(DateTime.now()).inMilliseconds / 1000).ceil().clamp(0, 60)} 秒后重试',
        TransferStage.cancelled => '已取消',
        TransferStage.failed => issue ?? '传输失败',
        TransferStage.done => '已完成',
      };
}

/// One foreground app queue per bridge. Closing a page does not abandon a job.
class CloudQueue extends ChangeNotifier {
  static final _queues = Expando<CloudQueue>();
  static CloudQueue forOwner(Object owner) => _queues[owner] ??= CloudQueue();
  final List<CloudWork> _jobs = [];
  final List<WebDavSession> temporary = [];
  void disconnect(WebDavSession session) {
    for (final work in _jobs.where((j) => j.spec.remote == session).toList()) {
      stop(work);
    }
    session.disconnect();
    temporary.remove(session);
    _jobs.removeWhere((j) => j.spec.remote == session);
    notifyListeners();
  }

  List<CloudWork> get jobs => List.unmodifiable(_jobs);
  int get active => _jobs.where((j) => !j.finished).length;
  bool _running = false;
  CloudWork enqueue(CloudTransfer spec, Rclone engine) {
    if (_jobs.any((j) =>
        !j.finished &&
        j.spec.local == spec.local &&
        j.spec.cloudPath == spec.cloudPath &&
        j.spec.remote.managed == spec.remote.managed)) {
      throw const CloudException('此文件已在传输队列');
    }
    final job = CloudWork(spec, engine);
    _jobs.add(job);
    notifyListeners();
    unawaited(_pump());
    return job;
  }

  void stop(CloudWork item) {
    if (item.finished) return;
    item.cancel.cancel();
    if (item.stage == TransferStage.waiting) {
      item.stage = TransferStage.cancelled;
    }
    notifyListeners();
  }

  void clearFinished() {
    _jobs.removeWhere((job) => job.finished);
    notifyListeners();
  }

  Future<void> _pump() async {
    if (_running) return;
    _running = true;
    try {
      while (true) {
        final job =
            _jobs.where((j) => j.stage == TransferStage.waiting).firstOrNull;
        if (job == null) break;
        Timer? timer;
        try {
          await runTransfer(
              cancel: job.cancel,
              attempt: () async {
                timer?.cancel();
                job.progress = null;
                job.stage = TransferStage.active;
                job.attempts++;
                notifyListeners();
                await job.engine.copy(job.spec, job.cancel, (p) {
                  job.progress = p;
                  notifyListeners();
                });
              },
              onRetry: (seconds) {
                job.retryAt = DateTime.now().add(Duration(seconds: seconds));
                job.stage = TransferStage.retrying;
                notifyListeners();
                timer = Timer.periodic(
                    const Duration(seconds: 1), (_) => notifyListeners());
              });
          job.stage = TransferStage.done;
        } catch (e) {
          job.issue =
              e is CloudException ? e.message : '无法启动传输，请检查 rclone 和目录权限';
          job.stage = job.cancel.cancelled
              ? TransferStage.cancelled
              : TransferStage.failed;
        } finally {
          timer?.cancel();
          while (_jobs.length > 100 && _jobs.first.finished) {
            _jobs.removeAt(0);
          }
          notifyListeners();
        }
      }
    } finally {
      _running = false;
    }
  }
}
