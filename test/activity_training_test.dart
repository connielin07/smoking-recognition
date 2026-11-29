import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smoking_recognition/activity_training.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'training requires imported data before dispatching native evaluation',
    (tester) async {
      var hasData = false;
      var hasEvaluation = false;
      final score = <String, dynamic>{
        'accuracy': 0.5,
        'macro_precision': 0.5,
        'macro_recall': 0.5,
        'macro_f1': 0.5,
        'confusion': List.generate(9, (_) => List.filled(9, 0)),
      };
      final calls = <String>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(ActivityTrainingGateway.methods, (
        call,
      ) async {
        calls.add(call.method);
        if (call.method == 'import') hasData = true;
        if (call.method == 'evaluate') hasEvaluation = true;
        if (call.method == 'status') {
          return <String, dynamic>{
            'busy': false,
            'dataset_id': hasData ? 'id' : '',
            'progress': 'ready',
            if (hasEvaluation)
              'evaluation': <String, dynamic>{
                'parity_passed': true,
                'prediction_mismatches': 0,
                'window': score,
                'sample': score,
                'folds': <dynamic>[],
              },
          };
        }
        return null;
      });
      messenger.setMockMethodCallHandler(
        const MethodChannel('smoking/activity_training_progress'),
        (call) async => null,
      );
      await tester.pumpWidget(const MaterialApp(home: ActivityTrainingPage()));
      await tester.pumpAndSettle();
      var validate = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, '開始 LOSO 驗證'),
      );
      expect(validate.onPressed, isNull);
      await tester.tap(find.text('匯入已標註資料'));
      await tester.pumpAndSettle();
      validate = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, '開始 LOSO 驗證'),
      );
      expect(validate.onPressed, isNotNull);
      await tester.tap(find.text('開始 LOSO 驗證'));
      await tester.pumpAndSettle();
      expect(
        calls,
        containsAllInOrder([
          'status',
          'import',
          'status',
          'evaluate',
          'status',
        ]),
      );
      expect(find.text('MATLAB 比對：通過 1 個百分點目標'), findsOneWidget);
      await tester.ensureVisible(find.text('匯出結果 / AirDrop'));
      await tester.tap(find.text('匯出結果 / AirDrop'));
      await tester.pumpAndSettle();
      expect(calls, contains('export'));
      await tester.pumpWidget(const SizedBox());
      messenger.setMockMethodCallHandler(ActivityTrainingGateway.methods, null);
      messenger.setMockMethodCallHandler(
        const MethodChannel('smoking/activity_training_progress'),
        null,
      );
    },
  );
}
