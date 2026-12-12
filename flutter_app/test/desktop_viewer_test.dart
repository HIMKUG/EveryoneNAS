import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lanvault_app/bridge/lanvault_bridge.dart';
import 'package:lanvault_app/features/desktop/desktop_viewer.dart';
import 'package:lanvault_app/theme/neu_theme.dart';
import 'package:material_ui/material_ui.dart';

// Synthetic black 16x9 JPEG. No desktop capture or real input is used here.
const _frame =
    '/9j/4AAQSkZJRgABAQEAYABgAAD/2wBDAAMCAgMCAgMDAwMEAwMEBQgFBQQEBQoHBwYIDAoMDAsKCwsNDhIQDQ4RDgsLEBYQERMUFRUVDA8XGBYUGBIUFRT/2wBDAQMEBAUEBQkFBQkUDQsNFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBT/wAARCAAJABADASIAAhEBAxEB/8QAHwAAAQUBAQEBAQEAAAAAAAAAAAECAwQFBgcICQoL/8QAtRAAAgEDAwIEAwUFBAQAAAF9AQIDAAQRBRIhMUEGE1FhByJxFDKBkaEII0KxwRVS0fAkM2JyggkKFhcYGRolJicoKSo0NTY3ODk6Q0RFRkdISUpTVFVWV1hZWmNkZWZnaGlqc3R1dnd4eXqDhIWGh4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uHi4+Tl5ufo6erx8vP09fb3+Pn6/8QAHwEAAwEBAQEBAQEBAQAAAAAAAAECAwQFBgcICQoL/8QAtREAAgECBAQDBAcFBAQAAQJ3AAECAxEEBSExBhJBUQdhcRMiMoEIFEKRobHBCSMzUvAVYnLRChYkNOEl8RcYGRomJygpKjU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6goOEhYaHiImKkpOUlZaXmJmaoqOkpaanqKmqsrO0tba3uLm6wsPExcbHyMnK0tPU1dbX2Nna4uPk5ebn6Onq8vP09fb3+Pn6/9oADAMBAAIRAxEAPwD8qqKKKAP/2Q==';
const _peer = PairedPeerModel(
  deviceId: 'peer-id',
  deviceName: 'Windows 电脑',
  osType: 'windows',
);

class _PeerBridge implements LanVaultBridge {
  final List<bool> requested = [];
  final List<String> closed = [];
  final List<int> cursors = [];
  final List<Map<String, Object?>> events = [];
  Completer<String>? request;
  String status = 'pending';
  bool control = false;
  int timeouts = 0;

  @override
  Future<String> desktopRequest(String deviceId, bool control) async {
    expect(deviceId, _peer.deviceId);
    requested.add(control);
    return request == null ? 'session' : await request!.future;
  }

  @override
  Future<Map<String, dynamic>> desktopPoll(String id, int after) async {
    expect(id, 'session');
    cursors.add(after);
    if (timeouts > 0) {
      timeouts--;
      throw TimeoutException('test');
    }
    return {
      'status': status,
      'control': control,
      'seq': 1,
      'width': 16,
      'height': 9,
      'jpeg_base64': after == 0 && status == 'active' ? _frame : null,
    };
  }

  @override
  Future<void> desktopInput(
      String id, List<Map<String, Object?>> events) async {
    expect(id, 'session');
    this.events.addAll(events);
  }

  @override
  Future<void> desktopClose(String id) async => closed.add(id);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _open(WidgetTester tester, _PeerBridge bridge) async {
  tester.view.physicalSize = const Size(360, 760);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(MaterialApp(
    theme: buildLanVaultTheme(),
    home: Builder(
        builder: (context) => Scaffold(
                body: TextButton(
              child: const Text('打开'),
              onPressed: () =>
                  Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => DesktopViewer(bridge: bridge, peer: _peer),
              )),
            ))),
  ));
  await tester.tap(find.text('打开'));
  await tester.pumpAndSettle();
  expect(bridge.requested, isEmpty);
}

final _surface = find.byKey(const ValueKey('desktop-surface'));

Future<void> _connect(WidgetTester tester, _PeerBridge bridge,
    {bool requestControl = true}) async {
  await _open(tester, bridge);
  await tester.tap(find.text(requestControl ? '请求控制' : '仅查看'));
  await tester.pump();
  expect(find.text('等待对方确认'), findsOneWidget);
  expect(bridge.requested, [requestControl]);
  bridge.status = 'active';
  await tester.pump(const Duration(milliseconds: 710));
  // Engine JPEG decoding runs outside the widget test's fake clock.
  for (var i = 0; i < 40 && _surface.evaluate().isEmpty; i++) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump();
  }
  expect(_surface, findsOneWidget);
  await tester.pump(const Duration(milliseconds: 200));
  expect(bridge.cursors.last, 1);
}

void main() {
  testWidgets(
      'transient read failure resumes the same session without replaying input',
      (tester) async {
    final bridge = _PeerBridge()..control = true;
    await _connect(tester, bridge);
    bridge.timeouts = 1;
    await tester.pump(const Duration(milliseconds: 170));
    await tester.pump();
    expect(find.text('正在重连'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(find.text('允许控制'), findsOneWidget);
    expect(bridge.requested, [true]);
    expect(bridge.events, isEmpty);
    await tester.tap(find.text('断开'));
    await tester.pumpAndSettle();
    expect(bridge.closed, ['session']);
  });

  testWidgets(
      'viewer receives only the intersection of requested and granted access',
      (tester) async {
    for (final requestControl in [true, false]) {
      final bridge = _PeerBridge()..control = !requestControl;
      await _connect(tester, bridge, requestControl: requestControl);
      expect(find.text('只读查看'), findsOneWidget);
      await tester.tap(_surface);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
      await tester.pump(const Duration(milliseconds: 100));
      expect(bridge.events, isEmpty);
      await tester.tap(find.text('断开'));
      await tester.pumpAndSettle();
      expect(bridge.closed, ['session']);
      expect(find.text('打开'), findsOneWidget);
    }
  });

  testWidgets(
      'controlled input stays inside the frame; closure cancels queued input',
      (tester) async {
    final bridge = _PeerBridge()..control = true;
    await _connect(tester, bridge);
    expect(find.text('允许控制'), findsOneWidget);
    final rect = tester.getRect(_surface);
    expect(rect.width / rect.height, closeTo(16 / 9, .001));
    await tester.tapAt(rect.topCenter - const Offset(0, 24));
    await tester.pump(const Duration(milliseconds: 50));
    expect(bridge.events, isEmpty);
    await tester
        .tapAt(rect.topLeft + Offset(rect.width * .25, rect.height * .75));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    await tester.pump(const Duration(milliseconds: 50));
    expect(bridge.events.map((e) => e['type']),
        ['button', 'button', 'key', 'key']);
    expect(bridge.events.map((e) => e['down']), [true, false, true, false]);
    expect(bridge.events.first['x'], closeTo(.25, .001));
    expect(bridge.events.first['y'], closeTo(.75, .001));
    expect(bridge.events.last['key'], 'KeyA');
    await tester.tap(_surface);
    await tester.tap(find.text('断开'));
    await tester.pumpAndSettle();
    expect(bridge.events, hasLength(4));
    expect(bridge.closed, ['session']);
  });

  testWidgets('a request that completes after leaving is closed immediately',
      (tester) async {
    final bridge = _PeerBridge()..request = Completer<String>();
    await _open(tester, bridge);
    await tester.tap(find.text('仅查看'));
    await tester.pump();
    await tester.tap(find.text('断开'));
    await tester.pumpAndSettle();
    bridge.request!.complete('late');
    await tester.pump();
    expect(bridge.closed, ['late']);
    expect(bridge.cursors, isEmpty);
  });

  testWidgets('denied requests never show a frame or send input',
      (tester) async {
    final bridge = _PeerBridge()..status = 'closed';
    await _open(tester, bridge);
    await tester.tap(find.text('请求控制'));
    await tester.pumpAndSettle();
    expect(find.text('对端未批准本次连接。'), findsOneWidget);
    expect(_surface, findsNothing);
    expect(bridge.events, isEmpty);
    expect(bridge.closed, ['session']);
  });

  testWidgets('unanswered requests time out and stop polling', (tester) async {
    final bridge = _PeerBridge();
    await _open(tester, bridge);
    await tester.tap(find.text('仅查看'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 46));
    expect(find.textContaining('连接请求已过期'), findsOneWidget);
    expect(bridge.closed, ['session']);
    final polls = bridge.cursors.length;
    await tester.pump(const Duration(seconds: 2));
    expect(bridge.cursors, hasLength(polls));
  });

  testWidgets('backgrounding clears the screen and never auto-reconnects',
      (tester) async {
    final bridge = _PeerBridge()..control = true;
    await _connect(tester, bridge);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(seconds: 2));
    expect(_surface, findsNothing);
    expect(bridge.closed, ['session']);
    expect(bridge.requested, [true]);
    expect(find.text('连接已结束'), findsOneWidget);
  });
}
