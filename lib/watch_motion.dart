import 'dart:async';

import 'package:flutter/services.dart';

import 'models.dart';
import 'research.dart';
import 'services.dart';

class WatchSensorGateway implements SensorGateway {
  static const methods = MethodChannel('smoking/watch_motion');
  static const _events = EventChannel('smoking/watch_samples');
  late final Stream<Map<String, dynamic>> events = _events
      .receiveBroadcastStream()
      .map((event) => Map<String, dynamic>.from(event as Map))
      .asBroadcastStream();
  bool _connected = false;

  Future<Map<String, dynamic>> status() async {
    final result = await methods.invokeMapMethod<String, dynamic>('status');
    final state = result ?? {};
    _connected = state['reachable'] == true && state['installed'] == true;
    return state;
  }

  @override
  bool get isConnected => _connected;
  @override
  Future<List<SensorDevice>> scan() async {
    final state = await status();
    if (state['paired'] != true || state['installed'] != true) return [];
    return [
      SensorDevice(
        id: 'apple-watch',
        name: 'Apple Watch',
        connected: _connected,
      ),
    ];
  }

  @override
  Future<void> connect(String deviceId) async {
    if (deviceId != 'apple-watch') throw StateError('Unknown Watch');
    await status();
    if (!_connected) throw StateError('請在 Apple Watch 開啟腕部動作記錄 App，再重新整理。');
  }

  @override
  Future<void> disconnect() async {
    await stop();
    _connected = false;
  }

  Future<WatchStartResult> start() async {
    final reply = await methods.invokeMapMethod<String, dynamic>('start');
    final id = reply?['sessionID'] as String?;
    if (id == null || id.isEmpty) throw StateError('手錶未回傳錄製編號，請在手錶確認錄製狀態。');
    return WatchStartResult(
      id,
      // Older Watch builds lack this flag: never attach a new draft blindly.
      alreadyRecording: reply?['alreadyRecording'] != false,
    );
  }

  Future<List<ResearchSession>> researchSessions() async {
    final items =
        await methods.invokeListMethod<dynamic>('researchSessions') ?? [];
    return items
        .map(
          (item) =>
              ResearchSession.fromJson(Map<String, dynamic>.from(item as Map)),
        )
        .toList();
  }

  Future<void> saveResearch(ResearchSession record) =>
      methods.invokeMethod<void>('saveResearch', record.toJson());
  Future<void> shareResearch(ResearchSession record) async {
    if (!record.canExport) throw StateError('請等待完整檔案並完成標注確認後再匯出。');
    await methods.invokeMethod<void>('shareResearch', {
      'session_id': record.id,
      'session_csv': record.sessionCsv,
      'annotations_csv': record.annotationCsv,
    });
  }

  Future<void> stop({String? sessionId}) async =>
      methods.invokeMethod<void>('stop', {'session_id': ?sessionId});
  Future<List<Map<String, dynamic>>> recordings() async {
    final files = await methods.invokeListMethod<dynamic>('recordings') ?? [];
    return files.map((f) => Map<String, dynamic>.from(f as Map)).toList();
  }

  Future<void> shareCollection(String sessionId) =>
      methods.invokeMethod<void>('shareCollection', sessionId);

  Future<void> share(String name) => methods.invokeMethod<void>('share', name);

  @override
  Stream<SensorSample> samples() => events
      .where((e) => e['type'] == 'samples')
      .expand(
        (e) => (e['samples'] as List).map(
          (s) => decodeSample(Map<String, dynamic>.from(s as Map)),
        ),
      );

  static SensorSample decodeSample(Map<String, dynamic> row) => SensorSample(
    timestamp: DateTime.fromMicrosecondsSinceEpoch(
      ((row['timestamp'] as num) * 1000000).round(),
      isUtc: true,
    ),
    ax: (row['ax'] as num).toDouble(),
    ay: (row['ay'] as num).toDouble(),
    az: (row['az'] as num).toDouble(),
    gx: (row['gx'] as num).toDouble(),
    gy: (row['gy'] as num).toDouble(),
    gz: (row['gz'] as num).toDouble(),
  );
}
