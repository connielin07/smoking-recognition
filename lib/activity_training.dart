import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class ActivityTrainingGateway {
  const ActivityTrainingGateway();
  static const methods = MethodChannel('smoking/activity_training');
  static const events = EventChannel('smoking/activity_training_progress');
  Future<dynamic> call(String method) => methods.invokeMethod<dynamic>(method);
  Stream<dynamic> get progress => events.receiveBroadcastStream();
}

class ActivityTrainingPage extends StatefulWidget {
  const ActivityTrainingPage({super.key});
  @override
  State<ActivityTrainingPage> createState() => _ActivityTrainingPageState();
}

class _ActivityTrainingPageState extends State<ActivityTrainingPage> {
  final gateway = const ActivityTrainingGateway();
  StreamSubscription<dynamic>? subscription;
  Map<String, dynamic> status = {};
  String? message;
  bool invoking = false;
  @override
  void initState() {
    super.initState();
    subscription = gateway.progress.listen(
      (dynamic value) {
        if (mounted) {
          setState(() => status = Map<String, dynamic>.from(value as Map));
        }
      },
      onError: (Object e) {
        if (mounted) setState(() => message = '$e');
      },
    );
    _refresh();
  }

  Future<void> _refresh() async {
    try {
      final dynamic value = await gateway.call('status');
      if (mounted) {
        setState(() => status = Map<String, dynamic>.from(value as Map));
      }
    } catch (e) {
      if (mounted) setState(() => message = '$e');
    }
  }

  Future<void> _run(String method) async {
    setState(() {
      invoking = true;
      message = null;
    });
    try {
      final dynamic value = await gateway.call(method);
      if (mounted && value != null) setState(() => message = '$value');
    } on PlatformException catch (e) {
      if (mounted) setState(() => message = e.message);
    } finally {
      await _refresh();
      if (mounted) setState(() => invoking = false);
    }
  }

  @override
  void dispose() {
    subscription?.cancel();
    super.dispose();
  }

  String percent(dynamic value) =>
      value is num ? '${(value * 100).toStringAsFixed(2)}%' : '—';
  Widget scores(String name, Map<dynamic, dynamic> score) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(name, style: const TextStyle(fontWeight: FontWeight.bold)),
        Text(
          'Accuracy ${percent(score['accuracy'])}  Precision ${percent(score['macro_precision'])}\n'
          'Recall ${percent(score['macro_recall'])}  F1 ${percent(score['macro_f1'])}',
        ),
        const Text('混淆矩陣：行為 GT，欄為 Prediction，類別 0–8'),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Text(
            '     0    1    2    3    4    5    6    7    8\n${(score['confusion'] as List? ?? []).asMap().entries.map((e) => '${e.key} ${((e.value as List).map((v) => '$v'.padLeft(5))).join()}').join('\n')}',
            style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
          ),
        ),
      ],
    ),
  );
  @override
  Widget build(BuildContext context) {
    final busy = invoking || status['busy'] == true;
    final hasData = (status['dataset_id'] as String? ?? '').isNotEmpty;
    final evaluation = status['evaluation'] as Map?;
    final summary = status['summary'] as Map?;
    return Scaffold(
      appBar: AppBar(title: const Text('Research 模型訓練')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text('KNN · 100 筆視窗／50 筆步進 · 36 特徵 · LOSO'),
          const Text('先從 MATLAB 匯出已標註 JSON。模型由手機獨立訓練；此處不啟用個人化更新。'),
          Text('資料：${status['dataset_id'] ?? ''}'),
          if (summary != null) ...[
            Text(
              '${summary['subjects']} 位受試者 / ${summary['trials']} 次試驗 / ${summary['samples']} 筆樣本',
            ),
            ExpansionTile(
              title: const Text('標註與同步提醒'),
              children: [
                ...((summary['warnings'] as List?) ?? []).map(
                  (dynamic warning) => Text('$warning'),
                ),
              ],
            ),
          ],
          Text('預設模型：${status['model_id'] ?? ''}'),
          Text('${status['progress'] ?? '讀取中'}'),
          if (busy) const LinearProgressIndicator(),
          FilledButton(
            onPressed: busy ? null : () => _run('import'),
            child: const Text('匯入已標註資料'),
          ),
          FilledButton(
            onPressed: busy || !hasData ? null : () => _run('evaluate'),
            child: const Text('開始 LOSO 驗證'),
          ),
          OutlinedButton(
            onPressed: busy || evaluation == null ? null : () => _run('export'),
            child: const Text('匯出結果 / AirDrop'),
          ),
          OutlinedButton(
            onPressed: busy || !hasData ? null : () => _run('trainDefault'),
            child: const Text('使用全部資料建立預設模型'),
          ),
          OutlinedButton(
            onPressed: busy || (status['model_id'] as String? ?? '').isEmpty
                ? null
                : () => _run('verifyModel'),
            child: const Text('重新載入模型並測試'),
          ),
          if (status['busy'] == true)
            TextButton(
              onPressed: () => gateway.call('cancel'),
              child: const Text('取消工作'),
            ),
          if (message != null) SelectableText(message!),
          if (evaluation != null) ...[
            Text(
              'MATLAB 比對：${evaluation['parity_passed'] == true ? '通過 1 個百分點目標' : '未通過'}',
            ),
            Text('視窗預測不一致：${evaluation['prediction_mismatches']}'),
            scores('整體視窗', evaluation['window'] as Map),
            scores('整體逐樣本（離線回填）', evaluation['sample'] as Map),
            ...(evaluation['folds'] as List).map(
              (dynamic fold) => ExpansionTile(
                title: Text('測試受試者 ${fold['subject']}'),
                children: [
                  scores('視窗', fold['window'] as Map),
                  scores('逐樣本', fold['sample'] as Map),
                  Text(
                    '與 MATLAB 差異：視窗 ${percent(fold['window_accuracy_difference'])}；逐樣本 ${percent(fold['sample_accuracy_difference'])}',
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
