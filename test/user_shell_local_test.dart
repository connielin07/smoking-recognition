import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:smoking_recognition/user_account.dart';
import 'package:smoking_recognition/user_screens.dart';
import 'package:smoking_recognition/watch_motion.dart';

class OfflineAccount extends UserAccountApi {
  final pending = Completer<Map<String, dynamic>>();
  int requests = 0, reads = 0;
  Completer<List<Map<String, dynamic>>>? pendingRecords;
  List<Map<String, dynamic>> items = [];
  @override
  Future<Map<String, dynamic>> state() async => {
    'user': {'id': '7', 'name': 'Local User', 'email': 'local@example.com'},
  };
  @override
  Future<List<Map<String, dynamic>>> records() async {
    reads++;
    return pendingRecords == null ? items : await pendingRecords!.future;
  }

  @override
  Future<Map<String, dynamic>> request(
    String op, [
    Map<String, dynamic>? body,
  ]) {
    requests++;
    return pending.future;
  }
}

class LocalWatch extends WatchSensorGateway {
  final controller = StreamController<Map<String, dynamic>>.broadcast();
  Completer<Map<String, dynamic>>? pendingStatus;
  @override
  Stream<Map<String, dynamic>> get events => controller.stream;
  @override
  Future<Map<String, dynamic>> status() async =>
      pendingStatus == null ? {} : await pendingStatus!.future;
}

void main() {
  testWidgets(
    'local account and history load while server is pending; Watch events stay local',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final api = OfflineAccount(), watch = LocalWatch();
      await tester.pumpWidget(
        MaterialApp(
          home: UserShell(api: api, gateway: watch),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Local User'), findsWidgets);
      expect(api.reads, greaterThan(0));
      expect(api.requests, 1);
      for (var i = 0; i < 5; i++) {
        watch.controller.add({'type': 'watchState'});
      }
      await tester.pumpAndSettle();
      expect(api.requests, 1);
      api.pending.completeError(StateError('offline'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Local User'), findsWidgets);
      await tester.pumpWidget(const SizedBox());
      await watch.controller.close();
    },
  );
  testWidgets('Watch activation cannot hold back local history or account', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final api = OfflineAccount()
      ..items = [
        {
          'session_id': 'local',
          'account_id': '7',
          'record_source': 'user_report',
          'start_unix_s': 1700000000,
          'end_unix_s': 1700000060,
        },
      ];
    final watch = LocalWatch()
      ..pendingStatus = Completer<Map<String, dynamic>>();
    await tester.pumpWidget(
      MaterialApp(
        home: UserShell(api: api, gateway: watch),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Local User'), findsWidgets);
    expect(find.text('抽菸 · 自行記錄'), findsOneWidget);
    expect(api.requests, 1);
    watch.pendingStatus!.complete({'reachable': true});
    await tester.pumpAndSettle();
    expect(find.text('Apple Watch 已連線'), findsOneWidget);
    api.pending.complete({});
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    await watch.controller.close();
  });
  testWidgets(
    'first screen and account render before a cold history scan completes',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final api = OfflineAccount()
        ..pendingRecords = Completer<List<Map<String, dynamic>>>();
      final watch = LocalWatch();
      await tester.pumpWidget(
        MaterialApp(
          home: UserShell(api: api, gateway: watch),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Local User'), findsWidgets);
      expect(find.text('開始記錄抽菸'), findsOneWidget);
      api.pendingRecords!.complete([]);
      await tester.pumpAndSettle();
      api.pending.complete({});
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
      await watch.controller.close();
    },
  );
}
