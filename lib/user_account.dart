import 'package:flutter/services.dart';

class UserAccountApi {
  static const channel = MethodChannel('smoking/watch_motion');
  Future<Map<String, dynamic>> state() async => Map<String, dynamic>.from(
    await channel.invokeMapMethod('accountState') ?? {},
  );
  Future<Map<String, dynamic>> request(
    String op, [
    Map<String, dynamic>? body,
  ]) async => Map<String, dynamic>.from(
    await channel.invokeMapMethod('accountRequest', {
          'op': op,
          'body': ?body,
        }) ??
        {},
  );
  Future<void> saveRecord(Map<String, dynamic> record, {bool claim = false}) =>
      channel.invokeMethod('saveUserRecord', {
        'record': record,
        'claim': claim,
      });
  Future<List<Map<String, dynamic>>> records() async =>
      (await channel.invokeListMethod('userRecords') ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
  Future<void> settings({required bool cellular}) =>
      channel.invokeMethod('uploadSettings', {'cellular': cellular});
  Future<void> retry() => channel.invokeMethod('retryUploads');
}

/// Count a collection once even when transport produces several RAW files.
List<Map<String, dynamic>> recordingCollections(
  List<Map<String, dynamic>> records,
) {
  final groups = <String, Map<String, dynamic>>{};
  for (final record in records) {
    final key =
        '${record['account_id']}:${record['collection_id'] ?? record['session_id']}';
    final group = groups[key];
    if (group == null) {
      groups[key] = Map<String, dynamic>.from(record);
      continue;
    }
    final start = (record['start_unix_s'] as num?)?.toDouble();
    final oldStart = (group['start_unix_s'] as num?)?.toDouble();
    if (start != null && (oldStart == null || start < oldStart)) {
      group['start_unix_s'] = start;
    }
    final end = (record['end_unix_s'] as num?)?.toDouble();
    final oldEnd = (group['end_unix_s'] as num?)?.toDouble();
    if (end != null && (oldEnd == null || end > oldEnd)) {
      group['end_unix_s'] = end;
    }
  }
  return groups.values.toList();
}
