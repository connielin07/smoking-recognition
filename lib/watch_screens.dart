import 'dart:async';

import 'package:flutter/material.dart';

import 'models.dart';
import 'watch_motion.dart';
import 'research.dart';

String _error(Object error) => error.toString().replaceFirst('Bad state: ', '');

class WatchDeviceScreen extends StatefulWidget {
  const WatchDeviceScreen({super.key, required this.gateway});
  final WatchSensorGateway gateway;
  @override
  State<WatchDeviceScreen> createState() => _WatchDeviceScreenState();
}

class _WatchDeviceScreenState extends State<WatchDeviceScreen> {
  Map<String, dynamic> state = {};
  List<Map<String, dynamic>> files = [];
  String? error;
  bool busy = false;
  StreamSubscription<Map<String, dynamic>>? subscription;
  @override
  void initState() {
    super.initState();
    subscription = widget.gateway.events.listen(
      (event) {
        if (event['type'] == 'file' || event['type'] == 'status') _refresh();
        if (event['type'] == 'error' && mounted) {
          setState(() => error = event['message'] as String?);
        }
      },
      onError: (Object e) {
        if (mounted) setState(() => error = _error(e));
      },
    );
    _refresh();
  }

  @override
  void dispose() {
    subscription?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final status = await widget.gateway.status();
      final recordings = await widget.gateway.recordings();
      if (mounted) {
        setState(() {
          state = status;
          files = recordings;
        });
      }
    } catch (e) {
      if (mounted) setState(() => error = _error(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Apple Watch 管理'),
      actions: [
        IconButton(
          onPressed: busy ? null : _refresh,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const Icon(Icons.watch_outlined, size: 52, color: Colors.deepOrange),
        const SizedBox(height: 16),
        const Text('使用 iPhone 的 Watch App 配對並安裝腕部動作記錄。\n在手錶開啟 App，配戴於吸菸慣用手。'),
        const SizedBox(height: 16),
        if (busy) const LinearProgressIndicator(),
        Text('已配對：${state['paired'] == true ? "是" : "否"}'),
        Text('Watch App 已安裝：${state['installed'] == true ? "是" : "否"}'),
        Text('即時連線：${state['reachable'] == true ? "可用" : "請開啟手錶 App"}'),
        if (error != null)
          Text(error!, style: const TextStyle(color: Colors.red)),
        const SizedBox(height: 24),
        const Text(
          '已接收的 CSV',
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
        ),
        const Text('停止記錄後自動傳送。離線時先保存在手錶；傳送完成才會出現在這裡。'),
        if (files.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 20),
            child: Text('尚未接收檔案。'),
          ),
        ...files.map(
          (file) => Card(
            child: ListTile(
              title: Text(
                DateTime.fromMillisecondsSinceEpoch(
                  ((file['modified'] as num) * 1000).round(),
                ).toLocal().toString().split('.').first,
              ),
              subtitle: Text('${file['name']}\n${file['bytes']} bytes'),
              isThreeLine: true,
              trailing: IconButton(
                icon: const Icon(Icons.ios_share),
                onPressed: () async {
                  try {
                    await widget.gateway.share(file['name'] as String);
                  } catch (e) {
                    if (mounted) setState(() => error = _error(e));
                  }
                },
              ),
            ),
          ),
        ),
      ],
    ),
  );
}

class WatchLiveScreen extends StatefulWidget {
  const WatchLiveScreen({super.key, required this.gateway, this.researchDraft});
  final WatchSensorGateway gateway;
  final ResearchSession? researchDraft;
  @override
  State<WatchLiveScreen> createState() => _WatchLiveScreenState();
}

class _WatchLiveScreenState extends State<WatchLiveScreen> {
  StreamSubscription<Map<String, dynamic>>? subscription;
  Timer? ticker;
  final history = <SensorSample>[];
  SensorSample? latest;
  String message = '正在啟動手錶記錄…';
  String? error;
  bool busy = true, recording = false;
  int count = 0, gaps = 0;
  int? lastSequence;
  String? sessionID;
  DateTime? lastReceived;
  DateTime? firstSampleTime;
  ResearchSession? researchRecord;
  bool reachable = true, finishing = false;

  @override
  void initState() {
    super.initState();
    subscription = widget.gateway.events.listen(
      _event,
      onError: (Object e) {
        if (mounted) setState(() => error = _error(e));
      },
    );
    ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
    _start();
  }

  Future<void> _start() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final started = await widget.gateway.start();
      sessionID = started.sessionId;
      count = 0;
      gaps = 0;
      lastSequence = null;
      latest = null;
      firstSampleTime = null;
      lastReceived = null;
      history.clear();
      if (mounted) {
        setState(() {
          recording = true;
          message = '記錄中，等待第一批資料…';
        });
      }
      if (widget.researchDraft != null) {
        if (started.alreadyRecording) {
          researchRecord = ResearchSession(id: started.sessionId);
          try {
            final existing = await widget.gateway.researchSessions();
            for (final record in existing) {
              if (record.id == started.sessionId) researchRecord = record;
            }
          } catch (e) {
            if (mounted) setState(() => error = '既有標注讀取失敗：${_error(e)}');
          }
          if (mounted) setState(() => message = '手錶已有進行中的錄製，沿用原紀錄；不套用新設定。');
        } else {
          final json = widget.researchDraft!.toJson();
          json['session_id'] = started.sessionId;
          json['created_unix_s'] = DateTime.now().millisecondsSinceEpoch / 1000;
          researchRecord = ResearchSession.fromJson(json);
          try {
            await widget.gateway.saveResearch(researchRecord!);
          } catch (e) {
            if (mounted) {
              setState(() => error = '標注儲存失敗；RAW 仍由手錶保存。停止後請重新確認：${_error(e)}');
            }
          }
        }
      }
    } catch (e) {
      if (mounted) setState(() => error = _error(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
    if (!recording && sessionID != null) _finishResearch();
  }

  void _finishResearch() {
    if (!mounted ||
        finishing ||
        widget.researchDraft == null ||
        recording ||
        busy) {
      return;
    }
    if (sessionID == null) return;
    finishing = true;
    // Wait for PopScope to rebuild with canPop=true after the stop reply.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !recording && !busy) {
        Navigator.pop(
          context,
          researchRecord ?? ResearchSession(id: sessionID!),
        );
      } else {
        finishing = false;
      }
    });
  }

  void _event(Map<String, dynamic> event) {
    if (!mounted) return;
    setState(() {
      if (event['type'] == 'samples') {
        final id = event['sessionID'] as String;
        if (widget.researchDraft != null &&
            sessionID != null &&
            sessionID != id) {
          return;
        }
        if (sessionID != id) {
          sessionID = id;
          count = 0;
          gaps = 0;
          lastSequence = null;
          history.clear();
        }
        for (final value in event['samples'] as List) {
          final row = Map<String, dynamic>.from(value as Map);
          final seq = (row['sequence'] as num).toInt();
          if (lastSequence != null && seq <= lastSequence!) continue;
          gaps += seq - (lastSequence == null ? 0 : lastSequence! + 1);
          lastSequence = seq;
          latest = WatchSensorGateway.decodeSample(row);
          firstSampleTime ??= latest!.timestamp;
          history.add(latest!);
          count++;
        }
        if (history.length > 100) history.removeRange(0, history.length - 100);
        lastReceived = DateTime.now();
        message = '已收到 $count 筆 · 即時缺少 $gaps 筆';
      } else if (event['type'] == 'status') {
        reachable = (event['state'] as Map?)?['reachable'] == true;
      } else if (event['type'] == 'watchState') {
        final state = Map<String, dynamic>.from(event['state'] as Map);
        if (sessionID == null || state['sessionID'] != sessionID) return;
        final wasRecording = recording;
        recording = state['recording'] == true;
        message = state['status'] as String? ?? message;
        if (wasRecording && !recording && !busy) {
          scheduleMicrotask(_finishResearch);
        }
      } else if (event['type'] == 'file') {
        message = '完整 CSV 已儲存至 iPhone，可在裝置管理分享。';
      } else if (event['type'] == 'error') {
        error = event['message'] as String?;
      }
    });
  }

  Future<void> _stop() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.gateway.stop();
      if (mounted) {
        setState(() {
          recording = false;
          message = '已停止；等待手錶傳送完整 CSV。';
        });
      }
    } catch (e) {
      if (mounted) setState(() => error = _error(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
    if (!recording && sessionID != null) _finishResearch();
  }

  @override
  void dispose() {
    subscription?.cancel();
    ticker?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !recording && !busy,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop && !busy) _stop();
    },
    child: Scaffold(
      appBar: AppBar(title: const Text('即時動作錄製')),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
          child: FilledButton(
            onPressed: busy
                ? null
                : recording
                ? _stop
                : _start,
            child: Text(recording ? '停止並儲存 CSV' : '開始記錄'),
          ),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          if (widget.researchDraft != null) ...[
            Text(
              researchRecord?.activityName ??
                  widget.researchDraft!.activityName,
              style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
            ),
            Text(
              '研究編號：${researchRecord?.participantId ?? widget.researchDraft!.participantId} · ${researchPostures[researchRecord?.posture ?? widget.researchDraft!.posture] ?? "待標注"}',
            ),
            const SizedBox(height: 12),
          ],
          Text(
            firstSampleTime == null ? '00 : 00' : _elapsed(),
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 44, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 12),
          const Text(
            'ACC + GYRO',
            style: TextStyle(
              fontSize: 28,
              fontWeight: FontWeight.bold,
              color: Colors.deepOrange,
            ),
          ),
          const Text('目標 20 Hz · 手錶每秒傳送一批'),
          const SizedBox(height: 12),
          Text(message),
          Text(
            reachable ? '即時連線可用' : '即時連線中斷 · 手錶保留完整資料',
            style: const TextStyle(color: Colors.black54),
          ),
          if (recording &&
              (lastReceived == null ||
                  DateTime.now().difference(lastReceived!).inSeconds > 3))
            const Text(
              '尚無最新資料。請保持手錶 App 在前景；離線資料會保存在手錶。',
              style: TextStyle(color: Colors.deepOrange),
            ),
          if (error != null)
            Text(error!, style: const TextStyle(color: Colors.red)),
          if (busy) const LinearProgressIndicator(),
          const SizedBox(height: 20),
          _axes(
            '加速度（含重力） · m/s²',
            latest == null ? null : [latest!.ax, latest!.ay, latest!.az],
          ),
          SizedBox(
            height: 140,
            child: CustomPaint(painter: _WatchSignalPainter(history, false)),
          ),
          _axes(
            '陀螺儀旋轉速度 · °/s',
            latest == null ? null : [latest!.gx, latest!.gy, latest!.gz],
          ),
          SizedBox(
            height: 140,
            child: CustomPaint(painter: _WatchSignalPainter(history, true)),
          ),
          const Text(
            'X 軸：橘色　Y 軸：藍色　Z 軸：綠色',
            style: TextStyle(color: Colors.black54),
          ),
          if (latest != null)
            Text('最後樣本：${latest!.timestamp.toLocal().toIso8601String()}'),
          const SizedBox(height: 16),
          const Text('此頁收集感測資料。論文模型尚未整合，未提供吸菸判定。'),
          const SizedBox(height: 20),
          if (widget.researchDraft == null)
            TextButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => WatchDeviceScreen(gateway: widget.gateway),
                ),
              ),
              child: const Text('查看與分享 CSV'),
            ),
        ],
      ),
    ),
  );

  String _elapsed() {
    final duration = latest!.timestamp.difference(firstSampleTime!);
    return '${duration.inMinutes.toString().padLeft(2, '0')} : ${(duration.inSeconds % 60).toString().padLeft(2, '0')}';
  }

  Widget _axes(String title, List<double>? values) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          Text(
            List.generate(
              3,
              (i) =>
                  '${['X', 'Y', 'Z'][i]}: ${values?[i].toStringAsFixed(3) ?? "—"}',
            ).join('   '),
          ),
        ],
      ),
    ),
  );
}

class _WatchSignalPainter extends CustomPainter {
  _WatchSignalPainter(this.samples, this.gyro);
  final List<SensorSample> samples;
  final bool gyro;
  @override
  void paint(Canvas canvas, Size size) {
    final grid = Paint()..color = Colors.black12;
    canvas.drawLine(
      Offset(0, size.height / 2),
      Offset(size.width, size.height / 2),
      grid,
    );
    if (samples.length < 2) return;
    double value(SensorSample s, int axis) =>
        (gyro ? [s.gx, s.gy, s.gz] : [s.ax, s.ay, s.az])[axis];
    var limit = gyro ? 30.0 : 10.0;
    for (final s in samples) {
      for (var axis = 0; axis < 3; axis++) {
        if (value(s, axis).abs() > limit) limit = value(s, axis).abs();
      }
    }
    for (var axis = 0; axis < 3; axis++) {
      final path = Path();
      for (var i = 0; i < samples.length; i++) {
        final span = samples.last.timestamp
            .difference(samples.first.timestamp)
            .inMicroseconds;
        final x =
            (span > 0
                ? samples[i].timestamp
                          .difference(samples.first.timestamp)
                          .inMicroseconds /
                      span
                : i / (samples.length - 1)) *
            size.width;
        final y =
            size.height / 2 -
            value(samples[i], axis) / limit * size.height * .45;
        if (i == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = [Colors.orange, Colors.blue, Colors.green][axis]
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _WatchSignalPainter oldDelegate) => true;
}
