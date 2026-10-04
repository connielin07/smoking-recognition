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
