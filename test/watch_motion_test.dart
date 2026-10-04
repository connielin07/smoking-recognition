import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smoking_recognition/watch_motion.dart';
import 'package:smoking_recognition/research.dart';
import 'package:smoking_recognition/watch_screens.dart';

class FakeWatch extends WatchSensorGateway {
  final controller = StreamController<Map<String, dynamic>>.broadcast();
  bool failStart = false, failStop = false;
  @override
  Stream<Map<String, dynamic>> get events => controller.stream;
  @override
  Future<WatchStartResult> start() async {
    if (failStart) throw StateError('Watch unavailable');
    return const WatchStartResult('one');
  }

  @override
  Future<void> stop({String? sessionId}) async {
    if (failStop) throw StateError('Stop failed; stop on Watch');
  }
}

Map<String, dynamic> row(int seq) => {
  'sequence': seq,
  'timestamp': 1700000000.125,
  'ax': 1,
  'ay': 2,
  'az': 9.80665,
  'gx': 10,
  'gy': 20,
  'gz': 30,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(WatchSensorGateway.methods, null);
  });
  test('Watch sample preserves timestamp precision and normalized units', () {
    final sample = WatchSensorGateway.decodeSample(row(0));
    expect(sample.timestamp.isUtc, true);
    expect(sample.timestamp.microsecondsSinceEpoch, 1700000000125000);
    expect(sample.az, 9.80665);
    expect(sample.gx, 10.0);
  });
  test(
    'paired Watch is discovered but cannot connect when unreachable',
    () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            WatchSensorGateway.methods,
            (call) async => {
              'paired': true,
              'installed': true,
              'reachable': false,
            },
          );
      final gateway = WatchSensorGateway();
      expect((await gateway.scan()).single.name, 'Apple Watch');
      expect(gateway.isConnected, false);
      await expectLater(gateway.connect('apple-watch'), throwsStateError);
    },
  );
  test('missing companion does not create a simulated Watch', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          WatchSensorGateway.methods,
          (call) async => {
            'paired': true,
            'installed': false,
            'reachable': false,
          },
        );
    expect(await WatchSensorGateway().scan(), isEmpty);
  });
  testWidgets(
    'live screen shows six axes, ignores duplicates and counts gaps',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1000, 1500));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final gateway = FakeWatch();
      await tester.pumpWidget(
        MaterialApp(home: WatchLiveScreen(gateway: gateway)),
      );
      await tester.pump();
      gateway.controller.add({
        'type': 'samples',
        'sessionID': 'one',
        'samples': [row(0), row(0), row(2)],
      });
      await tester.pump();
      expect(find.text('已收到 2 筆 · 即時缺少 1 筆'), findsOneWidget);
      expect(find.text('X: 10.000   Y: 20.000   Z: 30.000'), findsOneWidget);
      expect(find.textContaining('未提供吸菸判定'), findsOneWidget);
      await tester.tap(find.text('停止並儲存 CSV'));
      await tester.pump();
      expect(find.text('開始記錄'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await gateway.controller.close();
    },
  );
  testWidgets('failed stop stays recording and tells user to stop on Watch', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1000, 1500));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final gateway = FakeWatch()..failStop = true;
    await tester.pumpWidget(
      MaterialApp(home: WatchLiveScreen(gateway: gateway)),
    );
    await tester.pump();
    await tester.tap(find.text('停止並儲存 CSV'));
    await tester.pump();
    expect(find.textContaining('Stop failed'), findsOneWidget);
    expect(find.text('停止並儲存 CSV'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await gateway.controller.close();
  });
  testWidgets('sensor startup failure remains retryable', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1000, 1500));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final gateway = FakeWatch()..failStart = true;
    await tester.pumpWidget(
      MaterialApp(home: WatchLiveScreen(gateway: gateway)),
    );
    await tester.pump();
    expect(find.text('Watch unavailable'), findsOneWidget);
    expect(find.text('開始記錄'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await gateway.controller.close();
  });
}
