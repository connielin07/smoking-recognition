import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:smoking_recognition/user_account.dart';
import 'package:smoking_recognition/user_screens.dart';
import 'package:smoking_recognition/watch_motion.dart';
import 'package:smoking_recognition/research.dart';

class AccountFake extends UserAccountApi {
  Map<String, dynamic>? user;
  List<Map<String, dynamic>> items = [];
  List<String> calls = [];
  Map<String, dynamic>? saved;
  bool fail = false;
  @override
  Future<Map<String, dynamic>> state() async => {'user': user};
  @override
  Future<List<Map<String, dynamic>>> records() async => items;
  @override
  Future<Map<String, dynamic>> request(
    String op, [
    Map<String, dynamic>? body,
  ]) async {
    calls.add(op);
    if (fail) throw StateError('驗證失敗');
    if (op == 'login') {
      user = {
        'id': 1,
        'participant_id': 'P000001',
        'email': 'test@example.test',
        'name': '小安',
        'role': 'user',
      };
    }
    if (op == 'logout') user = null;
    return {};
  }

  @override
  Future<void> saveRecord(
    Map<String, dynamic> record, {
    bool claim = false,
  }) async {
    saved = record;
    items = [record];
  }
}

class WatchFake extends WatchSensorGateway {
  final stream = StreamController<Map<String, dynamic>>.broadcast();
  bool failStart = false, failStop = false, pendingStop = false;
  String? stoppedSession;
  @override
  Stream<Map<String, dynamic>> get events => stream.stream;
  @override
  Future<Map<String, dynamic>> status() async => {
    'reachable': true,
    'installed': true,
    'paired': true,
  };
  @override
  Future<WatchStartResult> start() async {
    if (failStart) throw StateError('啟動失敗');
    return const WatchStartResult('00000000-0000-0000-0000-000000000001');
  }

  @override
  Future<void> stop({String? sessionId}) async {
    stoppedSession = sessionId;
    if (pendingStop) {
      throw PlatformException(
        code: 'watch_stop_pending',
        message: '停止指令已排入佇列，等待手錶確認',
      );
    }
    if (failStop) throw StateError('停止失敗');
  }
}

void main() {
  testWidgets(
    'account registration validates confirmation and progresses to code',
    (t) async {
      final api = AccountFake();
      await t.pumpWidget(MaterialApp(home: AccountScreen(api: api)));
      await t.tap(find.text('註冊'));
      await t.pumpAndSettle();
      await t.enterText(
        find.widgetWithText(TextFormField, 'email'),
        'one@example.test',
      );
      await t.enterText(
        find.widgetWithText(TextFormField, '密碼'),
        'Test-password-123',
      );
      await t.enterText(find.widgetWithText(TextFormField, '確認密碼'), 'wrong');
      await t.ensureVisible(find.text('繼續'));
      await t.tap(find.text('繼續'));
      await t.pumpAndSettle();
      expect(find.text('密碼不一致'), findsOneWidget);
      expect(api.calls, isEmpty);
      await t.enterText(
        find.widgetWithText(TextFormField, '確認密碼'),
        'Test-password-123',
      );
      await t.ensureVisible(find.text('繼續'));
      await t.tap(find.text('繼續'));
      await t.pumpAndSettle();
      expect(api.calls, ['register']);
      expect(find.text('六位驗證碼'), findsOneWidget);
    },
  );
  testWidgets(
    'password recovery switches to reset and shows delivery failures',
    (t) async {
      final api = AccountFake();
      await t.pumpWidget(MaterialApp(home: AccountScreen(api: api)));
      await t.tap(find.text('忘記密碼'));
      await t.pumpAndSettle();
      await t.enterText(
        find.widgetWithText(TextFormField, 'email'),
        'one@example.test',
      );
      await t.tap(find.text('繼續'));
      await t.pumpAndSettle();
      expect(find.text('重設密碼'), findsOneWidget);
      api.fail = true;
      await t.enterText(
        find.widgetWithText(TextFormField, '密碼'),
        'Test-password-123',
      );
      await t.enterText(
        find.widgetWithText(TextFormField, '確認密碼'),
        'Test-password-123',
      );
      await t.enterText(find.widgetWithText(TextFormField, '六位驗證碼'), '123456');
      await t.ensureVisible(find.text('繼續'));
      await t.tap(find.text('繼續'));
      await t.pumpAndSettle();
      expect(find.text('驗證失敗'), findsOneWidget);
    },
  );
  testWidgets('user home excludes other accounts and has no research form', (
    t,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final api = AccountFake()
      ..user = {
        'id': 1,
        'email': 'one@example.test',
        'name': '小安',
        'participant_id': 'P000001',
        'role': 'user',
      }
      ..items = [
        {
          'session_id': 'mine',
          'account_id': '1',
          'record_source': 'user_report',
        },
        {
          'session_id': 'other',
          'account_id': '2',
          'record_source': 'simulation',
        },
      ];
    final watch = WatchFake();
    await t.pumpWidget(
      MaterialApp(
        home: UserShell(api: api, gateway: watch),
      ),
    );
    await t.pumpAndSettle();
    expect(find.text('抽菸 · 自行記錄'), findsOneWidget);
    expect(find.text('模擬資料'), findsNothing);
    expect(find.text('流程品質'), findsNothing);
    await t.tap(find.text('設定'));
    await t.pumpAndSettle();
    expect(find.text('研究者設定'), findsNothing);
    await t.pumpWidget(const SizedBox());
    await watch.stream.close();
  });
  testWidgets(
    'hand selections survive sync, persist, and remain isolated by account',
    (t) async {
      SharedPreferences.setMockInitialValues({
        'dominant_2': 'left',
        'wrist_2': 'left',
      });
      final api = AccountFake()
        ..user = {
          'id': 1,
          'email': 'one@example.test',
          'participant_id': 'P000001',
        };
      final watch = WatchFake();
      Future<void> openSettings() async {
        await t.tap(find.text('設定'));
        await t.pumpAndSettle();
      }

      Future<void> chooseRight(String label) async {
        await t.tap(find.byKey(ValueKey('field-$label')));
        await t.pumpAndSettle();
        await t.tap(find.text('右手').last);
        await t.pumpAndSettle();
      }

      Future<void> refresh() async {
        watch.stream.add({'type': 'upload'});
        await t.pumpAndSettle();
      }

      await t.pumpWidget(
        MaterialApp(
          home: UserShell(api: api, gateway: watch),
        ),
      );
      await t.pumpAndSettle();
      await openSettings();
      await chooseRight('慣用手');
      await refresh();
      expect(
        t
            .widget<DropdownButtonFormField<String>>(
              find.byKey(const ValueKey('field-慣用手')),
            )
            .initialValue,
        'right',
      );
      await chooseRight('配戴手');
      await refresh();
      expect(
        t
            .widget<DropdownButtonFormField<String>>(
              find.byKey(const ValueKey('field-配戴手')),
            )
            .initialValue,
        'right',
      );
      await t.ensureVisible(find.text('儲存配戴設定'));
      await t.tap(find.text('儲存配戴設定'));
      await t.pumpAndSettle();
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('dominant_1'), 'right');
      expect(prefs.getString('wrist_1'), 'right');
      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(
        MaterialApp(
          home: UserShell(api: api, gateway: watch),
        ),
      );
      await t.pumpAndSettle();
      await openSettings();
      expect(
        t
            .widget<DropdownButtonFormField<String>>(
              find.byKey(const ValueKey('field-慣用手')),
            )
            .initialValue,
        'right',
      );
      api.user = {
        'id': 2,
        'email': 'two@example.test',
        'participant_id': 'P000002',
      };
      await refresh();
      expect(
        t
            .widget<DropdownButtonFormField<String>>(
              find.byKey(const ValueKey('field-慣用手')),
            )
            .initialValue,
        'left',
      );
      expect(
        t
            .widget<DropdownButtonFormField<String>>(
              find.byKey(const ValueKey('field-配戴手')),
            )
            .initialValue,
        'left',
      );
      expect(prefs.getString('dominant_1'), 'right');
      await t.pumpWidget(const SizedBox());
      await watch.stream.close();
    },
  );
  testWidgets('signed-in greeting uses email when nickname is empty', (
    t,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final api = AccountFake()
      ..user = {
        'id': '4',
        'email': 'one@example.test',
        'name': '',
        'participant_id': 'P000004',
      };
    final watch = WatchFake();
    await t.pumpWidget(
      MaterialApp(
        home: UserShell(api: api, gateway: watch),
      ),
    );
    await t.pumpAndSettle();
    expect(find.text('你好，one@example.test'), findsOneWidget);
    expect(find.text('你好，訪客'), findsNothing);
    api.user = {
      'id': '5',
      'email': 'two@example.test',
      'name': '   ',
      'participant_id': 'P000005',
    };
    watch.stream.add({'type': 'account'});
    await t.pumpAndSettle();
    expect(find.text('你好，two@example.test'), findsOneWidget);
    expect(find.text('你好，one@example.test'), findsNothing);
    api.user!['name'] = ' 小安 ';
    watch.stream.add({'type': 'account'});
    await t.pumpAndSettle();
    expect(find.text('你好，小安'), findsOneWidget);
    api.user = null;
    watch.stream.add({'type': 'account'});
    await t.pumpAndSettle();
    expect(find.text('你好，訪客'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await watch.stream.close();
  });
  testWidgets('manual recording stores ownership and retries stop failure', (
    t,
  ) async {
    final api = AccountFake(), watch = WatchFake();
    await t.pumpWidget(
      MaterialApp(
        home: UserRecordingScreen(
          gateway: watch,
          api: api,
          contextData: const {
            'account_id': '1',
            'dominant_hand': 'right',
            'wearing_wrist': 'left',
            'record_source': 'user_report',
          },
        ),
      ),
    );
    await t.pump();
    await t.pump();
    expect(api.saved?['account_id'], '1');
    expect(api.saved?['record_source'], 'user_report');
    expect(find.text('流程品質'), findsNothing);
    watch.failStop = true;
    await t.tap(find.text('結束並保存'));
    await t.pump();
    expect(find.text('停止失敗'), findsOneWidget);
    expect(api.calls, isEmpty);
    await t.pumpWidget(const SizedBox());
    await watch.stream.close();
  });
  testWidgets('unexpected Watch stop stays visible with interruption reason', (
    t,
  ) async {
    final api = AccountFake(), watch = WatchFake();
    await t.pumpWidget(
      MaterialApp(
        home: UserRecordingScreen(
          gateway: watch,
          api: api,
          contextData: const {},
        ),
      ),
    );
    await t.pumpAndSettle();
    watch.stream.add({
      'type': 'watchState',
      'state': {
        'sessionID': '00000000-0000-0000-0000-000000000001',
        'recording': false,
        'stop_reason': 'scene_background',
      },
    });
    await t.pumpAndSettle();
    expect(find.textContaining('錄製中斷：手錶離開 App'), findsOneWidget);
    expect(find.text('返回'), findsOneWidget);
    expect(api.calls, contains('local-stop'));
    expect(find.byType(UserRecordingScreen), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await watch.stream.close();
  });
  testWidgets(
    'iPhone queued stop targets current session and waits for Watch acknowledgement',
    (t) async {
      final api = AccountFake(), watch = WatchFake()..pendingStop = true;
      await t.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => UserRecordingScreen(
                      gateway: watch,
                      api: api,
                      contextData: const {},
                    ),
                  ),
                ),
                child: const Text('開啟錄製'),
              ),
            ),
          ),
        ),
      );
      await t.tap(find.text('開啟錄製'));
      await t.pumpAndSettle();
      await t.tap(find.text('結束並保存'));
      await t.pumpAndSettle();
      expect(watch.stoppedSession, '00000000-0000-0000-0000-000000000001');
      expect(find.text('停止指令已排入佇列，等待手錶確認'), findsOneWidget);
      expect(find.byType(UserRecordingScreen), findsOneWidget);
      expect(api.calls, isEmpty);
      watch.stream.add({
        'type': 'watchState',
        'state': {
          'sessionID': '00000000-0000-0000-0000-000000000001',
          'recording': false,
          'stop_reason': 'user_stop',
        },
      });
      await t.pumpAndSettle();
      expect(api.calls, ['local-stop']);
      expect(find.byType(UserRecordingScreen), findsNothing);
      await t.pumpWidget(const SizedBox());
      await watch.stream.close();
    },
  );
  testWidgets('start failure does not create a record', (t) async {
    final api = AccountFake(), watch = WatchFake()..failStart = true;
    await t.pumpWidget(
      MaterialApp(
        home: UserRecordingScreen(
          gateway: watch,
          api: api,
          contextData: const {},
        ),
      ),
    );
    await t.pump();
    await t.pump();
    expect(api.saved, isNull);
    expect(find.text('啟動失敗'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await watch.stream.close();
  });
}
