import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:smoking_recognition/research.dart';
import 'package:smoking_recognition/research_screens.dart';
import 'package:smoking_recognition/watch_motion.dart';
import 'package:smoking_recognition/watch_screens.dart';

const sessionId = 'CA20FFC9-5758-4F62-BDF5-E4694C6C496E';
const profile = ResearchProfile(
  participantId: 'P001',
  dominantHand: 'right',
  wearingWrist: 'left',
);
const completed = ResearchSession(
  id: sessionId,
  participantId: 'P001',
  activity: 'simulated_straw',
  posture: 'seated',
  dominantHand: 'right',
  wearingWrist: 'left',
  quality: 'conforming',
  confirmed: true,
  fileName: '$sessionId.csv',
  startUnix: 1700000000.25,
  endUnix: 1700000001.25,
  sampleCount: 21,
  samplingHz: 20,
);

class ResearchWatchFake extends WatchSensorGateway {
  final controller = StreamController<Map<String, dynamic>>.broadcast();
  List<ResearchSession> records = [];
  int saves = 0, starts = 0, shares = 0;
  bool alreadyRecording = false, failSave = false;
  @override
  Stream<Map<String, dynamic>> get events => controller.stream;
  @override
  Future<Map<String, dynamic>> status() async => {
    'paired': true,
    'installed': true,
    'reachable': true,
  };
  @override
  Future<WatchStartResult> start() async {
    starts++;
    return WatchStartResult(sessionId, alreadyRecording: alreadyRecording);
  }

  @override
  Future<void> stop({String? sessionId}) async {}
  @override
  Future<List<ResearchSession>> researchSessions() async => records;
  @override
  Future<void> saveResearch(ResearchSession record) async {
    if (failSave) throw StateError('Storage full');
    saves++;
    records = [record, ...records.where((r) => r.id != record.id)];
  }

  @override
  Future<void> shareResearch(ResearchSession record) async {
    if (!record.canExport) throw StateError('Unconfirmed');
    shares++;
  }
}

Future<void> visible(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(
    finder,
    200,
    scrollable: find
        .descendant(
          of: find.byType(ListView).last,
          matching: find.byType(Scrollable),
        )
        .first,
  );
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
}

Future<void> choose(WidgetTester tester, String label, String value) async {
  final field = find.byKey(ValueKey('field-$label'));
  await visible(tester, field);
  await tester.tap(field);
  await tester.pumpAndSettle();
  await tester.tap(find.text(value).last);
  await tester.pumpAndSettle();
}

Future<void> phone(WidgetTester tester, Widget child) async {
  await tester.binding.setSurfaceSize(const Size(390, 844));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(MaterialApp(theme: researchTheme(), home: child));
  await tester.pumpAndSettle();
}

void main() {
  test('research exports preserve identifiers, unknown counts, Chinese and quoting', () {
    final record = completed.annotated(
      profile: profile,
      activity: 'simulated_straw',
      description: '',
      posture: 'seated',
      quality: 'conforming',
      notes: '中文, "觀察"\n下一行',
      simulatedCount: null,
      confirmed: true,
    );
    expect(record.canExport, true);
    expect(record.toJson()['simulated_count'], null);
    expect(record.annotationCsv, contains('"中文, ""觀察""\n下一行",,true\r\n'));
    expect(
      record.sessionCsv,
      contains(
        '$sessionId,P001,right,left,1700000000.25,1700000001.25,21,20.0',
      ),
    );
    final restored = ResearchSession.fromJson(record.toJson());
    expect(restored.id, sessionId);
    expect(restored.simulatedCount, null);
    expect(restored.notes, record.notes);
  });
  test('pending, legacy, invalid and unconfirmed records cannot export', () {
    expect(const ResearchSession(id: sessionId).canExport, false);
    expect(
      ResearchSession.fromJson({
        'session_id': sessionId,
        'file_name': '$sessionId.csv',
      }).stateLabel,
      '待標注',
    );
    expect(
      completed
          .annotated(
            profile: profile,
            activity: 'simulated_straw',
            description: '',
            posture: 'seated',
            quality: 'pending',
            notes: '',
            confirmed: false,
          )
          .canExport,
      false,
    );
    expect(
      const ResearchSession(id: sessionId, activity: 'other').validSetup,
      false,
    );
  });
  testWidgets('incomplete research form cannot start', (tester) async {
    var submits = 0;
    await phone(
      tester,
      Scaffold(
        body: ResearchAnnotationForm(
          initial: const ResearchSession(id: ''),
          afterRecording: false,
          onSave: (_) async {
            submits++;
          },
        ),
      ),
    );
    await visible(tester, find.text('開始錄製'));
    await tester.tap(find.text('開始錄製'));
    await tester.pumpAndSettle();
    expect(submits, 0);
    expect(find.textContaining('請選擇'), findsWidgets);
    expect(tester.takeException(), null);
  });
  testWidgets('profile settings persist and survive shell restart', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await phone(tester, const ResearchShell());
    await tester.tap(find.text('設定'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), 'P017');
    await choose(tester, '慣用手', '右手');
    await choose(tester, '配戴手', '左手');
    await visible(tester, find.text('儲存設定'));
    await tester.tap(find.text('儲存設定'));
    await tester.pumpAndSettle();
    final saved = (await SharedPreferences.getInstance()).getString(
      'research_profile_v1',
    );
    expect(saved, contains('P017'));
    await tester.pumpWidget(const SizedBox());
    await phone(tester, const ResearchShell());
    expect(find.text('P017'), findsOneWidget);
    expect(find.text('慣用手：右手 · 配戴手：左手'), findsOneWidget);
  });
  testWidgets(
    'unknown simulated count remains blank after quality confirmation',
    (tester) async {
      ResearchSession? saved;
      final pending = completed.annotated(
        profile: profile,
        activity: 'simulated_straw',
        description: '',
        posture: 'seated',
        quality: 'pending',
        notes: '',
        confirmed: false,
      );
      await phone(
        tester,
        Scaffold(
          body: ResearchAnnotationForm(
            initial: pending,
            afterRecording: true,
            onSave: (r) async {
              saved = r;
            },
          ),
        ),
      );
      await choose(tester, '流程品質', '符合流程');
      await visible(tester, find.text('確認並儲存標注'));
      await tester.tap(find.text('確認並儲存標注'));
      await tester.pumpAndSettle();
      expect(saved?.confirmed, true);
      expect(saved?.simulatedCount, null);
      expect(saved?.canExport, true);
    },
  );
  testWidgets('nonconforming recording requires an explanation', (
    tester,
  ) async {
    var saves = 0;
    await phone(
      tester,
      Scaffold(
        body: ResearchAnnotationForm(
          initial: completed,
          afterRecording: true,
          onSave: (_) async {
            saves++;
          },
        ),
      ),
    );
    await choose(tester, '流程品質', '不符合流程');
    await visible(tester, find.text('確認並儲存標注'));
    await tester.tap(find.text('確認並儲存標注'));
    await tester.pumpAndSettle();
    expect(saves, 0);
    expect(find.text('請填寫此欄位'), findsOneWidget);
  });
  testWidgets('already active Watch never receives new participant metadata', (
    tester,
  ) async {
    final gateway = ResearchWatchFake()..alreadyRecording = true;
    addTearDown(gateway.controller.close);
    final draft = completed.annotated(
      profile: const ResearchProfile(
        participantId: 'NEW',
        dominantHand: 'left',
        wearingWrist: 'left',
      ),
      activity: 'drinking',
      description: '',
      posture: 'standing',
      quality: 'pending',
      notes: '',
      confirmed: false,
    );
    await phone(
      tester,
      WatchLiveScreen(gateway: gateway, researchDraft: draft),
    );
    expect(gateway.saves, 0);
    expect(find.textContaining('沿用原紀錄'), findsOneWidget);
    expect(find.text('待標注'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('metadata failure leaves Watch recording and offers an error', (
    tester,
  ) async {
    final gateway = ResearchWatchFake()..failSave = true;
    addTearDown(gateway.controller.close);
    await phone(
      tester,
      WatchLiveScreen(gateway: gateway, researchDraft: completed),
    );
    expect(find.textContaining('RAW 仍由手錶保存'), findsOneWidget);
    expect(find.text('停止並儲存 CSV'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets(
    'delayed CSV enables export without duplicating research record',
    (tester) async {
      final pending = ResearchSession.fromJson(completed.toJson());
      final gateway = ResearchWatchFake()..records = [pending];
      addTearDown(gateway.controller.close);
      await phone(
        tester,
        ResearchDetailScreen(gateway: gateway, initial: pending),
      );
      expect(find.text('等待檔案 · 可先保存標注'), findsOneWidget);
      await visible(tester, find.text('分享三個研究 CSV'));
      final disabled = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, '分享三個研究 CSV'),
      );
      expect(disabled.onPressed, null);
      gateway.records = [completed];
      gateway.controller.add({'type': 'file', 'name': '$sessionId.csv'});
      gateway.controller.add({'type': 'file', 'name': '$sessionId.csv'});
      await tester.pumpAndSettle();
      await visible(tester, find.text('分享三個研究 CSV'));
      await tester.tap(find.text('分享三個研究 CSV'));
      await tester.pumpAndSettle();
      expect(gateway.shares, 1);
      expect(gateway.records, hasLength(1));
    },
  );
  testWidgets(
    'legacy CSV can be annotated without inheriting participant settings',
    (tester) async {
      final legacy = ResearchSession(
        id: sessionId,
        fileName: '$sessionId.csv',
        sampleCount: 21,
        startUnix: 1700000000.25,
        endUnix: 1700000001.25,
      );
      final gateway = ResearchWatchFake()..records = [legacy];
      addTearDown(gateway.controller.close);
      await phone(
        tester,
        ResearchDetailScreen(
          gateway: gateway,
          initial: legacy,
          confirmOnOpen: true,
        ),
      );
      final participant = tester.widget<TextFormField>(
        find.byType(TextFormField).first,
      );
      expect(participant.controller!.text, isEmpty);
      await tester.enterText(find.byType(TextFormField).first, 'P002');
      await choose(tester, '慣用手', '右手');
      await choose(tester, '配戴手', '左手');
      await choose(tester, '活動', '喝水');
      await choose(tester, '姿勢', '坐著');
      await choose(tester, '流程品質', '符合流程');
      await visible(tester, find.text('確認並儲存標注'));
      await tester.tap(find.text('確認並儲存標注'));
      await tester.pumpAndSettle();
      expect(gateway.records.single.participantId, 'P002');
      expect(gateway.records.single.activity, 'drinking');
      expect(gateway.records.single.startUnix, legacy.startUnix);
      expect(gateway.records.single.canExport, true);
    },
  );
  testWidgets('one-activity collection stops into annotation confirmation', (
    tester,
  ) async {
    final gateway = ResearchWatchFake();
    addTearDown(gateway.controller.close);
    await phone(
      tester,
      ResearchSetupScreen(
        gateway: gateway,
        profile: profile,
        onProfile: (_) async {},
      ),
    );
    await choose(tester, '活動', '抽吸管模擬');
    await choose(tester, '姿勢', '坐著');
    await visible(tester, find.text('開始錄製'));
    await tester.tap(find.text('開始錄製'));
    await tester.pumpAndSettle();
    expect(gateway.starts, 1);
    expect(gateway.records.single.id, sessionId);
    expect(gateway.records.single.participantId, 'P001');
    await tester.tap(find.text('停止並儲存 CSV'));
    await tester.pumpAndSettle();
    expect(find.text('確認研究標注'), findsOneWidget);
    expect(find.text('等待檔案 · 可先保存標注'), findsOneWidget);
    expect(find.text('這段錄製做了什麼？'), findsOneWidget);
    expect(tester.takeException(), null);
  });
  testWidgets(
    'other activity requires description and save errors remain retryable',
    (tester) async {
      var saves = 0;
      await phone(
        tester,
        Scaffold(
          body: ResearchAnnotationForm(
            initial: completed,
            afterRecording: false,
            onSave: (_) async {
              saves++;
              throw StateError('Storage full');
            },
          ),
        ),
      );
      await choose(tester, '活動', '其他');
      await visible(tester, find.text('開始錄製'));
      await tester.tap(find.text('開始錄製'));
      await tester.pumpAndSettle();
      expect(saves, 0);
      expect(find.text('請填寫此欄位'), findsOneWidget);
      final description = find.widgetWithText(TextFormField, '其他活動描述');
      await visible(tester, description);
      await tester.enterText(description, '揮手');
      await visible(tester, find.text('開始錄製'));
      await tester.tap(find.text('開始錄製'));
      await tester.pumpAndSettle();
      expect(saves, 1);
      expect(find.textContaining('Storage full'), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, '開始錄製'))
            .onPressed,
        isNotNull,
      );
    },
  );
  testWidgets('keyboard inset and larger text keep setup scrollable', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    tester.view.devicePixelRatio = 1;
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(() {
      tester.view.resetDevicePixelRatio();
      tester.view.resetViewInsets();
      tester.binding.setSurfaceSize(null);
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: researchTheme(),
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(390, 844),
            viewInsets: EdgeInsets.only(bottom: 300),
            textScaler: TextScaler.linear(1.3),
          ),
          child: Scaffold(
            appBar: AppBar(title: const Text('錄製前設定')),
            body: ResearchAnnotationForm(
              initial: completed,
              afterRecording: false,
              onSave: (_) async {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.showKeyboard(find.byType(TextFormField).first);
    await visible(tester, find.text('開始錄製'));
    expect(find.text('開始錄製'), findsOneWidget);
    expect(tester.takeException(), null);
  });
}
